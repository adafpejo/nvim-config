local range = require("bsi.git.range")
local panel = require("bsi.ui.bsi_diff_view_panel")
local tree_mod = require("bsi.ui.tree")

local function norm(path)
  return vim.fn.resolve(vim.fn.fnamemodify(path, ":p")):gsub("/+$", "")
end

local function git(cwd, args)
  local cmd = { "git", "-C", cwd }
  for _, arg in ipairs(args) do
    cmd[#cmd + 1] = arg
  end
  local out = vim.system(cmd, { text = true }):wait()
  assert.equals(0, out.code, (out.stderr or "") .. (out.stdout or ""))
  return (out.stdout or ""):gsub("%s+$", "")
end

local function write_file(path, text)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local fd = assert(vim.uv.fs_open(path, "w", 420))
  assert(vim.uv.fs_write(fd, text, 0))
  vim.uv.fs_close(fd)
end

describe("bsi.git.range", function()
  local tmp

  before_each(function()
    tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp, "p")
    tmp = vim.fn.resolve(tmp)
  end)

  after_each(function()
    if tmp then
      vim.fn.delete(tmp, "rf")
      tmp = nil
    end
  end)

  it("diffs two commits and reviews those blobs", function()
    git(tmp, { "init" })
    git(tmp, { "config", "user.email", "t@example.com" })
    git(tmp, { "config", "user.name", "t" })
    write_file(tmp .. "/a.txt", "old\n")
    git(tmp, { "add", "a.txt" })
    git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "base" })
    local base = git(tmp, { "rev-parse", "HEAD" })
    write_file(tmp .. "/a.txt", "new\n")
    write_file(tmp .. "/b.txt", "added\n")
    git(tmp, { "add", "a.txt", "b.txt" })
    git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "head" })
    local head = git(tmp, { "rev-parse", "HEAD" })
    write_file(tmp .. "/a.txt", "DIRTY\n")
    write_file(tmp .. "/c.txt", "extra\n")

    local info
    range.fetch(tmp, base, head, function(got, reason)
      info = { got = got, reason = reason }
    end)
    assert.is_true(vim.wait(4000, function()
      return info ~= nil
    end))
    assert.is_not_nil(info.got, info.reason)
    local root = norm(tmp)
    assert.equals(" M", info.got.map[norm(root .. "/a.txt")])
    assert.equals("A ", info.got.map[norm(root .. "/b.txt")])
    assert.is_nil(info.got.map[norm(root .. "/c.txt")])
    assert.equals(1, info.got.numstat[norm(root .. "/b.txt")].added)

    tree_mod.open_mr_review({
      root = tmp,
      base = base,
      head = head,
      head_label = "!7",
      base_label = "main",
    })
    local tree = tree_mod._visible_tree()
    assert.is_not_nil(tree)
    assert.is_true(vim.wait(4000, function()
      return tree._review and tree._review.head == head and not tree._refreshing
    end))
    local bar = vim.wo[tree.winid].winbar or ""
    assert.is_truthy(bar:find("!7", 1, true))
    assert.is_truthy(bar:find("main", 1, true))
    assert.is_true(vim.wait(4000, function()
      if not tree._bsi_a_buf or not tree._bsi_b_buf then
        return false
      end
      local left = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, -1, false), "\n")
      local right = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_b_buf, 0, -1, false), "\n")
      return left:find("new", 1, true) and not left:find("DIRTY", 1, true) and right:find("old", 1, true)
    end))
    local left_bar = vim.wo[tree._bsi_a].winbar or ""
    local right_bar = vim.wo[tree._bsi_b].winbar or ""
    assert.is_truthy(left_bar:find("!7", 1, true))
    assert.is_truthy(right_bar:find("main", 1, true))

    local notes = {}
    local old_notify = vim.notify
    vim.notify = function(msg)
      notes[#notes + 1] = msg
    end
    panel.discard(tree)
    vim.notify = old_notify
    assert.is_truthy(table.concat(notes, "\n"):find("read-only", 1, true))
    assert.equals("DIRTY", table.concat(vim.fn.readfile(tmp .. "/a.txt"), "\n"))
    assert.is_not_nil(tree._review)
    tree._review.iid = 7
    tree._review.project = "marks-test"
    local got
    tree._review.on_comment = function(where)
      got = where
    end
    panel.comment_line(tree, tree._bsi_a)
    assert.equals("new", got.side)
    assert.is_truthy(got.path:find("a.txt", 1, true))
    tree:toggle_reviewed()
    local marked = vim.wo[tree.winid].winbar or ""
    assert.is_truthy(marked:find("1/", 1, true))
    local closed = false
    tree._review.on_close = function()
      closed = true
    end
    panel.quit(tree)
    assert.is_true(closed)
  end)

  it("returns the diff between two commits and ignores the worktree", function()
    git(tmp, { "init" })
    git(tmp, { "config", "user.email", "t@example.com" })
    git(tmp, { "config", "user.name", "t" })
    write_file(tmp .. "/a.txt", "old\n")
    git(tmp, { "add", "a.txt" })
    git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "base" })
    local base = git(tmp, { "rev-parse", "HEAD" })
    write_file(tmp .. "/a.txt", "new\n")
    git(tmp, { "add", "a.txt" })
    git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "head" })
    local head = git(tmp, { "rev-parse", "HEAD" })
    write_file(tmp .. "/a.txt", "DIRTY\n")

    local info
    range.diff_text(tmp, base, head, function(got, reason)
      info = { got = got, reason = reason }
    end)
    assert.is_true(vim.wait(4000, function()
      return info ~= nil
    end))
    assert.is_not_nil(info.got, info.reason)
    assert.is_truthy(info.got:find("+new", 1, true))
    assert.is_falsy(info.got:find("DIRTY", 1, true))
  end)
end)
