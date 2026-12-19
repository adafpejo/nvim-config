local gitlab = require("bsi.git.gitlab")
local view = require("glabui.view")
local edit = require("bsigit.edit")
local panel = require("bsi.ui.bsi_diff_view_panel")

local M = {}

local state
local session = {}
local tree
local tab_gen = 0
local jobs_gen = 0
local log_gen = 0
local editing

local TABS = { "mrs", "issues", "pipes", "branches" }

local function set_win(win, name, value)
  pcall(vim.api.nvim_set_option_value, name, value, { scope = "local", win = win })
end

local function alive()
  return tree and tree.winid and vim.api.nvim_win_is_valid(tree.winid) and tree._bsigit and not tree._review
end

local function list_rows()
  return view.rows(state or {})
end

local function row_name(tab, row)
  if tab == "issues" then
    return "#" .. tostring(row.iid or "") .. "  " .. (row.title or "")
  end
  if tab == "pipes" then
    return "#" .. tostring(row.id or "") .. "  " .. (row.status or "") .. "  " .. (row.ref or "")
  end
  if tab == "branches" then
    local mark = row.head and "* " or ""
    return mark .. (row.name or "")
  end
  local draft = row.draft and " draft" or ""
  return "!" .. tostring(row.iid or "") .. draft .. "  " .. (row.title or "")
end

local function replace_row(kind, item)
  local key = kind == "mr" and "mrs" or "issues"
  local rows = state and state[key] or {}
  for i, row in ipairs(rows) do
    if row.iid == item.iid then
      rows[i] = vim.tbl_extend("force", row, item)
      return
    end
  end
end

