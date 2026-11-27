local M = {}

local function norm_path(p)
  if not p or p == "" then
    return p
  end
  p = vim.fn.fnamemodify(p, ":p")
  p = vim.fn.resolve(p)
  return p:gsub("/+$", "")
end

local function abs_join(root, rel)
  rel = (rel or ""):gsub("^/+", ""):gsub("/+$", "")
  if rel == "" then
    return nil
  end
  return norm_path(root .. "/" .. rel)
end

local function nul_fields(stdout)
  local fields = {}
  if not stdout or stdout == "" then
    return fields
  end
  for field in vim.gsplit(stdout, "\0", { plain = true, trimempty = true }) do
    fields[#fields + 1] = field
  end
  return fields
end

local function merge_untracked(map, stdout, git_root)
  local root = norm_path(git_root or "")
  if root == "" or not stdout or stdout == "" then
    return
  end
  for rel in vim.gsplit(stdout, "\0", { plain = true, trimempty = true }) do
    local abs = abs_join(root, rel)
    if abs and not map[abs] then
      map[abs] = "A "
    end
  end
end

local function xy_for(status)
  local kind = (status or ""):sub(1, 1)
  if kind == "A" then
    return "A "
  end
  if kind == "D" then
    return "D "
  end
  if kind == "M" or kind == "T" then
    return " M"
  end
  if kind == "R" or kind == "C" then
    return "R "
  end
  return nil
end

function M.parse_name_status(stdout, git_root)
  local map = {}
  local rename = {}
  local root = norm_path(git_root or "")
  if root == "" then
    return map, rename
  end
  local fields = nul_fields(stdout)
  local i = 1
  while i <= #fields do
    local status = fields[i]
    local kind = (status or ""):sub(1, 1)
    local xy = xy_for(status)
    i = i + 1
    if kind == "R" or kind == "C" then
      local old_rel = fields[i]
      local new_rel = fields[i + 1]
      i = i + 2
      local abs = abs_join(root, new_rel)
      if xy and abs and old_rel and old_rel ~= "" then
        map[abs] = xy
        rename[abs] = old_rel:gsub("^/+", ""):gsub("/+$", "")
      end
    else
      local rel = fields[i]
      i = i + 1
      local abs = abs_join(root, rel)
      if xy and abs then
        map[abs] = xy
      end
    end
  end
  return map, rename
end

function M.parse_numstat(stdout, git_root)
  local into = {}
  local root = norm_path(git_root or "")
  if root == "" then
    return into
  end
  local fields = nul_fields(stdout)
  local i = 1
  while i <= #fields do
    local added, deleted, path = fields[i]:match("^(%S+)\t(%S+)\t(.+)$")
    i = i + 1
    if added and path then
      local nxt = fields[i]
      if nxt and not nxt:match("^%S+\t%S+\t") then
        path = nxt
        i = i + 1
      end
      local abs = abs_join(root, path)
      if abs then
        local cur = into[abs]
        local a = tonumber(added) or 0
        local d = tonumber(deleted) or 0
        if added == "-" then
          a = 0
        end
        if deleted == "-" then
          d = 0
        end
        if cur then
          cur.added = cur.added + a
          cur.deleted = cur.deleted + d
        else
          into[abs] = { added = a, deleted = d }
        end
      end
    end
  end
  return into
end

local function git(root, args, cb)
  local cmd = { "git", "--no-optional-locks" }
  for _, arg in ipairs(args) do
    cmd[#cmd + 1] = arg
  end
  vim.system(cmd, { cwd = root, text = true, timeout = 8000 }, cb)
end

function M.fetch(start_path, done)
  if not start_path or start_path == "" then
    vim.schedule(function()
      done(nil, "Not a git repository")
    end)
    return
  end
  git(start_path, { "rev-parse", "--show-toplevel" }, function(top)
    if not top or top.code ~= 0 then
      vim.schedule(function()
        done(nil, "Not a git repository")
      end)
      return
    end
    local root = norm_path((top.stdout or ""):gsub("%s+$", ""))
    if not root or root == "" then
      vim.schedule(function()
        done(nil, "Not a git repository")
      end)
      return
    end
    git(root, { "symbolic-ref", "refs/remotes/origin/HEAD" }, function(sym)
      local candidates = {}
      if sym and sym.code == 0 then
        local ref = (sym.stdout or ""):gsub("%s+", "")
        ref = ref:gsub("^refs/remotes/origin/", "origin/")
        if ref ~= "" then
          candidates[#candidates + 1] = ref
        end
      end
      for _, ref in ipairs({ "origin/main", "origin/master", "main", "master" }) do
        candidates[#candidates + 1] = ref
      end
      local function try(at)
        local ref = candidates[at]
        if not ref then
          vim.schedule(function()
            done(nil, "No base branch")
          end)
          return
        end
        git(root, { "rev-parse", "--verify", "--quiet", ref }, function(check)
          if not check or check.code ~= 0 then
            try(at + 1)
            return
          end
          git(root, { "merge-base", "HEAD", ref }, function(base_obj)
            local base = base_obj and base_obj.code == 0 and (base_obj.stdout or ""):gsub("%s+", "") or ""
            if base == "" then
              vim.schedule(function()
                done(nil, "No base branch")
              end)
              return
            end
            local pending = 3
            local name_out, num_out, untracked_out
            local failed = false
            local function finish()
              pending = pending - 1
              if pending > 0 then
                return
              end
              vim.schedule(function()
                if failed then
                  done(nil, "Not a git repository")
                  return
                end
                local map, rename = M.parse_name_status(name_out or "", root)
                local numstat = M.parse_numstat(num_out or "", root)
                merge_untracked(map, untracked_out or "", root)
                done({
                  root = root,
                  base = base,
                  label = ref,
                  map = map,
                  rename = rename,
                  numstat = numstat,
                })
              end)
            end
            git(root, { "diff", "--name-status", "--find-renames", "-z", base }, function(obj)
              if not obj or obj.code ~= 0 then
                failed = true
              else
                name_out = obj.stdout or ""
              end
              finish()
            end)
            git(root, { "diff", "--numstat", "--find-renames", "-z", base }, function(obj)
              if not obj or obj.code ~= 0 then
                failed = true
              else
                num_out = obj.stdout or ""
              end
              finish()
            end)
            git(root, { "ls-files", "-z", "--others", "--exclude-standard" }, function(obj)
              if not obj or obj.code ~= 0 then
                failed = true
              else
                untracked_out = obj.stdout or ""
              end
              finish()
            end)
          end)
        end)
      end
      try(1)
    end)
  end)
end

return M
