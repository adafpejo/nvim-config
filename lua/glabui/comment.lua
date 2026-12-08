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
  note.saving = true
  gitlab.request(note.session, gitlab.notes_path(note.session.project, note.iid), function(body, reason)
    if notes[buf] == note then
      note.saving = false
    end
    if not body then
      vim.notify(reason or "GitLab request failed", vim.log.levels.ERROR)
      return
    end
    local parsed, err = gitlab.parse_note(body)
    if not parsed then
      vim.notify(err or "Bad GitLab response", vim.log.levels.ERROR)
      return
    end
    if vim.api.nvim_buf_is_valid(buf) then
      vim.bo[buf].modified = false
    end
    vim.notify("Commented on !" .. tostring(note.iid), vim.log.levels.INFO)
  end, {
    method = "POST",
    body = vim.json.encode({ body = text }),
  })
end

function M.open(session, iid)
  local name = "glabui://mr/" .. tostring(iid) .. "/comment"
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

return M
