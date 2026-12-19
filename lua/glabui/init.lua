local gitlab = require("bsi.git.gitlab")
local summary = require("glabui.summary")
local comment = require("glabui.comment")
local view = require("glabui.view")

local M = {}

local state
local session = {}
local side_buf
local side_win
local body_buf
local body_win
local ns
local gen = 0
local jobs_gen = 0
local log_gen = 0
local summary_gen = 0

local function alive()
  return side_win
    and body_win
    and vim.api.nvim_win_is_valid(side_win)
    and vim.api.nvim_win_is_valid(body_win)
    and side_buf
    and body_buf
    and vim.api.nvim_buf_is_valid(side_buf)
    and vim.api.nvim_buf_is_valid(body_buf)
end

local function ensure_hl()
  vim.api.nvim_set_hl(0, "GlabUIHeader", { fg = "#7aa2f7", bold = true })
  vim.api.nvim_set_hl(0, "GlabUIFocus", { fg = "#3EFFDC", bold = true })
  vim.api.nvim_set_hl(0, "GlabUIDim", { fg = "#565f89" })
  vim.api.nvim_set_hl(0, "GlabUISelect", { bg = "#283457" })
  vim.api.nvim_set_hl(0, "GlabUIOk", { fg = "#9ece6a" })
  vim.api.nvim_set_hl(0, "GlabUIFail", { fg = "#f7768e" })
  vim.api.nvim_set_hl(0, "GlabUIRun", { fg = "#e0af68" })
  vim.api.nvim_set_hl(0, "GlabUITitle", { fg = "#c0caf5", bold = true })
  vim.api.nvim_set_hl(0, "GlabUINote", { bg = "#24283b" })
  local log_colors = { "#7aa2f7", "#7dcfff", "#bb9af7", "#9ece6a", "#e0af68" }
  for i, fg in ipairs(log_colors) do
    vim.api.nvim_set_hl(0, "GlabUILog" .. i, { fg = fg })
    vim.api.nvim_set_hl(0, "GlabUILogHead" .. i, { fg = fg, bold = true })
  end
  vim.api.nvim_set_hl(0, "GlabUILogCmd", { fg = "#9ece6a", bold = true })
  vim.api.nvim_set_hl(0, "GlabUILogOut", { fg = "#9ece6a" })
end

local function paint(target_buf, target_win, built)
  vim.bo[target_buf].modifiable = true
  vim.api.nvim_buf_set_lines(target_buf, 0, -1, false, built.lines)
  vim.bo[target_buf].modifiable = false
  vim.bo[target_buf].modified = false
  vim.api.nvim_buf_clear_namespace(target_buf, ns, 0, -1)
  for _, hl in ipairs(built.highlights) do
    vim.api.nvim_buf_add_highlight(target_buf, ns, hl.group, hl.line, hl.col, hl.end_col)
  end
  local cursor = built.cursor or 1
  local count = #built.lines
  if cursor < 1 then
    cursor = 1
  end
  if count > 0 and cursor > count then
    cursor = count
  end
  if count > 0 then
    pcall(vim.api.nvim_win_set_cursor, target_win, { cursor, 0 })
  end
end

function M.render()
  if not alive() then
    return
  end
  if not ns then
    ns = vim.api.nvim_create_namespace("glabui")
  end
  local composing = state and state.detail and state.detail.composing
  local title = " merge request "
  if composing then
    title = " comment "
  elseif state and state.detail and state.detail.section == "notes" then
    title = " note "
  elseif state and state.detail and state.detail.section == "log" then
    title = " job log "
  end
  local cfg = vim.api.nvim_win_get_config(body_win)
  local current = cfg.title
  if type(current) == "table" then
    current = current[1]
    if type(current) == "table" then
      current = current[1]
    end
  end
  if current ~= title then
    cfg.title = title
    cfg.title_pos = "center"
    pcall(vim.api.nvim_win_set_config, body_win, cfg)
  end
  local built = view.build(
    state,
    vim.api.nvim_win_get_width(side_win),
    vim.api.nvim_win_get_height(side_win),
    vim.api.nvim_win_get_width(body_win),
    2000
  )
  paint(side_buf, side_win, built.side)
  if composing then
    return
  end
  paint(body_buf, body_win, built.content)
end

function M.close()
  gen = gen + 1
  jobs_gen = jobs_gen + 1
  log_gen = log_gen + 1
  local wins = { side_win, body_win }
  local bufs = { side_buf, body_buf }
  side_win = nil
  body_win = nil
  side_buf = nil
  body_buf = nil
  state = nil
  session = {}
  for _, target in ipairs(wins) do
    if target and vim.api.nvim_win_is_valid(target) then
      pcall(vim.api.nvim_win_close, target, true)
    end
  end
  for _, target in ipairs(bufs) do
    if target and vim.api.nvim_buf_is_valid(target) then
      pcall(vim.api.nvim_buf_delete, target, { force = true })
    end
  end
end

function M.discover(cb)
  gitlab.discover(cb)
end

