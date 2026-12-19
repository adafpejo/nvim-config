local repos_scan = require("bsi.git.repos")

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

local function fetch_one(root, done)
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
end

local function combine(parent, results)
  local map, rename, numstat = {}, {}, {}
  local repos = {}
  local labels = {}
  for _, info in ipairs(results) do
    repos[info.root] = {
      base = info.base,
      label = info.label,
      rename = info.rename,
    }
    if info.label and info.label ~= "" then
      labels[info.label] = true
    end
    for key, value in pairs(info.map or {}) do
      map[key] = value
    end
    for key, value in pairs(info.rename or {}) do
      rename[key] = value
    end
    for key, value in pairs(info.numstat or {}) do
      numstat[key] = value
    end
  end
  local label
  local count = 0
  for name in pairs(labels) do
    count = count + 1
    label = name
  end
  if count ~= 1 then
    label = "repos"
  end
  return {
    root = parent,
    base = nil,
    label = label,
    map = map,
    rename = rename,
    numstat = numstat,
    repos = repos,
  }
end

function M.fetch(start_path, done)
  if not start_path or start_path == "" then
    vim.schedule(function()
      done(nil, "Not a git repository")
    end)
    return
  end
  git(start_path, { "rev-parse", "--show-toplevel" }, function(top)
    if top and top.code == 0 then
      local root = norm_path((top.stdout or ""):gsub("%s+$", ""))
      if root and root ~= "" then
        fetch_one(root, done)
        return
      end
    end
    local found = repos_scan.discover(start_path)
    if #found == 0 then
      vim.schedule(function()
        done(nil, "Not a git repository")
      end)
      return
    end
    if #found == 1 then
      fetch_one(found[1], done)
      return
    end
    local pending = #found
    local results = {}
    local saw_base_miss = false
    for _, repo in ipairs(found) do
      fetch_one(repo, function(info, reason)
        if info then
          results[#results + 1] = info
        elseif reason == "No base branch" then
          saw_base_miss = true
        end
        pending = pending - 1
        if pending > 0 then
          return
        end
        vim.schedule(function()
          if #results == 0 then
            done(nil, saw_base_miss and "No base branch" or "Not a git repository")
            return
          end
          done(combine(norm_path(start_path), results))
        end)
      end)
    end
  end)
end

function M.parse_branches(stdout)
  local rows = {}
  if not stdout or stdout == "" then
    return rows
  end
  for line in vim.gsplit(stdout, "\n", { plain = true, trimempty = true }) do
    local sha, head, name = line:match("^(%x+)\t(.*)\t(.+)$")
    if sha and name and name ~= "" then
      rows[#rows + 1] = {
        sha = sha,
        name = name,
        head = head == "*",
      }
    end
  end
  return rows
end

function M.list(root, done)
  if not root or root == "" then
    vim.schedule(function()
      done(nil, "Not a git repository")
    end)
    return
  end
  git(root, { "for-each-ref", "--format=%(objectname)%09%(HEAD)%09%(refname:short)", "refs/heads" }, function(obj)
    vim.schedule(function()
      if not obj or obj.code ~= 0 then
        done(nil, "Not a git repository")
        return
      end
      done(M.parse_branches(obj.stdout or ""))
    end)
  end)
end

function M.merge_base(root, commit, done)
  if not root or root == "" or not commit or commit == "" then
    vim.schedule(function()
      done(nil, "No base branch")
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
        git(root, { "merge-base", commit, ref }, function(base_obj)
          local base = base_obj and base_obj.code == 0 and (base_obj.stdout or ""):gsub("%s+", "") or ""
          if base == "" then
            vim.schedule(function()
              done(nil, "No base branch")
            end)
            return
          end
          vim.schedule(function()
            done({ base = base, label = ref })
          end)
        end)
      end)
    end
    try(1)
  end)
end

return M