local function paint()
  if not alive() then
    return
  end
  local tab = view.tab(state)
  local list = list_rows()
  local nodes = {}
  if #list == 0 then
    local empty = {
      mrs = "no open merge requests",
      issues = "no open issues",
      pipes = "no pipelines",
      branches = "no branches",
    }
    nodes[1] = {
      type = "file",
      name = state.loading and "loading…" or (empty[tab] or "none"),
      depth = 0,
      path = "bsigit:empty",
      _icon = " ",
    }
  else
    for i, row in ipairs(list) do
      nodes[i] = {
        type = "file",
        name = row_name(tab, row),
        depth = 0,
        path = "bsigit:" .. tostring(i),
        _icon = " ",
      }
    end
  end
  local at = state.selected or 1
  if at < 1 then
    at = 1
  end
  if at > #nodes then
    at = #nodes
  end
  state.selected = at
  if tab == "mrs" and list[at] then
    if not state.detail or state.detail.iid ~= list[at].iid then
      state.detail = { section = "pipes", mr = list[at], iid = list[at].iid }
    end
  end
  tree._bsigit_nodes = nodes
  tree._bsigit_bar = " BsiGit  " .. tab .. "  " .. (state.project or "")
  tree:render()
  if vim.api.nvim_win_is_valid(tree.winid) then
    pcall(vim.api.nvim_win_set_cursor, tree.winid, { at, 0 })
  end
  if editing then
    return
  end
  local width = math.max((vim.o.columns or 120) - 34, 40)
  local built = view.build(state, 32, math.max(#nodes + 4, 12), width, 2000)
  local text = table.concat((built.content and built.content.lines) or {}, "\n")
  panel.show_text(tree, text, (state.project or "") .. "  " .. tab)
end

local function ensure_tab()
  if not state or not alive() then
    return
  end
  local tab = view.tab(state)
  if tab == "mrs" then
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
  paint()
  local function apply(rows, err)
    if ticket ~= tab_gen or not alive() or view.tab(state) ~= tab then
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
    paint()
  end
  if tab == "branches" then
    require("bsi.git.branch").list(state.root, apply)
    return
  end
  local path = gitlab.issues_path(session.project)
  local parse = gitlab.parse_issues
  if tab == "pipes" then
    path = gitlab.project_pipelines_path(session.project)
    parse = gitlab.parse_pipelines
  end
  gitlab.request(session, path, function(body, reason)
    if not body then
      apply(nil, reason)
      return
    end
    local parsed, err = parse(body)
    if not parsed then
      apply(nil, err)
      return
    end
    apply(parsed)
  end)
end

local function move(delta)
  if editing or not state then
    return
  end
  local n = #list_rows()
  if n < 1 then
    return
  end
  local at = (state.selected or 1) + delta
  if at < 1 then
    at = 1
  end
  if at > n then
    at = n
  end
  state.selected = at
  if view.tab(state) == "pipes" then
    state.pipe = nil
  end
  paint()
end

local function step(delta)
  if editing or not state then
    return
  end
  local cur = view.tab(state)
  local at = 1
  for i, name in ipairs(TABS) do
    if name == cur then
      at = i
    end
  end
  at = ((at - 1 + delta) % #TABS) + 1
  state.tab = TABS[at]
  state.selected = 1
  state.detail = nil
  state.pipe = nil
  state.focus = "side"
  paint()
  ensure_tab()
end

local function focus_tree()
  if tree and tree.winid and vim.api.nvim_win_is_valid(tree.winid) then
    vim.api.nvim_set_current_win(tree.winid)
  end
end

local function back()
  if not state then
    focus_tree()
    return
  end
  if state.pipe and state.pipe.section == "log" then
    state.pipe.section = "jobs"
    paint()
    return
  end
  if state.pipe then
    state.pipe = nil
    paint()
    focus_tree()
    return
  end
  focus_tree()
end

local function open_pipeline()
  local row = list_rows()[state.selected or 1]
  if not row or row.id == nil or not session.project or session.project == "" then
    return
  end
  jobs_gen = jobs_gen + 1
  local ticket = jobs_gen
  local id = row.id
  state.pipe = { section = "jobs", pipe = row, job_at = 1, jobs_loading = true }
  paint()
  panel.focus_work(tree)
  gitlab.request(session, gitlab.jobs_path(session.project, id), function(body, reason)
    if ticket ~= jobs_gen or not state or not state.pipe or state.pipe.pipe.id ~= id then
      return
    end
    state.pipe.jobs_loading = false
    if not body then
      state.pipe.jobs = {}
      state.pipe.jobs_error = reason or "GitLab request failed"
    else
      local jobs, err = gitlab.parse_jobs(body)
      state.pipe.jobs = jobs or {}
      state.pipe.jobs_error = jobs and nil or (err or "Bad GitLab response")
    end
    paint()
  end)
end

local function open_log()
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
  pipe_state.log = { job_id = id, name = job.name or "", status = job.status or "", loading = true }
  paint()
  gitlab.request(session, gitlab.job_trace_path(session.project, id), function(body, reason)
    if ticket ~= log_gen or not state or not state.pipe or not state.pipe.log or state.pipe.log.job_id ~= id then
      return
    end
    state.pipe.log.loading = false
    if not body then
      state.pipe.log.lines = {}
      state.pipe.log.error = reason or "GitLab request failed"
    else
      local trace = gitlab.trace_lines(body, session.token)
      state.pipe.log.lines = trace.lines or {}
      state.pipe.log.truncated = trace.truncated
    end
    paint()
  end, { accept = "text/plain" })
end

local function open_row()
  if editing or not state then
    return
  end
  local tab = view.tab(state)
  if tab == "pipes" then
    if state.pipe and state.pipe.section == "jobs" then
      open_log()
      return
    end
    if state.pipe and state.pipe.section == "log" then
      return
    end
    open_pipeline()
    return
  end
  panel.focus_work(tree)
end

local function browser()
  if editing or not state then
    return
  end
  local tab = view.tab(state)
  local row = list_rows()[state.selected or 1]
  local url = ""
  if tab == "issues" or tab == "mrs" then
    url = row and row.web_url or ""
  elseif tab == "pipes" and row and row.id and session.host ~= "" and session.project ~= "" then
    url = "https://" .. session.host .. "/" .. session.project .. "/-/pipelines/" .. tostring(row.id)
  end
  if url == "" then
    vim.notify("No merge request url", vim.log.levels.WARN)
    return
  end
  require("bsi.system").open_url(url)
end

local function review_back()
  M.restore()
end

local function review()
  if editing or not state or not alive() then
    return
  end
  local tab = view.tab(state)
  local row = list_rows()[state.selected or 1]
  if tab == "branches" then
    if not row or not row.sha or row.sha == "" or not session.root or session.root == "" then
      return
    end
    local root = session.root
    local name = row.name or row.sha
    local sha = row.sha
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
        on_close = review_back,
      })
    end)
    return
  end
  if tab ~= "mrs" or not row or not session.root or session.root == "" then
    return
  end
  require("glabui").review({
    root = session.root,
    host = session.host,
    project = session.project,
    token = session.token,
  }, row, { on_close = review_back })
