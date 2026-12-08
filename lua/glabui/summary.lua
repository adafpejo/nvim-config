local config = require("bsi.config")
local gitlab = require("bsi.git.gitlab")

local M = {}

local drafts = {}
local review_owner = {}
local last_buf
local DESC_LIMIT = 1048576

local function normalize(text)
  text = tostring(text or "")
  text = text:gsub("\r\n", "\n")
  text = text:gsub("%s+$", "")
  return text
end

local function argv_of(cmd)
  if type(cmd) == "table" then
    if #cmd == 0 then
      return nil
    end
    local argv = {}
    for i, part in ipairs(cmd) do
      argv[i] = tostring(part)
    end
    return argv
  end
  if type(cmd) == "string" and cmd ~= "" then
    return { "sh", "-c", cmd }
  end
  return nil
end

function M.command()
  return argv_of(config.glabui_summary_cmd)
end

local function command_log(obj)
  local err = ""
  if obj and type(obj.stderr) == "string" then
    err = obj.stderr
  end
  local lines = {}
  for line in (err .. "\n"):gmatch("([^\n]*)\n") do
    local trimmed = line:gsub("\27%[[0-9;]*m", "")
    trimmed = trimmed:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed ~= "" and trimmed ~= "Working..." then
      if #trimmed > 200 then
        trimmed = trimmed:sub(1, 197) .. "..."
      end
      lines[#lines + 1] = trimmed
    end
  end
  if #lines > 80 then
    local tail = {}
    for i = #lines - 79, #lines do
      tail[#tail + 1] = lines[i]
    end
    return tail
  end
  return lines
end

local function fail_text(lines)
  local chosen = lines[#lines] or ""
  if chosen == "" then
    return "Summary command failed"
  end
  return chosen
end

local LOCK_NAME = {
  ["package-lock.json"] = true,
  ["yarn.lock"] = true,
  ["pnpm-lock.yaml"] = true,
  ["bun.lock"] = true,
  ["bun.lockb"] = true,
  ["Cargo.lock"] = true,
  ["go.sum"] = true,
  ["composer.lock"] = true,
  ["Gemfile.lock"] = true,
  ["poetry.lock"] = true,
  ["Package.resolved"] = true,
  ["packages.lock.json"] = true,
  ["npm-shrinkwrap.json"] = true,
  ["pubspec.lock"] = true,
  ["mix.lock"] = true,
  ["flake.lock"] = true,
}

local function summary_limit()
  local n = tonumber(config.glabui_summary_chars)
  if not n or n < 200 then
    return 180000
  end
  return math.floor(n)
end

local function tree_has(path, dir)
  if path == dir or path:sub(1, #dir + 1) == dir .. "/" then
    return true
  end
  return path:find("/" .. dir .. "/", 1, true) ~= nil
end

local function noisy_path(path)
  local name = path:match("([^/]+)$") or path
  if LOCK_NAME[name] then
    return true
  end
  if name:match("%.min%.js$") or name:match("%.min%.css$") or name:match("%.map$") or name:match("%.snap$") then
    return true
  end
  return tree_has(path, "vendor")
    or tree_has(path, "node_modules")
    or tree_has(path, "dist")
    or tree_has(path, "build")
    or tree_has(path, "third_party")
end

local function path_of(body)
  local quoted = body:match('^diff %-%-git "a/.-" "b/([^"]+)"')
  if quoted and quoted ~= "" then
    return quoted
  end
  local _, path = body:match("^diff %-%-git a/(.-) b/([^\n]+)")
  if path and path ~= "" then
    return (path:gsub("%s+$", ""))
  end
  return ""
end

local function split_patches(text)
  local marks = {}
  local pos = 1
  while pos <= #text do
    local at = text:find("diff --git ", pos, true)
    if not at then
      break
    end
    if at == 1 or text:sub(at - 1, at - 1) == "\n" then
      marks[#marks + 1] = at
    end
    pos = at + 11
  end
  if #marks == 0 then
    return {}
  end
  local parts = {}
  for i, at in ipairs(marks) do
    local to = i == #marks and #text or (marks[i + 1] - 1)
    local body = text:sub(at, to)
    parts[#parts + 1] = { path = path_of(body), body = body }
  end
  return parts
end

local function cut_at(body, room)
  if room < 1 then
    return ""
  end
  if #body <= room then
    return body
  end
  if room < 24 then
    return body:sub(1, room)
  end
  local slice = body:sub(1, room - 16)
  local nl = slice:match(".*()\n")
  if nl and nl > 16 then
    slice = slice:sub(1, nl)
  end
  return slice .. "... truncated\n"
end

local function clip_index(lines, budget)
  if budget < 1 then
    return ""
  end
  if #table.concat(lines, "\n") <= budget then
    return table.concat(lines, "\n")
  end
  local kept = {}
  for i, line in ipairs(lines) do
    local hidden = #lines - i
    local trial = table.concat(kept, "\n")
    if trial ~= "" then
      trial = trial .. "\n"
    end
    trial = trial .. line
    if hidden > 0 then
      if #trial + #("\nand " .. tostring(hidden + 1) .. " more omitted") > budget then
        if #kept == 0 then
          return cut_at(line, budget)
        end
        return table.concat(kept, "\n") .. "\nand " .. tostring(#lines - #kept) .. " more omitted"
      end
    elseif #trial > budget then
      if #kept == 0 then
        return cut_at(line, budget)
      end
      return table.concat(kept, "\n") .. "\nand 1 more omitted"
    end
    kept[#kept + 1] = line
  end
  return table.concat(kept, "\n")
end

local function fit_diff(text, limit)
  if #text <= limit then
    return text
  end
  local parts = split_patches(text)
  if #parts == 0 then
    return cut_at(text, limit)
  end
  local index_budget = math.min(16000, math.floor(limit / 5))
  if index_budget > limit - 64 then
    index_budget = math.max(0, limit - 64)
  end
  local patch_budget = limit - index_budget - 1
  if patch_budget < 64 then
    return cut_at(text, limit)
  end
  local use = {}
  local used = 0
  local deferred = {}
  for i, part in ipairs(parts) do
    if noisy_path(part.path) then
      deferred[#deferred + 1] = i
    elseif used + #part.body <= patch_budget then
      use[i] = "shown"
      used = used + #part.body
    else
      use[i] = "omitted"
    end
  end
  for _, i in ipairs(deferred) do
    local part = parts[i]
    if used + #part.body <= patch_budget then
      use[i] = "shown"
      used = used + #part.body
    else
      use[i] = "omitted"
    end
  end
  local bodies = {}
  local shown = 0
  for i, part in ipairs(parts) do
    if use[i] == "shown" then
      shown = shown + 1
      bodies[#bodies + 1] = part.body
    end
  end
  if shown == 0 then
    local pick = 1
    for i, part in ipairs(parts) do
      if not noisy_path(part.path) then
        pick = i
        break
      end
    end
    use[pick] = "truncated"
    bodies[1] = cut_at(parts[pick].body, patch_budget)
  end
  local lines = { string.format("%d files, %d shown", #parts, shown) }
  for i, part in ipairs(parts) do
    local name = part.path
    if name == "" then
      name = "file"
    end
    lines[#lines + 1] = name .. " " .. (use[i] or "omitted")
  end
  local patches = table.concat(bodies, "")
  local room = limit - #patches - 1
  if room < 16 then
    local raw = patches ~= "" and patches or text
    return cut_at(raw, limit)
  end
  local out = clip_index(lines, room) .. "\n" .. patches
  if #out > limit then
    return cut_at(out, limit)
  end
  return out
end

function M.run(diff, cb, cwd)
  local argv = M.command()
  if not argv then
    vim.schedule(function()
      cb(nil, "No summary command")
    end)
    return
  end
  local timeout = tonumber(config.glabui_summary_timeout) or 120000
  local source = diff or ""
  local stdin = fit_diff(source, summary_limit())
  if stdin ~= source then
    vim.notify("Summary diff shortened to fit the model", vim.log.levels.WARN)
  end
  local opts = {
    stdin = stdin,
    text = true,
    timeout = timeout,
  }
  if type(cwd) == "string" and cwd ~= "" then
    opts.cwd = cwd
  end
  vim.system(argv, opts, function(obj)
    vim.schedule(function()
      if not obj or obj.code ~= 0 then
        local log = command_log(obj)
        cb(nil, fail_text(log), log)
        return
      end
      local text = normalize(obj.stdout)
      if text == "" then
        cb(nil, "Summary command returned nothing")
        return
      end
      cb(text)
    end)
  end)
end

local function read_text(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return ""
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  return normalize(table.concat(lines, "\n"))
end

function M.find(iid)
  for buf, draft in pairs(drafts) do
    if draft.iid == iid and vim.api.nvim_buf_is_valid(buf) then
      return buf
    end
  end
end

function M.text(iid)
  local buf = M.find(iid)
  if not buf then
    return nil
  end
  return read_text(buf)
end

function M.write(buf, text)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local norm = normalize(text)
  local lines = {}
  if norm ~= "" then
    lines = vim.split(norm, "\n", { plain = true })
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = true
  local draft = drafts[buf]
  if draft and draft.on_change then
    draft.on_change(read_text(buf))
  end
end

function M.last()
  if last_buf and vim.api.nvim_buf_is_valid(last_buf) and drafts[last_buf] then
    return last_buf
  end
end

function M.focus(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local wins = vim.fn.win_findbuf(buf)
  if #wins > 0 then
    vim.api.nvim_set_current_win(wins[1])
    return
  end
  local cur = vim.api.nvim_get_current_buf()
  local parked
  if cur ~= buf and vim.api.nvim_buf_is_valid(cur) and vim.bo[cur].modified then
    parked = vim.bo[cur].bufhidden
    vim.bo[cur].bufhidden = "hide"
  end
  local hidden = vim.o.hidden
  vim.o.hidden = true
  local ok, err = pcall(vim.api.nvim_set_current_buf, buf)
  vim.o.hidden = hidden
  if parked and vim.api.nvim_buf_is_valid(cur) then
    vim.bo[cur].bufhidden = parked
  end
  if not ok then
    error(err)
  end
end

local function transaction_lines(iid, remote, local_text)
  local header = "update !" .. tostring(iid)
  local lines = { header, "set description", "" }
  if remote == local_text then
    lines[#lines + 1] = "No changes"
    return lines
  end
  local ok, diff = pcall(vim.diff, remote .. "\n", local_text .. "\n", {
    result_type = "unified",
    ctxlen = 3,
  })
  if not ok or type(diff) ~= "string" or diff == "" then
    lines[#lines + 1] = "No changes"
    return lines
  end
  for _, line in ipairs(vim.split(diff, "\n", { plain = true })) do
    lines[#lines + 1] = line
  end
  return lines
end

local function close_review(buf)
  local owner = review_owner[buf]
  local wins = vim.api.nvim_list_wins()
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if #wins > 1 and vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  if owner and vim.api.nvim_buf_is_valid(owner) then
    M.focus(owner)
  end
end

local function show_review(draft, draft_buf, lines)
  local buf = draft.review_buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(false, true)
    draft.review_buf = buf
    review_owner[buf] = draft_buf
    vim.bo[buf].buftype = "acwrite"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "diff"
    pcall(vim.api.nvim_buf_set_name, buf, "glabui://mr/" .. tostring(draft.iid) .. "/transaction")
    local function apply()
      M.apply(buf)
    end
    vim.keymap.set("n", "<C-s>", apply, { buffer = buf, silent = true, nowait = true })
    vim.api.nvim_create_autocmd("BufWriteCmd", {
      buffer = buf,
      callback = function()
        M.apply(buf)
      end,
    })
    vim.keymap.set("n", "q", function()
      close_review(buf)
    end, { buffer = buf, silent = true, nowait = true })
    vim.keymap.set("n", "<Esc>", function()
      close_review(buf)
    end, { buffer = buf, silent = true, nowait = true })
    vim.api.nvim_create_autocmd("BufWipeout", {
      buffer = buf,
      callback = function()
        if drafts[draft_buf] and drafts[draft_buf].review_buf == buf then
          drafts[draft_buf].review_buf = nil
        end
        review_owner[buf] = nil
      end,
    })
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  local wins = vim.fn.win_findbuf(buf)
  if #wins == 0 then
    local draft_wins = vim.fn.win_findbuf(draft_buf)
    if #draft_wins > 0 then
      vim.api.nvim_set_current_win(draft_wins[1])
    end
    vim.cmd("botright 14split")
    vim.api.nvim_win_set_buf(0, buf)
  else
    vim.api.nvim_set_current_win(wins[1])
  end
end

function M.review(buf)
  local draft = drafts[buf]
  if not draft or draft.saving then
    return
  end
  local text = read_text(buf)
  local ticket = (draft.ticket or 0) + 1
  draft.ticket = ticket
  gitlab.request(draft.session, gitlab.mr_path(draft.session.project, draft.iid), function(body, reason)
    if drafts[buf] ~= draft or draft.ticket ~= ticket then
      return
    end
    if not body then
      vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
      return
    end
    local parsed, err = gitlab.parse_mr(body)
    if not parsed then
      vim.notify(err or "Bad GitLab response", vim.log.levels.ERROR)
      return
    end
    local remote = normalize(parsed.description)
    local local_text = read_text(buf)
    draft.remote = remote
    draft.reviewed = local_text
    show_review(draft, buf, transaction_lines(draft.iid, remote, local_text))
  end)
end

function M.apply(review_buf)
  local draft_buf = review_owner[review_buf]
  local draft = draft_buf and drafts[draft_buf]
  if not draft or draft.saving then
    return
  end
  local text = read_text(draft_buf)
  if draft.reviewed == nil or text ~= draft.reviewed then
    vim.notify("Summary changed", vim.log.levels.INFO)
    M.review(draft_buf)
    return
  end
  if text == (draft.remote or "") then
    vim.notify("No changes", vim.log.levels.INFO)
    return
  end
  if #text > DESC_LIMIT then
    vim.notify("Summary is longer than GitLab allows", vim.log.levels.ERROR)
    return
  end
  draft.saving = true
  gitlab.request(draft.session, gitlab.mr_path(draft.session.project, draft.iid), function(body, reason)
    if drafts[draft_buf] == draft then
      draft.saving = false
    end
    if not body then
      vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
      return
    end
    local parsed, err = gitlab.parse_mr(body)
    if not parsed then
      vim.notify(err or "Bad GitLab response", vim.log.levels.ERROR)
      return
    end
    if vim.api.nvim_buf_is_valid(draft_buf) then
      vim.bo[draft_buf].modified = false
    end
    close_review(review_buf)
    vim.notify("Updated !" .. tostring(draft.iid), vim.log.levels.INFO)
  end, {
    method = "PUT",
    body = vim.json.encode({ description = text }),
  })
end

local function track(buf, session, iid)
  local draft = drafts[buf]
  if not draft then
    draft = {
      session = {
        host = session.host,
        project = session.project,
        token = session.token,
      },
      iid = iid,
    }
    drafts[buf] = draft
  end
  last_buf = buf
  return draft
end

function M.open(session, iid, text, opts)
  opts = opts or {}
  local existing = M.find(iid)
  if not existing then
    local named = vim.fn.bufnr("glabui://mr/" .. tostring(iid) .. "/summary")
    if named ~= -1 and vim.api.nvim_buf_is_valid(named) then
      existing = named
    end
  end
  if existing then
    local draft = track(existing, session, iid)
    if opts.on_change then
      draft.on_change = opts.on_change
    end
    if opts.focus ~= false then
      M.focus(existing)
    end
    return existing
  end
  local buf = vim.api.nvim_create_buf(true, false)
  local name = "glabui://mr/" .. tostring(iid) .. "/summary"
  local clash = vim.fn.bufnr(name)
  if clash ~= -1 and clash ~= buf then
    pcall(vim.api.nvim_buf_delete, clash, { force = true })
  end
  pcall(vim.api.nvim_buf_set_name, buf, name)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"
  local norm = normalize(text)
  local lines = {}
  if norm ~= "" then
    lines = vim.split(norm, "\n", { plain = true })
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = true
  local draft = track(buf, session, iid)
  draft.on_change = opts.on_change
  local function update()
    M.review(buf)
  end
  vim.keymap.set("n", "<C-s>", update, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("i", "<C-s>", function()
    vim.cmd.stopinsert()
    vim.schedule(update)
  end, { buffer = buf, silent = true })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = buf,
    callback = function()
      M.review(buf)
    end,
  })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    buffer = buf,
    callback = function()
      local draft = drafts[buf]
      if draft and draft.on_change then
        draft.on_change(read_text(buf))
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    callback = function()
      local draft = drafts[buf]
      drafts[buf] = nil
      if not draft or not draft.review_buf or not vim.api.nvim_buf_is_valid(draft.review_buf) then
        return
      end
      local review = draft.review_buf
      local hold = vim.api.nvim_create_buf(false, true)
      vim.bo[hold].buftype = "nofile"
      vim.bo[hold].bufhidden = "wipe"
      vim.bo[hold].swapfile = false
      for _, win in ipairs(vim.fn.win_findbuf(review)) do
        if vim.api.nvim_win_is_valid(win) then
          pcall(vim.api.nvim_win_set_buf, win, hold)
        end
      end
      if vim.api.nvim_buf_is_valid(review) then
        pcall(vim.api.nvim_buf_delete, review, { force = true })
      end
    end,
  })
  if opts.focus ~= false then
    M.focus(buf)
    vim.notify("Local summary for !" .. tostring(iid) .. "  <C-s> reviews the update", vim.log.levels.INFO)
  end
  return buf
end

return M
