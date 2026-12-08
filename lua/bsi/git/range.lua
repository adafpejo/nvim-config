local branch = require("bsi.git.branch")

local M = {}

local function git(root, args, cb)
  local cmd = { "git", "--no-optional-locks" }
  for _, arg in ipairs(args) do
    cmd[#cmd + 1] = arg
  end
  vim.system(cmd, { cwd = root, text = true, timeout = 15000 }, cb)
end

function M.fetch(root, base, head, done)
  if not root or root == "" or not base or base == "" or not head or head == "" then
    vim.schedule(function()
      done(nil, "Missing review range")
    end)
    return
  end
  local pending = 2
  local name_out, num_out
  local failed = false
  local function finish()
    pending = pending - 1
    if pending > 0 then
      return
    end
    vim.schedule(function()
      if failed then
        done(nil, "Failed to diff merge request")
        return
      end
      local map, rename = branch.parse_name_status(name_out or "", root)
      local numstat = branch.parse_numstat(num_out or "", root)
      done({
        root = root,
        base = base,
        head = head,
        map = map,
        rename = rename,
        numstat = numstat,
      })
    end)
  end
  git(root, { "diff", "--name-status", "--find-renames", "-z", base, head }, function(obj)
    if not obj or obj.code ~= 0 then
      failed = true
    else
      name_out = obj.stdout or ""
    end
    finish()
  end)
  git(root, { "diff", "--numstat", "--find-renames", "-z", base, head }, function(obj)
    if not obj or obj.code ~= 0 then
      failed = true
    else
      num_out = obj.stdout or ""
    end
    finish()
  end)
end

local function git_wait(root, args, cb)
  local cmd = { "git", "-C", root, "--no-optional-locks" }
  for _, arg in ipairs(args) do
    cmd[#cmd + 1] = arg
  end
  vim.system(cmd, { text = true, timeout = 60000 }, function(obj)
    vim.schedule(function()
      cb(obj)
    end)
  end)
end

function M.diff_text(root, base, head, done)
  if not root or root == "" or not base or base == "" or not head or head == "" then
    vim.schedule(function()
      done(nil, "Missing review range")
    end)
    return
  end
  git_wait(root, { "diff", "--no-color", "--find-renames", base, head }, function(obj)
    if not obj or obj.code ~= 0 then
      done(nil, "Failed to diff merge request")
      return
    end
    done(obj.stdout or "")
  end)
end

local function sha_of(obj)
  if not obj or obj.code ~= 0 then
    return nil
  end
  local sha = (obj.stdout or ""):match("%x+")
  if sha and #sha >= 7 then
    return sha
  end
end

function M.resolve_mr(root, mr, done)
  if not root or root == "" or type(mr) ~= "table" or not tonumber(mr.iid) then
    vim.schedule(function()
      done(nil, "Missing merge request")
    end)
    return
  end
  local iid = tonumber(mr.iid)
  local function fail(message)
    done(nil, message)
  end
  local function finish(head_sha, target_sha)
    git_wait(root, { "merge-base", head_sha, target_sha }, function(obj)
      local base = sha_of(obj)
      if not base then
        fail("No merge base for !" .. tostring(iid))
        return
      end
      done({ base = base, head = head_sha })
    end)
  end
  local function use_target(head_sha, target_sha)
    if not target_sha then
      fail("Failed to fetch " .. ((mr.target_branch and mr.target_branch ~= "") and mr.target_branch or "target"))
      return
    end
    finish(head_sha, target_sha)
  end
  local function after_head(head_sha)
    local target = mr.target_branch or ""
    if target == "" then
      fail("Merge request has no target branch")
      return
    end
    local function origin_target()
      git_wait(root, { "rev-parse", "--verify", "--quiet", "origin/" .. target }, function(fallback)
        use_target(head_sha, sha_of(fallback))
      end)
    end
    git_wait(root, { "fetch", "--no-tags", "origin", target }, function(fetched)
      if not fetched or fetched.code ~= 0 then
        origin_target()
        return
      end
      git_wait(root, { "rev-parse", "FETCH_HEAD" }, function(parsed)
        local sha = sha_of(parsed)
        if sha then
          use_target(head_sha, sha)
          return
        end
        origin_target()
      end)
    end)
  end
  local function fetch_source()
    local source = mr.source_branch or ""
    if source == "" then
      fail("Failed to fetch !" .. tostring(iid))
      return
    end
    git_wait(root, { "fetch", "--no-tags", "origin", source }, function(obj)
      if not obj or obj.code ~= 0 then
        fail("Failed to fetch !" .. tostring(iid))
        return
      end
      git_wait(root, { "rev-parse", "FETCH_HEAD" }, function(parsed)
        local sha = sha_of(parsed)
        if not sha then
          fail("Failed to fetch !" .. tostring(iid))
          return
        end
        after_head(sha)
      end)
    end)
  end
  git_wait(root, { "fetch", "--no-tags", "origin", "refs/merge-requests/" .. tostring(iid) .. "/head" }, function(obj)
    if obj and obj.code == 0 then
      git_wait(root, { "rev-parse", "FETCH_HEAD" }, function(parsed)
        local sha = sha_of(parsed)
        if sha then
          after_head(sha)
          return
        end
        fetch_source()
      end)
      return
    end
    fetch_source()
  end)
end

return M