end

local function bind_pane(buf, maps)
  for lhs, fn in pairs(maps) do
    vim.keymap.set("n", lhs, fn, { buffer = buf, silent = true, nowait = true })
  end
end

local show_form
local show_pick
local begin_pick
local finish_description
local open_description
local change_field
local cancel_edit
local save_edit

show_form = function()
  if not editing or not alive() then
    return
  end
  editing.mode = "form"
  local text, cursor = edit.render(editing.form)
  if not panel.show_text(tree, text, "edit") or not tree._bsi_a_buf then
    return
  end
  local buf = tree._bsi_a_buf
  vim.wo[tree._bsi_a].winbar = " BsiGit  edit  enter field  <C-s> save  q close"
  bind_pane(buf, {
    j = function()
      edit.move(editing.form, 1)
      show_form()
    end,
    k = function()
      edit.move(editing.form, -1)
      show_form()
    end,
    ["<CR>"] = function()
      change_field()
    end,
    ["<C-s>"] = function()
      save_edit()
    end,
    q = function()
      cancel_edit()
    end,
  })
  vim.api.nvim_set_current_win(tree._bsi_a)
  pcall(vim.api.nvim_win_set_cursor, tree._bsi_a, { cursor, 0 })
end

show_pick = function()
  if not editing or not editing.pick or not alive() then
    return
  end
  editing.mode = "pick"
  local text, cursor = edit.render_pick(editing.pick)
  if not panel.show_text(tree, text, "edit") or not tree._bsi_a_buf then
    return
  end
  local buf = tree._bsi_a_buf
  vim.wo[tree._bsi_a].winbar = " BsiGit  choose  space toggle  enter apply  q back"
  bind_pane(buf, {
    j = function()
      edit.move_pick(editing.pick, 1)
      show_pick()
    end,
    k = function()
      edit.move_pick(editing.pick, -1)
      show_pick()
    end,
    ["<Space>"] = function()
      edit.toggle_pick(editing.pick)
      show_pick()
    end,
    ["<CR>"] = function()
      edit.apply_pick(editing.form, editing.pick)
      editing.pick = nil
      show_form()
    end,
    q = function()
      editing.pick = nil
      show_form()
    end,
    ["/"] = function()
      local pick = editing.pick
      vim.ui.input({ prompt = "Filter: ", default = pick.query or "" }, function(text)
        if text == nil or not editing or editing.pick ~= pick then
          return
        end
        pick.query = text
        pick.at = 1
        show_pick()
      end)
    end,
  })
  vim.api.nvim_set_current_win(tree._bsi_a)
  pcall(vim.api.nvim_win_set_cursor, tree._bsi_a, { cursor, 0 })
end

begin_pick = function()
  local field = edit.current(editing.form)
  local function open(rows)
    editing.pick = edit.pick_state(editing.form, field, edit.choices(field, rows, editing.form))
    show_pick()
  end
  if field.key == "status" then
    editing.pick = edit.pick_state(editing.form, field, edit.status_choices())
    show_pick()
    return
  end
  local which = edit.remote(field)
  local path
  local parse
  if which == "labels" then
    path = gitlab.labels_path(session.project)
    parse = gitlab.parse_labels
  elseif which == "members" then
    path = gitlab.members_path(session.project)
    parse = gitlab.parse_members
  elseif which == "milestones" then
    path = gitlab.milestones_path(session.project)
    parse = gitlab.parse_milestones
  elseif which == "branches" then
    path = gitlab.branches_path(session.project)
    parse = gitlab.parse_branch_names
  else
    open({})
    return
  end
  gitlab.request(session, path, function(body, reason)
    if not editing or not alive() then
      return
    end
    if not body then
      vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
      open({})
      return
    end
    local rows, err = parse(body)
    if not rows then
      vim.notify(err or "Bad GitLab response", vim.log.levels.ERROR)
      open({})
      return
    end
    open(rows)
  end)
end

finish_description = function(keep)
  local cur = editing
  if not cur then
    return
  end
  if keep and cur.buf and vim.api.nvim_buf_is_valid(cur.buf) then
    cur.form.description = table.concat(vim.api.nvim_buf_get_lines(cur.buf, 0, -1, false), "\n")
  end
  if cur.buf and vim.api.nvim_buf_is_valid(cur.buf) then
    vim.bo[cur.buf].modified = false
  end
  show_form()
end

