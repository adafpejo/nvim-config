local branch = require("bsi.git.branch")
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
  assert.equals(0, out.code, out.stderr or out.stdout)
  return (out.stdout or ""):gsub("%s+$", "")
end

local function write_file(path, text)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local fd = assert(vim.uv.fs_open(path, "w", 420))
  assert(vim.uv.fs_write(fd, text, 0))
  vim.uv.fs_close(fd)
end

describe("bsi.git.branch", function()
  local tmp

  before_each(function()
    tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp, "p")
  end)

  after_each(function()
    if tmp then
      vim.fn.delete(tmp, "rf")
      tmp = nil
    end
  end)

  it("parses name-status and numstat including a rename", function()
    local names = table.concat({
      "M",
      "keep.txt",
      "A",
      "sub/new.txt",
      "D",
      "gone.txt",
      "R100",
      "old.txt",
      "renamed.txt",
      "",
    }, "\0")
    local map, rename = branch.parse_name_status(names, tmp)
    assert.equals(" M", map[norm(tmp .. "/keep.txt")])
    assert.equals("A ", map[norm(tmp .. "/sub/new.txt")])
    assert.equals("D ", map[norm(tmp .. "/gone.txt")])
    assert.equals("R ", map[norm(tmp .. "/renamed.txt")])
    assert.equals("old.txt", rename[norm(tmp .. "/renamed.txt")])
    assert.is_nil(map[norm(tmp .. "/old.txt")])
    local stats = table.concat({
      "1\t2\tkeep.txt",
      "3\t0\told.txt\0renamed.txt",
    }, "\0") .. "\0"
    local nums = branch.parse_numstat(stats, tmp)
    assert.equals(1, nums[norm(tmp .. "/keep.txt")].added)
    assert.equals(2, nums[norm(tmp .. "/keep.txt")].deleted)
    assert.equals(3, nums[norm(tmp .. "/renamed.txt")].added)
    assert.is_nil(nums[norm(tmp .. "/old.txt")])
    local rows = branch.parse_branches("abc\t*\tmain\ndef\t \tfeat\n")
    assert.equals("main", rows[1].name)
    assert.is_true(rows[1].head)
    assert.equals("feat", rows[2].name)
    assert.is_false(rows[2].head)
  end)

  it("lists local branches and their merge base", function()
    git(tmp, { "init" })
    git(tmp, { "config", "user.email", "t@example.com" })
    git(tmp, { "config", "user.name", "t" })
    write_file(tmp .. "/a.txt", "one\n")
    git(tmp, { "add", "a.txt" })
    git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "base" })
    git(tmp, { "branch", "-M", "main" })
    git(tmp, { "checkout", "-b", "feat" })
    write_file(tmp .. "/a.txt", "two\n")
    git(tmp, { "add", "a.txt" })
    git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "feat" })
    local listed
    branch.list(tmp, function(rows, err)
      listed = { rows = rows, err = err }
    end)
    assert.is_true(vim.wait(4000, function()
      return listed ~= nil
    end))
    assert.is_not_nil(listed.rows, listed.err)
    local names = {}
    local feat
    for _, row in ipairs(listed.rows) do
      names[row.name] = true
      if row.name == "feat" then
        feat = row
      end
    end
    assert.is_true(names.main)
    assert.is_true(feat.head)
    local base
    branch.merge_base(tmp, feat.sha, function(info, err)
      base = { info = info, err = err }
    end)
    assert.is_true(vim.wait(4000, function()
      return base ~= nil
    end))
    assert.is_not_nil(base.info, base.err)
    assert.equals("main", base.info.label)
    local main = git(tmp, { "rev-parse", "main" })
    assert.equals(main, base.info.base)
  end)

  it("shows the worktree against the merge base, including uncommitted files", function()
    git(tmp, { "init" })
    git(tmp, { "config", "user.email", "t@example.com" })
    git(tmp, { "config", "user.name", "t" })
    write_file(tmp .. "/base.txt", "old\n")
    write_file(tmp .. "/same.txt", "same\n")
    git(tmp, { "add", "base.txt", "same.txt" })
    git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "base" })
    git(tmp, { "branch", "-M", "main" })
    git(tmp, { "checkout", "-q", "-b", "feature" })
    write_file(tmp .. "/base.txt", "new\n")
    write_file(tmp .. "/added.txt", "added\n")
    git(tmp, { "add", "base.txt", "added.txt" })
    git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "feature" })
    write_file(tmp .. "/base.txt", "dirty\n")
    write_file(tmp .. "/same.txt", "tweaked\n")
    write_file(tmp .. "/staged.txt", "staged\n")
    git(tmp, { "add", "staged.txt" })
    write_file(tmp .. "/extra.txt", "extra\n")

    local info
    branch.fetch(tmp, function(got, reason)
      info = { got = got, reason = reason }
    end)
    assert.is_true(vim.wait(4000, function()
      return info ~= nil
    end))
    assert.is_not_nil(info.got, info.reason)
    assert.equals("main", info.got.label)
    local root = info.got.root
    assert.equals(" M", info.got.map[norm(root .. "/base.txt")])
    assert.equals(" M", info.got.map[norm(root .. "/same.txt")])
    assert.equals("A ", info.got.map[norm(root .. "/added.txt")])
    assert.equals("A ", info.got.map[norm(root .. "/staged.txt")])
    assert.equals("A ", info.got.map[norm(root .. "/extra.txt")])
    assert.equals(1, info.got.numstat[norm(root .. "/added.txt")].added)
    assert.equals(1, info.got.numstat[norm(root .. "/staged.txt")].added)
    assert.is_nil(info.got.numstat[norm(root .. "/extra.txt")])

    local tree = tree_mod.new({ git_view = true, root = tmp })
    tree:open()
    tree._branch_view = true
    tree:_load_git_view()
    assert.is_true(vim.wait(4000, function()
      return tree._branch_base == info.got.base and not tree._refreshing
    end))
    local saw_added, saw_base, saw_same, saw_staged, saw_extra
    for _, node in ipairs(tree.visible_nodes or {}) do
      if node.name == "added.txt" then
        saw_added = node
      elseif node.name == "base.txt" then
        saw_base = node
      elseif node.name == "same.txt" then
        saw_same = node
      elseif node.name == "staged.txt" then
        saw_staged = node
      elseif node.name == "extra.txt" then
        saw_extra = node
      end
    end
    assert.equals("file", saw_added.type)
    assert.equals("A", saw_added.git_letter)
    assert.equals(1, saw_added.git_numstat.added)
    assert.equals("M", saw_base.git_letter)
    assert.equals("M", saw_same.git_letter)
    assert.equals("A", saw_staged.git_letter)
    assert.equals("A", saw_extra.git_letter)
    assert.is_nil(saw_extra.git_numstat)

    panel.show(tree, saw_base.path)
    assert.is_true(vim.wait(4000, function()
      if not tree._bsi_a_buf or not tree._bsi_b_buf then
        return false
      end
      local left = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, -1, false), "\n")
      local right = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_b_buf, 0, -1, false), "\n")
      return left:find("dirty", 1, true) and not left:find("new", 1, true) and right:find("old", 1, true)
    end))
    local left_bar = vim.wo[tree._bsi_a].winbar or ""
    local right_bar = vim.wo[tree._bsi_b].winbar or ""
    assert.is_not_nil(left_bar:find("WORK", 1, true))
    assert.is_nil(left_bar:find("HEAD", 1, true))
    assert.is_not_nil(right_bar:find("main", 1, true))
    local tree_bar = vim.wo[tree.winid].winbar or ""
    assert.is_not_nil(tree_bar:find("main...WORK", 1, true))

    panel.show(tree, saw_extra.path)
    assert.is_true(vim.wait(4000, function()
      if not tree._bsi_a_buf or not tree._bsi_b_buf then
        return false
      end
      local left = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, -1, false), "\n")
      local right = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_b_buf, 0, -1, false), "\n")
      return left:find("extra", 1, true) and not right:find("extra", 1, true)
    end))

    local before = vim.fn.readfile(tmp .. "/base.txt")[1]
    panel.discard(tree)
    assert.equals(before, vim.fn.readfile(tmp .. "/base.txt")[1])
    assert.equals(1, vim.fn.filereadable(tmp .. "/added.txt"))
    assert.equals(1, vim.fn.filereadable(tmp .. "/extra.txt"))
    panel.close(tree)
    if tree.winid and vim.api.nvim_win_is_valid(tree.winid) then
      pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = tree.winid })
      pcall(vim.api.nvim_win_close, tree.winid, true)
    end
  end)
end)