function M.review(ctx, mr, hooks)
  local auth = review_auth
  review_auth = nil
  if type(auth) == "table" then
    ctx = {
      root = ctx and ctx.root or "",
      host = auth.host,
      project = auth.project,
      token = auth.token,
    }
  end
  if not ctx or not ctx.root or ctx.root == "" or type(mr) ~= "table" then
    vim.notify("Missing merge request", vim.log.levels.WARN)
    return
  end
  vim.notify("Fetching !" .. tostring(mr.iid), vim.log.levels.INFO)
  local pending = 2
  local fresh
  local comments
  local function open_with(spec)
    local picked = fresh or mr
    local base_label = picked.target_branch
    if not base_label or base_label == "" then
      base_label = "BASE"
    end
    local inline = {}
    for _, item in ipairs((comments and comments.items) or {}) do
      if item.position then
        inline[#inline + 1] = item
      end
    end
    local project = ctx.project or ""
    local marks = {}
    if project ~= "" then
      marks = require("glabui.marks").load(project, picked.iid, nil)
    end
    require("bsi.ui.tree").open_mr_review({
      root = ctx.root,
      base = spec.base,
      head = spec.head,
      head_label = "!" .. tostring(picked.iid),
      base_label = base_label,
      iid = picked.iid,
      project = project,
      diff_refs = picked.diff_refs,
      comments = inline,
      marks = marks,
      on_close = function()
        if type(hooks) == "table" and type(hooks.on_close) == "function" then
          hooks.on_close(picked)
          return
        end
        return_iid = picked.iid
        M.open()
      end,
      on_comment = function(where)
        local refs = picked.diff_refs
        if type(refs) ~= "table" or refs.base_sha == "" or refs.start_sha == "" or refs.head_sha == "" then
          vim.notify("Merge request has no diff refs", vim.log.levels.WARN)
          return
        end
        local old_path = where.old_path or ""
        if old_path == "" then
          old_path = where.path or ""
        end
        local position = {
          base_sha = refs.base_sha,
          start_sha = refs.start_sha,
          head_sha = refs.head_sha,
          old_path = old_path,
          new_path = where.path or old_path,
        }
        if where.side == "old" then
          position.old_line = where.line
        else
          position.new_line = where.line
        end
        local buf = comment.open(ctx, picked.iid, position, function(text)
          local tree = require("bsi.ui.tree")._visible_tree()
          if not tree or not tree._review or tree._review.iid ~= picked.iid then
            return
          end
          local list = tree._review.comments or {}
          list[#list + 1] = { text = text, position = position }
          tree._review.comments = list
          require("bsi.ui.bsi_diff_view_panel").show_comments(tree)
        end)
        if buf then
          comment.focus_split(buf)
        end
      end,
    })
  end
  local function fetched(spec, err)
    if not spec then
      vim.notify(err or "Failed to fetch merge request", vim.log.levels.ERROR)
      return
    end
    if not ctx.host or ctx.host == "" or not ctx.token or ctx.token == "" or not ctx.project or ctx.project == "" then
      open_with(spec)
      return
    end
    local function done_one()
      pending = pending - 1
      if pending > 0 then
        return
      end
      open_with(spec)
    end
    gitlab.request(ctx, gitlab.mr_path(ctx.project, mr.iid), function(body)
      if body then
        local parsed = gitlab.parse_mr(body)
        if parsed then
          fresh = parsed
        end
      end
      done_one()
    end)
    gitlab.request(ctx, gitlab.discussions_path(ctx.project, mr.iid), function(body)
      if body then
        comments = gitlab.summarize_discussions(body)
      end
      done_one()
    end)
  end
  require("bsi.git.range").resolve_mr(ctx.root, mr, fetched)
end

function M.draft_summary(ctx, mr, cb)
  local range = require("bsi.git.range")
  range.resolve_mr(ctx.root, mr, function(spec, err)
    if not spec then
      cb(nil, err or "Failed to fetch merge request")
      return
    end
    range.diff_text(ctx.root, spec.base, spec.head, function(diff, derr)
      if diff == nil then
        cb(nil, derr or "Failed to diff merge request")
        return
      end
      summary.run(diff, cb, ctx.root)
    end)
  end)
end

local function tab_name()
  return view.tab(state or {})
end

local function list_rows()
  return view.rows(state or {})
end

local function selected_mr()
  if not state or tab_name() ~= "mrs" then
    return nil
  end
  return list_rows()[state.selected or 1]
end

local function composing()
  return state and state.detail and state.detail.composing
end

local function review_target()
  if not state then
    return nil
  end
  local on_body = body_win and vim.api.nvim_get_current_win() == body_win
  if on_body and state.detail and state.detail.mr then
    return state.detail.mr
  end
  return selected_mr()
end

local return_iid
local tab_gen = 0
local review_auth

local function start_branch_review()
  local row = list_rows()[state and state.selected or 1]
  if not row or not row.sha or row.sha == "" or not session.root or session.root == "" then
    return
  end
  local root = session.root
  local name = row.name or row.sha
  local sha = row.sha
  M.close()
  require("bsi.git.branch").merge_base(root, sha, function(info, err)
    if not info then
      vim.notify(err or "No base branch", vim.log.levels.WARN)
      return
    end
    require("bsi.ui.tree").open_mr_review({
      root = root,
      base = info.base,
      head = sha,
      head_label = name,
      base_label = info.label,
    })
  end)
end

local function start_review()
  if composing() then
    return
  end
  if tab_name() == "branches" then
    start_branch_review()
    return
  end
  if tab_name() ~= "mrs" then
    return
  end
  local mr = review_target()
  if not mr or not session.root or session.root == "" then
    return
  end
  review_auth = {
    host = session.host,
    project = session.project,
    token = session.token,
  }
  local ctx = {
    root = session.root,
    host = session.host,
  }
  local picked = mr
  M.close()
  M.review(ctx, picked)
  review_auth = nil
end

local function open_browser()
  if composing() or not state then
    return
  end
  local url = ""
  local tab = tab_name()
  if tab == "issues" then
    local row = list_rows()[state.selected or 1]
    url = row and row.web_url or ""
  elseif tab == "pipes" then
    local row = list_rows()[state.selected or 1]
    if row and row.id and session.host and session.host ~= "" and session.project and session.project ~= "" then
      url = "https://" .. session.host .. "/" .. session.project .. "/-/pipelines/" .. tostring(row.id)
    end
  else
    local mr = review_target()
    url = mr and mr.web_url or ""
  end
  if url == "" then
    vim.notify("No merge request url", vim.log.levels.WARN)
    return
  end
  require("bsi.system").open_url(url)
end

local function load_jobs(pipeline)
  if not state or not state.detail or not pipeline or pipeline.id == nil or not alive() then
    return
  end
  jobs_gen = jobs_gen + 1
  local ticket = jobs_gen
  local id = pipeline.id
  local iid = state.detail.iid
  state.detail.jobs_for = id
  state.detail.jobs = nil
  state.detail.jobs_loading = true
  state.detail.jobs_error = nil
  state.detail.job_at = 1
  M.render()
  gitlab.request(session, gitlab.jobs_path(session.project, id), function(body, reason)
    if ticket ~= jobs_gen or not state or not state.detail or state.detail.iid ~= iid then
      return
    end
    if state.detail.jobs_for ~= id then
      return
    end
    state.detail.jobs_loading = false
    if not body then
      state.detail.jobs = {}
      state.detail.jobs_error = reason or "GitLab request failed"
      M.render()
      return
    end
    local jobs, perr = gitlab.parse_jobs(body)
    if not jobs then
      state.detail.jobs = {}
      state.detail.jobs_error = perr or "Bad GitLab response"
    else
      state.detail.jobs = jobs
      state.detail.jobs_error = nil
    end
    M.render()
  end)
end

local function load_log(job)
  if not state or not state.detail or not job or job.id == nil or not alive() then
    return
  end
  log_gen = log_gen + 1
  local ticket = log_gen
  local id = job.id
  local iid = state.detail.iid
  state.focus = "body"
  state.detail.section = "log"
  state.detail.log = {
    job_id = id,
    name = job.name or "",
    stage = job.stage or "",
    status = job.status or "",
    loading = true,
  }
  M.render()
  gitlab.request(session, gitlab.job_trace_path(session.project, id), function(body, reason)
    if ticket ~= log_gen or not state or not state.detail or state.detail.iid ~= iid then
      return
    end
    if not state.detail.log or state.detail.log.job_id ~= id then
      return
    end
    state.detail.log.loading = false
    if not body then
      state.detail.log.lines = {}
      state.detail.log.error = reason or "GitLab request failed"
      M.render()
      return
    end
    local trace = gitlab.trace_lines(body, session.token)
    state.detail.log.lines = trace.lines or {}
    state.detail.log.truncated = trace.truncated
    state.detail.log.error = nil
    M.render()
  end, { accept = "text/plain" })
end

local function merge_note(comments, note)
  local items = {}
  local source = comments.items
  if type(source) ~= "table" or #source == 0 then
    source = comments.snippets or {}
  end
  for _, item in ipairs(source) do
    items[#items + 1] = item
  end
  local at = #items
  if note and type(note.text) == "string" and note.text ~= "" then
    at = nil
    for i, item in ipairs(items) do
      if item.text == note.text then
        at = i
      end
    end
    if not at then
      items[#items + 1] = {
        id = note.id,
        author = note.author or "",
        text = note.text,
        at = note.at or "",
        resolvable = false,
        resolved = false,
      }
      at = #items
      comments.notes = (comments.notes or 0) + 1
    end
  end
  comments.items = items
  return comments, at
end

function M.open_detail(mr)
  if composing() or not state then
    return
  end
  mr = mr or selected_mr()
  if not mr then
    return
  end
  jobs_gen = jobs_gen + 1
  log_gen = log_gen + 1
  local ticket = gen
  local iid = mr.iid
  state.focus = "body"
  state.detail = {
    iid = iid,
    mr = mr,
    loading = true,
    pipe_at = 1,
    follow = "page",
    draft = summary.text(iid),
  }
  if body_win and vim.api.nvim_win_is_valid(body_win) and vim.api.nvim_get_current_win() ~= body_win then
    vim.api.nvim_set_current_win(body_win)
  end
  M.render()
  local pending = 4
  local pipelines, comments, fresh, err, approved
  local function note(reason)
    if reason and not err then
      err = reason
    end
  end
  local function done_one()
    pending = pending - 1
    if pending > 0 then
      return
    end
    if ticket ~= gen or not state or not state.detail or state.detail.iid ~= iid then
      return
    end
    state.detail.loading = false
    if fresh then
      state.detail.mr = fresh
    end
    state.detail.pipelines = pipelines or {}
    state.detail.comments = comments or { notes = 0, unresolved = 0, snippets = {} }
    state.detail.approved = approved or {}
    local on_summary = state.detail.section == "summary" or (state.detail.section == "files" and (state.detail.file_at or 1) == 1)
    local hold_summary = on_summary or state.detail.draft_busy or (type(state.detail.draft_error) == "string" and state.detail.draft_error ~= "")
    state.detail.follow = "page"
    state.detail.section = "pipes"
    if state.pending_note then
      local merged, at = merge_note(state.detail.comments, state.pending_note)
      state.detail.comments = merged
      state.detail.note_at = at
      state.detail.section = "notes"
      state.detail.follow = "notes"
      state.pending_note = nil
      state.focus_notes = nil
    elseif state.focus_notes then
      state.detail.section = "notes"
      state.detail.follow = "notes"
      state.detail.note_at = 1
      state.focus_notes = nil
    end
    state.detail.error = err
    state.detail.pipe_at = 1
    state.detail.jobs = nil
    state.detail.jobs_loading = false
    state.detail.draft = summary.text(iid)
    if state.detail.section ~= "notes" and hold_summary then
      state.detail.section = "files"
      state.detail.file_at = 1
      state.detail.follow = "files"
    end
    M.render()
    local first = state.detail.pipelines[1]
    if first then
      load_jobs(first)
    end
  end
  gitlab.request(session, gitlab.mr_path(session.project, iid), function(body, reason)
    if ticket ~= gen then
      return
    end
    if body then
      local parsed, perr = gitlab.parse_mr(body)
      fresh = parsed
      note(perr)
    else
      note(reason)
    end
    done_one()
  end)
  gitlab.request(session, gitlab.pipelines_path(session.project, iid), function(body, reason)
    if ticket ~= gen then
      return
    end
    if body then
      local parsed, perr = gitlab.parse_pipelines(body)
      pipelines = parsed
      note(perr)
    else
      note(reason)
    end
    done_one()
  end)
  gitlab.request(session, gitlab.discussions_path(session.project, iid), function(body, reason)
    if ticket ~= gen then
      return
    end
    if body then
      local parsed, perr = gitlab.summarize_discussions(body)
      comments = parsed
      note(perr)
    else
      note(reason)
    end
    done_one()
  end)
  gitlab.request(session, gitlab.approvals_path(session.project, iid), function(body)
    if ticket ~= gen then
      return
    end
    if body then
      local parsed = gitlab.parse_approvals(body)
      if parsed then
        approved = parsed.approved
      end
    end
    done_one()
  end)
end

local function move_mr(delta)
  local n = #list_rows()
  if composing() or not state or n == 0 then
    return
  end
  local next_at = (state.selected or 1) + delta
  if next_at < 1 then
    next_at = 1
  end
  if next_at > n then
    next_at = n
  end
  state.selected = next_at
  state.focus = "side"
  M.render()
end

local function focus_file(at)
  state.focus = "body"
  state.detail.section = "files"
  state.detail.file_at = at
  state.detail.follow = "files"
  if body_win and vim.api.nvim_win_is_valid(body_win) and vim.api.nvim_get_current_win() ~= body_win then
    vim.api.nvim_set_current_win(body_win)
  end
  M.render()
end

local function file_above_pipes()
  if state.detail.follow == "pipes" then
    return 2
  end
  return 1
end

local function move_file(delta)
  if composing() or not state or not state.detail then
    return
  end
  local next_at = (state.detail.file_at or 1) + delta
  if next_at < 1 then
    state.focus = "body"
    state.detail.section = "pipes"
    state.detail.follow = "page"
    M.render()
    return
  end
  if next_at > 2 then
    state.focus = "body"
    state.detail.section = "pipes"
    state.detail.follow = "pipes"
    if not state.detail.pipe_at or state.detail.pipe_at < 1 then
      state.detail.pipe_at = 1
    end
    M.render()
    return
  end
  focus_file(next_at)
end

local function move_pipe(delta)
  if composing() or not state or not state.detail then
    return
  end
  local pipes = state.detail.pipelines or {}
  if #pipes == 0 then
    if delta < 0 then
      focus_file(file_above_pipes())
    end
    return
  end
  local from_list = state.detail.follow == "pipes"
  local current = state.detail.pipe_at or 1
  local next_at = current + delta
  if next_at < 1 then
    next_at = 1
  end
  if next_at > #pipes then
    next_at = #pipes
  end
  state.focus = "body"
  state.detail.follow = "pipes"
  state.detail.section = "pipes"
  if delta < 0 and current <= 1 then
    focus_file(from_list and 2 or 1)
    return
  end
  if next_at == current then
    M.render()
    return
  end
  state.detail.pipe_at = next_at
  state.detail.job_at = 1
  state.detail.log = nil
  log_gen = log_gen + 1
  load_jobs(pipes[next_at])
end

local function move_job(delta)
  if composing() or not state or not state.detail then
    return
  end
  local jobs = state.detail.jobs or {}
  if #jobs == 0 then
    return
  end
  local current = state.detail.job_at or 1
  local next_at = current + delta
  if next_at < 1 then
    next_at = 1
  end
  if next_at > #jobs then
    next_at = #jobs
  end
  if next_at == current then
    return
  end
  state.focus = "body"
  state.detail.section = "jobs"
  state.detail.job_at = next_at
  M.render()
end

local function scroll_log(delta)
  if composing() then
    return
  end
  if not body_win or not body_buf or not vim.api.nvim_win_is_valid(body_win) then
    return
  end
  local count = vim.api.nvim_buf_line_count(body_buf)
  if count < 1 then
    return
  end
  local cursor = vim.api.nvim_win_get_cursor(body_win)
  local line = cursor[1] + delta
  if line < 1 then
    line = 1
  end
  if line > count then
    line = count
  end
  pcall(vim.api.nvim_win_set_cursor, body_win, { line, 0 })
end

local function drill()
  if composing() or not state or not state.detail then
    return
  end
  local section = state.detail.section or "pipes"
  if section == "log" or section == "notes" or section == "summary" or section == "files" then
    return
  end
  if section == "jobs" then
    local jobs = state.detail.jobs or {}
    local job = jobs[state.detail.job_at or 1]
    if job then
      load_log(job)
    end
    return
  end
  state.focus = "body"
  state.detail.section = "jobs"
  state.detail.follow = "jobs"
  if not state.detail.job_at or state.detail.job_at < 1 then
    state.detail.job_at = 1
  end
  M.render()
end

local function back()
  if composing() or not state then
    return
  end
  local section = state.detail and state.detail.section or "pipes"
  if section == "summary" or section == "files" then
    state.detail.section = "pipes"
    state.detail.follow = "page"
    state.focus = "body"
    if body_win and vim.api.nvim_win_is_valid(body_win) then
      vim.api.nvim_set_current_win(body_win)
    end
    M.render()
    return
  end
  if section == "notes" then
    state.detail.section = "pipes"
    state.detail.follow = "page"
    state.focus = "body"
    if body_win and vim.api.nvim_win_is_valid(body_win) then
      vim.api.nvim_set_current_win(body_win)
    end
    M.render()
    return
  end
  if section == "log" then
    log_gen = log_gen + 1
    state.detail.section = "jobs"
    state.detail.log = nil
    state.focus = "body"
    M.render()
    return
  end
  if section == "jobs" then
    state.detail.section = "pipes"
    state.detail.follow = "pipes"
    state.focus = "body"
    M.render()
    return
  end
  state.focus = "side"
  if side_win and vim.api.nvim_win_is_valid(side_win) then
    vim.api.nvim_set_current_win(side_win)
  end
  M.render()
end

local function watch_draft(iid)
  return function(text)
    if not alive() or not state or not state.detail or state.detail.iid ~= iid then
      return
    end
    state.detail.draft = text
    state.detail.draft_busy = false
    state.detail.draft_error = nil
    state.detail.draft_log = nil
    M.render()
  end
end

local function reveal_draft(mr, text)
  if not alive() or not state then
    local buf = summary.find(mr.iid)
    if buf then
      summary.focus(buf)
    end
    return
  end
  if not state.detail or state.detail.iid ~= mr.iid then
    M.open_detail(mr)
  end
  if state.detail and state.detail.iid == mr.iid then
    state.detail.draft = text
    state.detail.draft_busy = false
    state.detail.draft_error = nil
    state.detail.draft_log = nil
    if state.detail.section ~= "notes" and state.detail.section ~= "jobs" and state.detail.section ~= "log" then
      state.detail.section = "files"
      state.detail.file_at = 1
      state.detail.follow = "files"
    end
    state.focus = "body"
    if body_win and vim.api.nvim_win_is_valid(body_win) and vim.api.nvim_get_current_win() ~= body_win then
      vim.api.nvim_set_current_win(body_win)
    end
    M.render()
  end
end

local function keep_summary(ctx, mr, text, replace)
  local buf = summary.open(ctx, mr.iid, text, {
    focus = false,
    on_change = watch_draft(mr.iid),
  })
  if replace and buf then
    summary.write(buf, text)
  end
  reveal_draft(mr, text)
end

local function show_file(mr, fields)
  if not alive() or not state then
    return
  end
  if not state.detail or state.detail.iid ~= mr.iid then
    M.open_detail(mr)
  end
  if not state.detail or state.detail.iid ~= mr.iid then
    return
  end
  for key, value in pairs(fields) do
    state.detail[key] = value
  end
  if state.detail.section ~= "notes" and state.detail.section ~= "jobs" and state.detail.section ~= "log" then
    state.detail.section = "files"
    state.detail.file_at = 1
    state.detail.follow = "files"
  end
  state.focus = "body"
  if body_win and vim.api.nvim_win_is_valid(body_win) and vim.api.nvim_get_current_win() ~= body_win then
    vim.api.nvim_set_current_win(body_win)
  end
  M.render()
end

local function begin_summary(force)
  if composing() or not state or not alive() or tab_name() ~= "mrs" then
    return
  end
  local mr = review_target()
  if not mr or not session.root or session.root == "" then
    return
  end
  local ctx = {
    root = session.root,
    host = session.host,
    project = session.project,
    token = session.token,
  }
  local picked = {
    iid = mr.iid,
    source_branch = mr.source_branch,
    target_branch = mr.target_branch,
  }
  local open_buf = summary.find(picked.iid)
  local failed = state.detail and state.detail.iid == picked.iid and type(state.detail.draft_error) == "string" and state.detail.draft_error ~= ""
  if open_buf and not force and not failed then
    keep_summary(ctx, picked, summary.text(picked.iid) or "")
    return
  end
  summary_gen = summary_gen + 1
  local ticket = summary_gen
  local replace = open_buf ~= nil
  show_file(picked, { draft_busy = true, draft_error = nil, draft_log = nil })
  local function finish(text, err, log)
    if ticket ~= summary_gen then
      return
    end
    if not text or text == "" then
      local reason = err or "Summary command returned nothing"
      show_file(picked, { draft_busy = false, draft_error = reason, draft_log = log })
      vim.notify(reason, vim.log.levels.ERROR)
      return
    end
    keep_summary(ctx, picked, text, replace)
  end
  if not summary.command() then
    gitlab.request(session, gitlab.mr_path(session.project, picked.iid), function(body, reason)
      if ticket ~= summary_gen then
        return
      end
      if not body then
        finish(nil, reason or "GitLab request failed")
        return
      end
      local parsed, err = gitlab.parse_mr(body)
      if not parsed then
        finish(nil, err or "Bad GitLab response")
        return
      end
      finish(parsed.description or "")
    end)
    return
  end
  vim.notify("Writing summary for !" .. tostring(picked.iid), vim.log.levels.INFO)
  M.draft_summary(ctx, picked, finish)
end

local function edit_summary()
  if composing() or not state or not alive() then
    return
  end
  local mr = review_target()
  if not mr or not session.root or session.root == "" then
    return
  end
  local ctx = {
    root = session.root,
    host = session.host,
    project = session.project,
    token = session.token,
  }
  local function go(text)
    summary.open(ctx, mr.iid, text or "", {
      focus = false,
      on_change = watch_draft(mr.iid),
    })
    local buf = summary.find(mr.iid)
    if alive() then
      M.close()
    end
    summary.focus(buf)
  end
  if summary.find(mr.iid) then
    go(summary.text(mr.iid) or "")
    return
  end
  local known
  if state.detail and state.detail.iid == mr.iid and state.detail.mr and not state.detail.loading then
    known = state.detail.mr.description or ""
  elseif type(mr.description) == "string" and mr.description ~= "" then
    known = mr.description
  end
  if known ~= nil then
    go(known)
    return
  end
  gitlab.request(session, gitlab.mr_path(session.project, mr.iid), function(body, reason)
    if not body then
      vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
      return
    end
    local parsed, err = gitlab.parse_mr(body)
    if not parsed then
      vim.notify(err or "Bad GitLab response", vim.log.levels.ERROR)
      return
    end
    go(parsed.description or "")
  end)
end

local function edit_comment()
  if composing() or not state or not alive() then
    return
  end
  local mr = review_target()
  if not mr or not session.project or session.project == "" then
    return
  end
  local buf = comment.open({
    host = session.host,
    project = session.project,
    token = session.token,
  }, mr.iid)
  if alive() then
    M.close()
  end
  comment.focus(buf)
end

local function edit_selected()
  if state and state.detail and state.detail.section == "files" and (state.detail.file_at or 1) == 2 then
    edit_comment()
    return true
  end
  if state and state.detail and (state.detail.section == "files" or state.detail.section == "summary") then
    edit_summary()
    return true
  end
  return false
end

function M.open_summary_buffer()
  local buf = summary.last()
  if not buf then
    vim.notify("No summary draft", vim.log.levels.WARN)
    return
  end
  if alive() then
    M.close()
  end
  summary.focus(buf)
end

local bind

local function clear_compose_maps()
  if not body_buf then
    return
  end
  pcall(vim.keymap.del, "n", "<C-s>", { buffer = body_buf })
  pcall(vim.keymap.del, "i", "<C-s>", { buffer = body_buf })
  bind(body_buf, "body")
end

local function note_thread()
  local comments = state and state.detail and state.detail.comments or {}
  local thread = comments.items
  if type(thread) ~= "table" or #thread == 0 then
    thread = comments.snippets or {}
  end
  return thread
end

local function current_note()
  local thread = note_thread()
  local at = state and state.detail and state.detail.note_at or 1
  if at < 1 then
    at = 1
  end
  return thread[at], at
end

local function cancel_comment()
  if not composing() then
    return
  end
  if vim.fn.mode():find("i") then
    vim.cmd.stopinsert()
  end
  local editing = state.detail.editing
  state.detail.composing = false
  state.detail.editing = nil
  if editing then
    state.detail.section = "notes"
    state.detail.follow = "notes"
  else
    state.detail.section = "pipes"
    state.detail.follow = "page"
  end
  clear_compose_maps()
  if body_win and vim.api.nvim_win_is_valid(body_win) then
    vim.api.nvim_set_current_win(body_win)
  end
  M.render()
end

local function submit_comment()
  if not composing() or not state.detail then
    return
  end
  if vim.fn.mode():find("i") then
    vim.cmd.stopinsert()
  end
  local lines = vim.api.nvim_buf_get_lines(body_buf, 0, -1, false)
  local text = table.concat(lines, "\n"):gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then
    return
  end
  local mr = state.detail.mr
  local iid = state.detail.iid
  local editing = state.detail.editing
  state.detail.composing = false
  state.detail.editing = nil
  clear_compose_maps()
  local ticket = gen
  if editing then
    gitlab.request(session, gitlab.note_path(session.project, iid, editing), function(body, reason)
      if ticket ~= gen or not alive() then
        return
      end
      if not body then
        vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
        if state.detail then
          state.detail.section = "notes"
          state.detail.follow = "notes"
          M.render()
        end
        return
      end
      local parsed, perr = gitlab.parse_note(body)
      if not parsed then
        vim.notify(perr or "Bad GitLab response", vim.log.levels.ERROR)
        if state.detail then
          state.detail.section = "notes"
          state.detail.follow = "notes"
          M.render()
        end
        return
      end
      local thread = note_thread()
      for _, item in ipairs(thread) do
        if item.id == editing then
          item.text = parsed.text
          if parsed.author ~= "" then
            item.author = parsed.author
          end
          if parsed.at ~= "" then
            item.at = parsed.at
          end
        end
      end
      state.detail.section = "notes"
      state.detail.follow = "notes"
      M.render()
      vim.notify("Updated comment on !" .. tostring(iid), vim.log.levels.INFO)
    end, {
      method = "PUT",
      body = vim.json.encode({ body = text }),
    })
    return
  end
  gitlab.request(session, gitlab.notes_path(session.project, iid), function(body, reason)
    if ticket ~= gen or not alive() then
      return
    end
    if not body then
      if state.detail then
        state.detail.error = reason or "GitLab request failed"
        state.detail.section = "pipes"
        state.detail.follow = "page"
      end
      M.render()
      return
    end
    local parsed, perr = gitlab.parse_note(body)
    if not parsed then
      if state.detail then
        state.detail.error = perr or "Bad GitLab response"
        state.detail.section = "pipes"
        state.detail.follow = "page"
      end
      M.render()
      return
    end
    state.pending_note = parsed
    if mr then
      M.open_detail(mr)
    end
  end, {
    method = "POST",
    body = vim.json.encode({ body = text }),
  })
end

local function begin_comment()
  if composing() or not state or not alive() or tab_name() ~= "mrs" then
    return
  end
  local mr = review_target()
  if not mr then
    return
  end
  if not state.detail or state.detail.iid ~= mr.iid then
    state.detail = {
      iid = mr.iid,
      mr = mr,
      pipe_at = 1,
    }
  end
  state.focus = "body"
  state.detail.composing = true
  state.detail.section = "compose"
  if body_win and vim.api.nvim_win_is_valid(body_win) and vim.api.nvim_get_current_win() ~= body_win then
    vim.api.nvim_set_current_win(body_win)
  end
  M.render()
  vim.bo[body_buf].modifiable = true
  vim.api.nvim_buf_set_lines(body_buf, 0, -1, false, {})
  vim.bo[body_buf].modified = false
  vim.keymap.set("n", "<C-s>", submit_comment, { buffer = body_buf, silent = true, nowait = true })
  vim.keymap.set("i", "<C-s>", function()
    vim.cmd.stopinsert()
    vim.schedule(submit_comment)
  end, { buffer = body_buf, silent = true })
  vim.keymap.set("n", "<Esc>", cancel_comment, { buffer = body_buf, silent = true, nowait = true })
  vim.keymap.set("n", "q", cancel_comment, { buffer = body_buf, silent = true, nowait = true })
  pcall(vim.cmd.startinsert)
end

local function release_edit_motions()
  if not body_buf then
    return
  end
  for _, lhs in ipairs({ "j", "k", "h", "l", "<CR>" }) do
    pcall(vim.keymap.del, "n", lhs, { buffer = body_buf })
  end
end

local function with_user(cb)
  if session.username and session.username ~= "" then
    cb(session.username)
    return
  end
  gitlab.request(session, gitlab.user_path(), function(body, reason)
    if not alive() then
      return
    end
    if not body then
      vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
      return
    end
    local name, err = gitlab.parse_user(body)
    if not name then
      vim.notify(err or "Bad GitLab response", vim.log.levels.ERROR)
      return
    end
    session.username = name
    cb(name)
  end)
end

local function edit_note()
  if composing() or not state or not state.detail or not alive() then
    return
  end
  if state.detail.section ~= "notes" then
    return
  end
  local note = current_note()
  if not note or note.id == nil then
    vim.notify("Cannot edit this comment", vim.log.levels.WARN)
    return
  end
  local picked = note
  with_user(function(username)
    if not alive() or not state or not state.detail or composing() then
      return
    end
    if state.detail.section ~= "notes" then
      return
    end
    local now = current_note()
    if not now or now.id ~= picked.id then
      return
    end
    if now.author ~= username then
      vim.notify("Cannot edit this comment", vim.log.levels.WARN)
      return
    end
    state.detail.composing = true
    state.detail.editing = now.id
    state.focus = "body"
    if body_win and vim.api.nvim_win_is_valid(body_win) and vim.api.nvim_get_current_win() ~= body_win then
      vim.api.nvim_set_current_win(body_win)
    end
    vim.bo[body_buf].modifiable = true
    vim.api.nvim_buf_set_lines(body_buf, 0, -1, false, vim.split(now.text or "", "\n", { plain = true }))
    vim.bo[body_buf].modified = true
    release_edit_motions()
    vim.keymap.set("n", "<C-s>", submit_comment, { buffer = body_buf, silent = true, nowait = true })
    vim.keymap.set("i", "<C-s>", function()
      vim.cmd.stopinsert()
      vim.schedule(submit_comment)
    end, { buffer = body_buf, silent = true })
    vim.keymap.set("n", "q", cancel_comment, { buffer = body_buf, silent = true, nowait = true })
    vim.keymap.set("n", "<Esc>", cancel_comment, { buffer = body_buf, silent = true, nowait = true })
    vim.notify("Editing comment  <C-s> saves", vim.log.levels.INFO)
  end)
end

local function show_notes()
  if composing() or not state or tab_name() ~= "mrs" then
    return
  end
  local mr = review_target()
  if not mr then
    return
  end
  if not state.detail or state.detail.iid ~= mr.iid or not state.detail.comments then
    state.focus_notes = true
    M.open_detail(mr)
    return
  end
  state.focus = "body"
  state.detail.section = "notes"
  state.detail.follow = "notes"
  if not state.detail.note_at or state.detail.note_at < 1 then
    state.detail.note_at = 1
  end
  if body_win and vim.api.nvim_win_is_valid(body_win) then
    vim.api.nvim_set_current_win(body_win)
  end
  M.render()
end

local function move_note(delta, edge)
  if composing() or not state or not state.detail then
    return
  end
  local thread = note_thread()
  if #thread == 0 then
    return
  end
  local current = state.detail.note_at or 1
  local next_at = current + delta
  if next_at < 1 then
    next_at = 1
  end
  if next_at > #thread then
    next_at = #thread
  end
  if next_at == current and state.detail.section == "notes" then
    return
  end
  state.focus = "body"
  state.detail.section = "notes"
  state.detail.follow = "notes"
  state.detail.note_at = next_at
  state.detail.note_edge = edge
  if body_win and vim.api.nvim_win_is_valid(body_win) and vim.api.nvim_get_current_win() ~= body_win then
    vim.api.nvim_set_current_win(body_win)
  end
  M.render()
  if state and state.detail then
    state.detail.note_edge = nil
  end
end

local function read_note(delta)
  if composing() or not state or not state.detail then
    return
  end
  if state.detail.section ~= "notes" then
    move_note(delta)
    return
  end
  local count = 0
  local height = 0
  local line = 1
  if body_buf and vim.api.nvim_buf_is_valid(body_buf) then
    count = vim.api.nvim_buf_line_count(body_buf)
  end
  if body_win and vim.api.nvim_win_is_valid(body_win) then
    height = vim.api.nvim_win_get_height(body_win)
    line = vim.api.nvim_win_get_cursor(body_win)[1]
  end
  if count > height and height > 0 then
    if delta > 0 and line < count then
      scroll_log(1)
      return
    end
    if delta < 0 and line > 1 then
      scroll_log(-1)
      return
    end
  end
  move_note(delta, delta < 0 and "end" or nil)
end

local TAB_ORDER = { "mrs", "issues", "pipes", "branches" }

function M.step_tab(delta)
  if composing() or not state or (state.focus or "side") ~= "side" then
    return
  end
  local cur = tab_name()
  local at = 1
  for i, name in ipairs(TAB_ORDER) do
    if name == cur then
      at = i
    end
  end
  at = ((at - 1 + delta) % #TAB_ORDER) + 1
  state.tab = TAB_ORDER[at]
  state.selected = 1
  state.detail = nil
  state.pipe = nil
  state.focus = "side"
  M.render()
  M.ensure_tab()
end

function M.ensure_tab()
  local tab = tab_name()
  if not state or not alive() or tab == "mrs" then
    return
  end
  if tab == "issues" and state.issues then
    return
  end
  if tab == "pipes" and state.pipelines then
    return
  end
  if tab == "branches" and state.branches then
    return
  end
  if tab == "branches" then
    if not state.root or state.root == "" then
      return
    end
  elseif not session.project or session.project == "" then
    return
  end
  tab_gen = tab_gen + 1
  local ticket = tab_gen
  state.loading = true
  state.error = nil
  M.render()
  local function apply(rows, err)
    if ticket ~= tab_gen or not alive() or not state or tab_name() ~= tab then
      return
    end
    state.loading = false
    if not rows then
      state.error = err or "GitLab request failed"
      rows = {}
    end
    if tab == "issues" then
      state.issues = rows
    elseif tab == "pipes" then
      state.pipelines = rows
    else
      state.branches = rows
    end
    state.selected = 1
    M.render()
  end
  if tab == "branches" then
    require("bsi.git.branch").list(state.root, apply)
    return
  end
  local path = gitlab.issues_path(session.project)
  if tab == "pipes" then
    path = gitlab.project_pipelines_path(session.project)
  end
  gitlab.request(session, path, function(body, reason)
    if not body then
      apply(nil, reason)
      return
    end
    local parsed, err
    if tab == "issues" then
      parsed, err = gitlab.parse_issues(body)
    else
      parsed, err = gitlab.parse_pipelines(body)
    end
    if not parsed then
      apply(nil, err)
      return
    end
    apply(parsed)
  end)
end

function M.prompt_filter()
  if composing() or not state or (state.focus or "side") ~= "side" then
    return
  end
  vim.ui.input({ prompt = "Filter: ", default = state.query or "" }, function(text)
    if text == nil or not state then
      return
    end
    state.query = text
    state.selected = 1
    M.render()
  end)
end

function M.prompt_jump()
  if composing() or not state or (state.focus or "side") ~= "side" then
    return
  end
  vim.ui.input({ prompt = "Jump: " }, function(text)
    if text == nil or text == "" or not state then
      return
    end
    local want = text:gsub("^[#%!]", "")
    local function find(rows)
      for i, row in ipairs(rows) do
        if tostring(row.iid or "") == want
          or tostring(row.id or "") == want
          or row.name == text
          or row.name == want
        then
          return i
        end
      end
    end
    local at = find(list_rows())
    if not at then
      state.query = ""
      at = find(list_rows())
    end
    if not at then
      vim.notify("Not in the list", vim.log.levels.WARN)
      M.render()
      return
    end
    state.selected = at
    M.render()
  end)
end

local function focus_body()
  state.focus = "body"
  if body_win and vim.api.nvim_win_is_valid(body_win) and vim.api.nvim_get_current_win() ~= body_win then
    vim.api.nvim_set_current_win(body_win)
  end
  M.render()
end

local function focus_side()
  state.focus = "side"
  if side_win and vim.api.nvim_win_is_valid(side_win) and vim.api.nvim_get_current_win() ~= side_win then
    vim.api.nvim_set_current_win(side_win)
  end
  M.render()
end

local function open_pipeline()
  local row = list_rows()[state.selected or 1]
  if not state or not row or row.id == nil or not session.project or session.project == "" then
    return
  end
  jobs_gen = jobs_gen + 1
  local ticket = jobs_gen
  local id = row.id
  state.pipe = {
    section = "jobs",
    pipe = row,
    job_at = 1,
    jobs_loading = true,
  }
  focus_body()
  gitlab.request(session, gitlab.jobs_path(session.project, id), function(body, reason)
    if ticket ~= jobs_gen or not state or not state.pipe or not state.pipe.pipe or state.pipe.pipe.id ~= id then
      return
    end
    state.pipe.jobs_loading = false
    if not body then
      state.pipe.jobs = {}
      state.pipe.jobs_error = reason or "GitLab request failed"
      M.render()
      return
    end
    local jobs, err = gitlab.parse_jobs(body)
    if not jobs then
      state.pipe.jobs = {}
      state.pipe.jobs_error = err or "Bad GitLab response"
    else
      state.pipe.jobs = jobs
      state.pipe.jobs_error = nil
    end
    M.render()
  end)
end

local function open_pipe_log()
  local pipe_state = state and state.pipe
  if not pipe_state or pipe_state.section ~= "jobs" then
    return
  end
  local job = (pipe_state.jobs or {})[pipe_state.job_at or 1]
  if not job or job.id == nil then
    return
  end
  log_gen = log_gen + 1
  local ticket = log_gen
  local id = job.id
  pipe_state.section = "log"
  pipe_state.log = {
    job_id = id,
    name = job.name or "",
    stage = job.stage or "",
    status = job.status or "",
    loading = true,
  }
  M.render()
  gitlab.request(session, gitlab.job_trace_path(session.project, id), function(body, reason)
    if ticket ~= log_gen or not state or not state.pipe or not state.pipe.log or state.pipe.log.job_id ~= id then
      return
    end
    state.pipe.log.loading = false
    if not body then
      state.pipe.log.lines = {}
      state.pipe.log.error = reason or "GitLab request failed"
      M.render()
      return
    end
    local trace = gitlab.trace_lines(body, session.token)
    state.pipe.log.lines = trace.lines or {}
    state.pipe.log.truncated = trace.truncated
    state.pipe.log.error = nil
    M.render()
  end, { accept = "text/plain" })
end

local function move_pipe_job(delta)
  local pipe_state = state and state.pipe
  if not pipe_state then
    return
  end
  local n = #(pipe_state.jobs or {})
  if n == 0 then
    return
  end
  local next_at = (pipe_state.job_at or 1) + delta
  if next_at < 1 then
    next_at = 1
  end
  if next_at > n then
    next_at = n
  end
  pipe_state.job_at = next_at
  M.render()
end

local function open_side_row()
  local tab = tab_name()
  if tab == "mrs" then
    M.open_detail()
    return
  end
  if tab == "pipes" then
    open_pipeline()
    return
  end
  focus_body()
end

local function pipe_back()
  if not state or not state.pipe then
    focus_side()
    return
  end
  if state.pipe.section == "log" then
    state.pipe.section = "jobs"
    state.focus = "body"
    M.render()
    return
  end
  state.pipe = nil
  focus_side()
end

local function body_step(delta)
  local tab = tab_name()
  if tab == "pipes" then
    if state and state.pipe and state.pipe.section == "log" then
      scroll_log(delta)
      return
    end
    if state and state.pipe and state.pipe.section == "jobs" then
      move_pipe_job(delta)
      return
    end
    return
  end
  if tab == "issues" or tab == "branches" then
    scroll_log(delta)
    return
  end
  local section = state and state.detail and state.detail.section or "pipes"
  if section == "log" then
    scroll_log(delta)
  elseif section == "jobs" then
    move_job(delta)
  elseif section == "notes" then
    read_note(delta)
  elseif section == "summary" or section == "files" then
    move_file(delta)
  else
    move_pipe(delta)
  end
end

local function body_back()
  local tab = tab_name()
  if tab == "pipes" then
    pipe_back()
    return
  end
  if tab == "issues" or tab == "branches" then
    focus_side()
    return
  end
  back()
end

local function body_open()
  local tab = tab_name()
  if tab == "pipes" then
    open_pipe_log()
    return
  end
  if tab ~= "mrs" then
    return
  end
  if edit_selected() then
    return
  end
  drill()
end

bind = function(target, kind)
  local function map(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = target, silent = true, nowait = true })
  end
  map("q", M.close)
  map("<Esc>", M.close)
  map("r", M.refresh)
  map("d", start_review)
  map("o", open_browser)
  map("c", begin_comment)
  map("s", function()
    begin_summary(false)
  end)
  map("S", function()
    begin_summary(true)
  end)
  map("e", function()
    if state and state.detail and state.detail.section == "notes" then
      edit_note()
      return
    end
    if not edit_selected() then
      edit_summary()
    end
  end)
  map("n", show_notes)
  if kind == "side" then
    map("j", function()
      move_mr(1)
    end)
    map("k", function()
      move_mr(-1)
    end)
    map("l", open_side_row)
    map("<CR>", open_side_row)
    map("<Tab>", function()
      M.step_tab(1)
    end)
    map("<S-Tab>", function()
      M.step_tab(-1)
    end)
    map("/", M.prompt_filter)
    map("g", M.prompt_jump)
    map("h", M.render)
  else
    map("j", function()
      body_step(1)
    end)
    map("k", function()
      body_step(-1)
    end)
    map("h", body_back)
    map("l", body_open)
    map("<CR>", body_open)
  end
end

local function layout_box()
  local cols = vim.o.columns
  local lines = vim.o.lines
  local height = math.floor((lines - 2) * 0.9)
  if height < 12 then
    height = math.min(12, math.max(1, lines - 4))
  end
  if height > lines - 4 then
    height = math.max(1, lines - 4)
  end
  local budget = math.min(math.floor(cols * 0.9), cols) - 5
  if budget < 36 then
    budget = math.max(24, cols - 5)
  end
  local side_w = math.floor(budget * 0.34)
  if side_w > 40 then
    side_w = 40
  end
  if side_w < 22 then
    side_w = math.min(22, math.max(12, budget - 16))
  end
  local body_w = budget - side_w
  if body_w < 16 then
    side_w = math.max(12, budget - 16)
    body_w = math.max(8, budget - side_w)
  end
  local total = side_w + body_w + 5
  local col = 0
  if cols > total then
    col = math.floor((cols - total) / 2)
  end
  local row = 0
  if lines > height + 2 then
    row = math.floor((lines - (height + 2)) / 2)
  end
  return {
    row = row,
    col = col,
    side_w = side_w,
    body_w = body_w,
    height = height,
  }
end

local function win_config(box, kind)
  local width = kind == "side" and box.side_w or box.body_w
  local col = box.col
  if kind ~= "side" then
    col = box.col + box.side_w + 2
  end
  return {
    relative = "editor",
    row = box.row,
    col = col,
    width = width,
    height = box.height,
    border = "rounded",
    style = "minimal",
    title = kind == "side" and " mrs " or " merge request ",
    title_pos = "center",
  }
end

local function apply_layout()
  if not alive() then
    return
  end
  local box = layout_box()
  vim.api.nvim_win_set_config(side_win, win_config(box, "side"))
  vim.api.nvim_win_set_config(body_win, win_config(box, "body"))
end

local function make_buf(name)
  local target = vim.api.nvim_create_buf(false, true)
  vim.bo[target].buftype = "nofile"
  vim.bo[target].bufhidden = "wipe"
  vim.bo[target].swapfile = false
  vim.bo[target].modifiable = false
  vim.bo[target].buflisted = false
  vim.bo[target].filetype = "glabui"
  pcall(vim.api.nvim_buf_set_name, target, name)
  return target
end

local function open_windows()
  ensure_hl()
  side_buf = make_buf("glabui-side")
  body_buf = make_buf("glabui-body")
  local box = layout_box()
  side_win = vim.api.nvim_open_win(side_buf, true, win_config(box, "side"))
  body_win = vim.api.nvim_open_win(body_buf, false, win_config(box, "body"))
  vim.wo[side_win].cursorline = true
  vim.wo[body_win].cursorline = true
  vim.wo[side_win].wrap = false
  vim.wo[body_win].wrap = false
  bind(side_buf, "side")
  bind(body_buf, "body")
  if vim.api.nvim_get_current_win() ~= side_win then
    vim.api.nvim_set_current_win(side_win)
  end
  local group = vim.api.nvim_create_augroup("GlabUI", { clear = true })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      local match = tonumber(ev.match)
      if match and (match == side_win or match == body_win) then
        M.close()
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      if not state or not alive() then
        return
      end
      local cur = vim.api.nvim_get_current_win()
      local focus
      if cur == body_win then
        focus = "body"
      elseif cur == side_win then
        focus = "side"
      else
        return
      end
      if state.focus == focus then
        return
      end
      state.focus = focus
      M.render()
    end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function()
      if not alive() then
        return
      end
      apply_layout()
      M.render()
    end,
  })
end

function M.reload()
  if composing() or not alive() then
    return
  end
  gen = gen + 1
  jobs_gen = jobs_gen + 1
  log_gen = log_gen + 1
  local ticket = gen
  local keep_iid
  if state and state.mrs and state.selected then
    local current = state.mrs[state.selected]
    keep_iid = current and current.iid
  end
  local keep_detail = state and state.detail and state.detail.iid
  state = {
    focus = "side",
    tab = "mrs",
    selected = 1,
    query = "",
    loading = true,
    mrs = {},
    running = 0,
    host = "",
    project = "",
    root = "",
  }
  if side_win and vim.api.nvim_win_is_valid(side_win) and vim.api.nvim_get_current_win() ~= side_win then
    vim.api.nvim_set_current_win(side_win)
  end
  M.render()
  M.discover(function(found, err)
    if ticket ~= gen or not alive() then
      return
    end
    if not found then
      state.loading = false
      state.error = err or "Not a GitLab project"
      M.render()
      return
    end
    session = {
      root = found.root,
      host = found.host,
      project = found.project,
      token = found.token,
    }
    state.host = found.host or ""
    state.project = found.project or ""
    state.root = found.root or ""
    gitlab.request(session, gitlab.mr_list_path(session.project), function(body, reason)
      if ticket ~= gen or not alive() then
        return
      end
      state.loading = false
      if not body then
        state.error = reason or "GitLab request failed"
        state.mrs = {}
        M.render()
        return
      end
      local mrs, perr = gitlab.parse_mrs(body)
      if not mrs then
        state.error = perr or "Bad GitLab response"
        state.mrs = {}
        M.render()
        return
      end
      state.mrs = mrs
      state.running = gitlab.running_count(mrs)
      state.selected = 1
      local want = return_iid
      return_iid = nil
      if want then
        for i, item in ipairs(mrs) do
          if item.iid == want then
            state.selected = i
            M.render()
            M.open_detail(item)
            return
          end
        end
      end
      if keep_iid then
        for i, mr in ipairs(mrs) do
          if mr.iid == keep_iid then
            state.selected = i
            break
          end
        end
      end
      local opened
      if not keep_iid and not keep_detail then
        local branch = found.branch
        if type(branch) == "string" and branch ~= "" and branch ~= "HEAD" then
          for i, mr in ipairs(mrs) do
            if mr.source_branch == branch then
              state.selected = i
              opened = mr
              break
            end
          end
        end
      end
      M.render()
      if opened then
        M.open_detail(opened)
        return
      end
      if not keep_detail then
        return
      end
      for _, mr in ipairs(mrs) do
        if mr.iid == keep_detail then
          M.open_detail(mr)
          return
        end
      end
    end)
  end)
end

function M.refresh()
  if composing() then
    return
  end
  if alive() then
    M.close()
  end
  M.open()
end

function M.open()
  vim.cmd.stopinsert()
  if alive() then
    if side_win and vim.api.nvim_win_is_valid(side_win) then
      pcall(vim.api.nvim_set_current_win, side_win)
    end
    M.reload()
    return
  end
  open_windows()
  M.reload()
end

return M
