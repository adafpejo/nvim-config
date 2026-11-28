local M = {}

local SKIP = {
  [".git"] = true,
  node_modules = true,
  vendor = true,
  dist = true,
  build = true,
  target = true,
  [".cache"] = true,
  [".next"] = true,
  [".venv"] = true,
  venv = true,
  coverage = true,
  __pycache__ = true,
}

M.max_depth = 5
M.max_visits = 400

local function norm_path(p)
  if not p or p == "" then
    return ""
  end
  p = vim.fn.fnamemodify(p, ":p")
  p = vim.fn.resolve(p)
  return (p:gsub("/+$", ""))
end

local function is_repo(dir)
  return (vim.uv or vim.loop).fs_stat(dir .. "/.git") ~= nil
end

function M.discover(start_path)
  local start = norm_path(start_path)
  if start == "" then
    return {}
  end
  if is_repo(start) then
    return { start }
  end
  local found = {}
  local seen = { [start] = true }
  local visits = 0
  local function walk(dir, depth)
    if depth > M.max_depth or visits >= M.max_visits then
      return
    end
    visits = visits + 1
    local fd = (vim.uv or vim.loop).fs_scandir(dir)
    if not fd then
      return
    end
    while true do
      local name, typ = (vim.uv or vim.loop).fs_scandir_next(fd)
      if not name then
        break
      end
      if typ == "directory" and name:sub(1, 1) ~= "." and not SKIP[name] then
        local child = norm_path(dir .. "/" .. name)
        if child ~= "" and not seen[child] then
          seen[child] = true
          if is_repo(child) then
            found[#found + 1] = child
          else
            walk(child, depth + 1)
          end
        end
      end
    end
  end
  walk(start, 1)
  table.sort(found)
  return found
end

return M
