local M = {}

local function safe(project)
  local text = tostring(project or "project")
  text = text:gsub("[^%w%._%-]", "_")
  if text == "" then
    text = "project"
  end
  return text
end

function M.path(project, iid)
  return vim.fn.stdpath("cache") .. "/glabui/" .. safe(project) .. "/" .. tostring(iid) .. ".json"
end

local function read_file(path)
  local fd = vim.uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local stat = vim.uv.fs_fstat(fd)
  local data
  if stat and stat.size and stat.size > 0 then
    data = vim.uv.fs_read(fd, stat.size, 0)
  end
  vim.uv.fs_close(fd)
  return data
end

local function write_file(path, text)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local fd = vim.uv.fs_open(path, "w", 420)
  if not fd then
    return false
  end
  vim.uv.fs_write(fd, text, 0)
  vim.uv.fs_close(fd)
  return true
end

function M.decode(text)
  if type(text) ~= "string" or text == "" then
    return {}
  end
  local ok, data = pcall(vim.json.decode, text)
  if not ok or type(data) ~= "table" or type(data.files) ~= "table" then
    return {}
  end
  local files = {}
  for path, stat in pairs(data.files) do
    if type(path) == "string" and type(stat) == "table" then
      files[path] = {
        added = tonumber(stat.added) or 0,
        deleted = tonumber(stat.deleted) or 0,
      }
    end
  end
  return files
end

function M.keep(stored, counts)
  local out = {}
  counts = counts or {}
  for path, stat in pairs(stored or {}) do
    local cur = counts[path]
    if
      type(cur) == "table"
      and (tonumber(cur.added) or 0) == stat.added
      and (tonumber(cur.deleted) or 0) == stat.deleted
    then
      out[path] = {
        added = stat.added,
        deleted = stat.deleted,
      }
    end
  end
  return out
end

function M.stored(project, iid)
  return M.decode(read_file(M.path(project, iid)) or "")
end

function M.load(project, iid, counts)
  local stored = M.stored(project, iid)
  if counts == nil then
    return stored
  end
  return M.keep(stored, counts)
end

function M.save(project, iid, marks)
  local files = {}
  for path, stat in pairs(marks or {}) do
    if type(path) == "string" and type(stat) == "table" then
      files[path] = {
        added = tonumber(stat.added) or 0,
        deleted = tonumber(stat.deleted) or 0,
      }
    end
  end
  write_file(M.path(project, iid), vim.json.encode({ files = files }))
end

function M.toggle(project, iid, path, counts, marks)
  marks = M.keep(marks, counts)
  local cur = counts and counts[path]
  if type(path) ~= "string" or path == "" or type(cur) ~= "table" then
    M.save(project, iid, marks)
    return marks
  end
  if marks[path] then
    marks[path] = nil
  else
    marks[path] = {
      added = tonumber(cur.added) or 0,
      deleted = tonumber(cur.deleted) or 0,
    }
  end
  M.save(project, iid, marks)
  return marks
end

return M