open_description = function()
  if not editing or not alive() or not tree._bsi_a then
    return
  end
  local name = "bsigit://" .. editing.kind .. "/" .. tostring(editing.iid) .. "/description"
  local win = tree._bsi_a
  set_win(win, "winfixbuf", false)
  local buf = vim.fn.bufnr(name)
  if buf == -1 or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(true, false)
    pcall(vim.api.nvim_buf_set_name, buf, name)
  end
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_win_set_buf(win, buf)
  local lines = vim.split(editing.form.description or "", "\n", { plain = true })
  if #lines == 0 then
    lines = { "" }
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = false
  set_win(win, "winfixbuf", true)
  vim.wo[win].wrap = true
  vim.wo[win].winbar = " BsiGit  description  <C-s> done  q back"
  editing.mode = "description"
  editing.buf = buf
  local group = vim.api.nvim_create_augroup("BsiGitEdit", { clear = true })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = group,
    buffer = buf,
    callback = function()
      finish_description(true)
    end,
  })
  bind_pane(buf, {
    ["<C-s>"] = function()
      finish_description(true)
    end,
    q = function()
      finish_description(false)
    end,
  })
  vim.keymap.set("i", "<C-s>", function()
    vim.cmd.stopinsert()
    vim.schedule(function()
      finish_description(true)
    end)
  end, { buffer = buf, silent = true })
  vim.api.nvim_set_current_win(win)
end

change_field = function()
  if not editing or editing.mode ~= "form" then
    return
  end
  local field = edit.current(editing.form)
  if field.key == "title" then
    vim.ui.input({ prompt = "Title: ", default = editing.form.title }, function(text)
      if not editing then
        return
      end
      local ok, err = edit.set_title(editing.form, text)
      if text ~= nil and not ok then
        vim.notify(err or "Title is empty", vim.log.levels.WARN)
      end
      show_form()
    end)
    return
  end
  if field.key == "description" then
    open_description()
    return
  end
  begin_pick()
end

cancel_edit = function()
  local cur = editing
  editing = nil
  if cur and cur.buf and vim.api.nvim_buf_is_valid(cur.buf) then
    vim.bo[cur.buf].modified = false
  end
  paint()
  focus_tree()
end

save_edit = function()
  local cur = editing
  if not cur or not cur.form then
    return
  end
  local payload, err = edit.payload(cur.form)
  if not payload then
    vim.notify(err or "Title is empty", vim.log.levels.WARN)
    return
  end
  local path = gitlab.issue_path(session.project, cur.iid)
  if cur.kind == "mr" then
    path = gitlab.mr_path(session.project, cur.iid)
  end
  gitlab.request(session, path, function(body, reason)
    if not body then
      vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
      return
    end
    local parsed = cur.kind == "mr" and gitlab.parse_mr(body) or gitlab.parse_issue(body)
    if not parsed then
      vim.notify("Bad GitLab response", vim.log.levels.ERROR)
      return
    end
    if cur.buf and vim.api.nvim_buf_is_valid(cur.buf) then
      vim.bo[cur.buf].modified = false
    end
    vim.notify("Updated " .. (cur.kind == "mr" and "!" or "#") .. tostring(cur.iid), vim.log.levels.INFO)
    replace_row(cur.kind, parsed)
    if state and state.detail and state.detail.iid == parsed.iid then
      state.detail.mr = vim.tbl_extend("force", state.detail.mr or {}, parsed)
    end
    editing = nil
    paint()
    focus_tree()
  end, { method = "PUT", body = vim.json.encode(payload) })
end

local function open_editor(kind, item)
  if not alive() or not item or item.iid == nil then
    return
  end
  editing = { kind = kind, iid = item.iid, form = edit.from_item(kind, item), mode = "form" }
  show_form()
end

local function edit_selected()
  if editing or not state or not alive() then
    return
  end
  local tab = view.tab(state)
  local row = list_rows()[state.selected or 1]
  if not row or (tab ~= "mrs" and tab ~= "issues") then
    return
  end
  local kind = tab == "mrs" and "mr" or "issue"
  local path = kind == "mr" and gitlab.mr_path(session.project, row.iid) or gitlab.issue_path(session.project, row.iid)
  gitlab.request(session, path, function(body, reason)
    if not alive() then
      return
    end
    local parsed
    if body then
      parsed = kind == "mr" and gitlab.parse_mr(body) or gitlab.parse_issue(body)
    end
    if not parsed then
      vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
      return
    end
    open_editor(kind, parsed)
  end)
