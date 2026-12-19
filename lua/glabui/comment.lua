local gitlab = require("bsi.git.gitlab")
local summary = require("glabui.summary")

local M = {}

local notes = {}

local function read_text(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return ""
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  return table.concat(lines, "\n"):gsub("\r\n", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
end

local function post(buf)
  local note = notes[buf]
  if not note or note.saving then
    return
  end
  local text = read_text(buf)
  if text == "" then
    vim.notify("Empty comment", vim.log.levels.WARN)
    return
  end
  local path = gitlab.notes_path(note.session.project, note.iid)
  local payload = vim.json.encode({ body = text })
  if note.position then
    local encoded = gitlab.discussion_body(text, note.position)
    if not encoded then
      vim.notify("Merge request has no diff refs", vim.log.levels.WARN)
      return
    end
    path = gitlab.discussion_path(note.session.project, note.iid)
    payload = encoded
  end
  note.saving = true
  gitlab.request(note.session, path, function(body, reason)
    if notes[buf] == note then
      note.saving = false
    end
    if not body then
      vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
      return
    end
    local parsed, err
    if note.position then
      parsed, err = gitlab.parse_discussion(body)
    else
      parsed, err = gitlab.parse_note(body)
    end
    if not parsed then
      vim.notify(err or "Bad GitLab response", vim.log.levels.ERROR)
      return
    end
    if vim.api.nvim_buf_is_valid(buf) then
      vim.bo[buf].modified = false
    end
    vim.notify("Commented on !" .. tostring(note.iid), vim.log.levels.INFO)
    if note.on_posted then
      note.on_posted(text)
    end
  end, {
    method = "POST",
    body = payload,
  })
end

function M.open(session, iid, position, on_posted)
  local name = "glabui://mr/" .. tostring(iid) .. "/comment"
  if type(position) == "table" then
    local file = position.new_path or position.old_path or "line"
    local line = position.new_line or position.old_line or 0
    name = name .. "/" .. file .. ":" .. tostring(line)
  end
  local existing = vim.fn.bufnr(name)
  if existing ~= -1 and vim.api.nvim_buf_is_valid(existing) then
    return existing
  end
  local buf = vim.api.nvim_create_buf(true, false)
  local clash = vim.fn.bufnr(name)
  if clash ~= -1 and clash ~= buf then
    pcall(vim.api.nvim_buf_delete, clash, { force = true })
  end
  pcall(vim.api.nvim_buf_set_name, buf, name)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
  vim.bo[buf].modified = true
  notes[buf] = {
    session = {
      host = session.host,
      project = session.project,
      token = session.token,
    },
    iid = iid,
    position = position,
    on_posted = on_posted,
  }
  local function save()
    post(buf)
  end
  vim.keymap.set("n", "<C-s>", save, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("i", "<C-s>", function()
    vim.cmd.stopinsert()
    vim.schedule(save)
  end, { buffer = buf, silent = true })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = buf,
    callback = function()
      post(buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    callback = function()
      notes[buf] = nil
    end,
  })
  return buf
end

function M.focus(buf)
  summary.focus(buf)
  local note = notes[buf]
  if note then
    vim.notify("Comment for !" .. tostring(note.iid) .. "  <C-s> posts", vim.log.levels.INFO)
  end
end

function M.focus_split(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.cmd("botright 12split")
  vim.api.nvim_set_current_buf(buf)
  vim.cmd("startinsert")
end

return M