end

local function prompt_filter()
  if editing or not state then
    return
  end
  vim.ui.input({ prompt = "Filter: ", default = state.query or "" }, function(text)
    if text == nil or not state then
      return
    end
    state.query = text
    state.selected = 1
    state.detail = nil
    paint()
  end)
end

local function prompt_jump()
  if editing or not state then
    return
  end
  vim.ui.input({ prompt = "Jump: " }, function(text)
    if text == nil or text == "" or not state then
      return
    end
    local want = text:gsub("^[#%!]", "")
    local function find(rows)
      for i, row in ipairs(rows) do
        local iid = tostring(row.iid or "")
        local id = tostring(row.id or "")
        if iid == want or id == want or row.name == text or row.name == want then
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
      paint()
      return
    end
    state.selected = at
    state.detail = nil
    paint()
  end)
end

local function bind(target)
  local function map(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = target.bufnr, silent = true, nowait = true })
  end
  map("j", function()
    move(1)
  end)
  map("k", function()
    move(-1)
  end)
  map("l", open_row)
  map("<CR>", open_row)
  map("<Tab>", function()
    step(1)
  end)
  map("<S-Tab>", function()
    step(-1)
  end)
  map("d", review)
  map("e", edit_selected)
  map("o", browser)
  map("/", prompt_filter)
  map("g", prompt_jump)
  map("h", back)
  map("r", function()
    M.open({ reload = true })
  end)
  map("q", function()
    M.close()
  end)
end

local function load_mrs(found)
  session = {
    root = found.root,
    host = found.host,
    project = found.project,
    token = found.token,
  }
  state.host = found.host or ""
  state.project = found.project or ""
  state.root = found.root or ""
  state.branch = found.branch or ""
  gitlab.request(session, gitlab.mr_list_path(session.project), function(body, reason)
    if not alive() then
      return
    end
    state.loading = false
    if not body then
      state.error = reason or "GitLab request failed"
      state.mrs = {}
      paint()
      return
    end
    local mrs, err = gitlab.parse_mrs(body)
    if not mrs then
      state.error = err or "Bad GitLab response"
      state.mrs = {}
      paint()
      return
    end
    state.mrs = mrs
    state.running = gitlab.running_count(mrs)
    state.selected = 1
    local branch = found.branch
    if type(branch) == "string" and branch ~= "" and branch ~= "HEAD" then
      for i, mr in ipairs(mrs) do
        if mr.source_branch == branch then
          state.selected = i
          break
        end
      end
    end
    state.detail = nil
    paint()
  end)
end

function M.restore()
  editing = nil
  if not tree or not tree.winid or not vim.api.nvim_win_is_valid(tree.winid) then
    M.open()
    return
  end
  tree._bsigit = true
  tree._review = nil
  bind(tree)
  paint()
  focus_tree()
end

function M.close()
  editing = nil
  local current = tree
  state = nil
  session = {}
  if current and current._bsigit and current.winid and vim.api.nvim_win_is_valid(current.winid) then
    panel.quit(current)
  end
  if tree == current then
    tree = nil
  end
end

function M.open(opts)
  local reload = type(opts) == "table" and opts.reload == true
  local tree_mod = require("bsi.ui.tree")
  local existing = tree_mod._visible_tree()
  local showing = existing
    and existing._bsigit
    and not existing._review
    and existing.winid
    and vim.api.nvim_win_is_valid(existing.winid)
  if showing and not reload then
    tree = existing
    if state and not state.loading then
      focus_tree()
      return
    end
  end
  if existing and existing.winid and vim.api.nvim_win_is_valid(existing.winid) then
    tree = existing
    tree._bsigit = true
    tree._review = nil
  else
    tree = tree_mod.new()
    tree._bsigit = true
    tree:open()
    tree_mod.the_tree = tree
  end
  editing = nil
  tab_gen = tab_gen + 1
  state = {
    tab = "mrs",
    focus = "side",
    selected = 1,
    query = "",
    loading = true,
    mrs = {},
    running = 0,
    host = "",
    project = "",
    root = "",
  }
  session = {}
  bind(tree)
  paint()
  gitlab.discover(function(found, err)
    if not alive() then
      return
    end
    if not found then
      state.loading = false
      state.error = err or "Not a GitLab project"
      paint()
      return
    end
    load_mrs(found)
  end)
end

return M
