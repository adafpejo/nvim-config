local repos = require("bsi.git.repos")
local branch = require("bsi.git.branch")
local git_tree = require("bsi.ui.git_tree")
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
end

local function write_file(path, text)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local fd = assert(vim.uv.fs_open(path, "w", 420))
  assert(vim.uv.fs_write(fd, text, 0))
  vim.uv.fs_close(fd)
end

local function init_repo(dir, branch_name, file, text)
  vim.fn.mkdir(dir, "p")
  git(dir, { "init" })
  git(dir, { "config", "user.email", "t@example.com" })
  git(dir, { "config", "user.name", "t" })
  write_file(dir .. "/" .. file, text)
  git(dir, { "add", file })
  git(dir, { "-c", "commit.gpgsign=false", "commit", "-m", "base" })
  git(dir, { "branch", "-M", branch_name })
end

local function node_named(tree, name)
  for _, node in ipairs(tree.visible_nodes or {}) do
    if node.name == name then
      return node
    end
  end
end

local function close_tree(tree)
  panel.close(tree)
  if tree.winid and vim.api.nvim_win_is_valid(tree.winid) then
    pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = tree.winid })
    pcall(vim.api.nvim_win_close, tree.winid, true)
  end
end

describe("bsi.git.repos", function()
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

  it("finds nested repositories and skips heavy and dot directories", function()
    init_repo(tmp .. "/one", "main", "a.txt", "alpha\n")
    init_repo(tmp .. "/group/two", "master", "b.txt", "delta\n")
    init_repo(tmp .. "/node_modules/hid", "main", "secret.txt", "nope\n")
    init_repo(tmp .. "/.skip/inner", "main", "dot.txt", "nope\n")
    local found = repos.discover(tmp)
    assert.equals(norm(tmp .. "/group/two"), found[1])
    assert.equals(norm(tmp .. "/one"), found[2])
    assert.equals(2, #found)
  end)

  it("keeps an outer repository as one comparison", function()
    init_repo(tmp, "main", "outer.txt", "outer\n")
    init_repo(tmp .. "/inner", "main", "inner.txt", "inner-base\n")
    write_file(tmp .. "/inner/inner.txt", "inner-new\n")
    git(tmp .. "/inner", { "add", "inner.txt" })
    git(tmp .. "/inner", { "-c", "commit.gpgsign=false", "commit", "-m", "inner" })
    write_file(tmp .. "/outer.txt", "outer-dirty\n")
    local info
    branch.fetch(tmp, function(got, reason)
      info = { got = got, reason = reason }
    end)
    assert.is_true(vim.wait(8000, function()
      return info ~= nil
    end))
    assert.is_not_nil(info.got, info.reason)
    assert.is_nil(info.got.repos)
    assert.equals(" M", info.got.map[norm(tmp .. "/outer.txt")])
    assert.is_nil(info.got.map[norm(tmp .. "/inner/inner.txt")])
  end)

  it("shows each nested repository against its own base and lists uncommitted files", function()
    init_repo(tmp .. "/one", "main", "a.txt", "alpha\n")
    git(tmp .. "/one", { "checkout", "-q", "-b", "feature" })
    write_file(tmp .. "/one/a.txt", "beta\n")
    git(tmp .. "/one", { "add", "a.txt" })
    git(tmp .. "/one", { "-c", "commit.gpgsign=false", "commit", "-m", "feature" })
    write_file(tmp .. "/one/a.txt", "gamma\n")
    write_file(tmp .. "/one/extra.txt", "zeta\n")

    init_repo(tmp .. "/group/two", "master", "b.txt", "delta\n")
    git(tmp .. "/group/two", { "checkout", "-q", "-b", "feature" })
    write_file(tmp .. "/group/two/b.txt", "epsilon\n")
    git(tmp .. "/group/two", { "add", "b.txt" })
    git(tmp .. "/group/two", { "-c", "commit.gpgsign=false", "commit", "-m", "feature" })
    write_file(tmp .. "/group/two/loose.txt", "eta\n")

    init_repo(tmp .. "/node_modules/hid", "main", "secret.txt", "hidden\n")
    write_file(tmp .. "/node_modules/hid/secret.txt", "hidden-dirty\n")

    local info
    branch.fetch(tmp, function(got, reason)
      info = { got = got, reason = reason }
    end)
    assert.is_true(vim.wait(8000, function()
      return info ~= nil
    end))
    assert.is_not_nil(info.got, info.reason)
    assert.equals(norm(tmp), info.got.root)
    assert.equals("repos", info.got.label)
    assert.equals(" M", info.got.map[norm(tmp .. "/one/a.txt")])
    assert.equals("A ", info.got.map[norm(tmp .. "/one/extra.txt")])
    assert.equals(" M", info.got.map[norm(tmp .. "/group/two/b.txt")])
    assert.equals("A ", info.got.map[norm(tmp .. "/group/two/loose.txt")])
    assert.is_nil(info.got.map[norm(tmp .. "/node_modules/hid/secret.txt")])
    assert.equals("main", info.got.repos[norm(tmp .. "/one")].label)
    assert.equals("master", info.got.repos[norm(tmp .. "/group/two")].label)

    local listed
    git_tree.fetch(tmp, function(root, map)
      listed = { root = root, map = map }
    end)
    assert.is_true(vim.wait(8000, function()
      return listed ~= nil
    end))
    assert.equals(norm(tmp), listed.root)
    assert.equals(" M", listed.map[norm(tmp .. "/one/a.txt")])
    assert.equals("??", listed.map[norm(tmp .. "/one/extra.txt")])
    assert.equals("??", listed.map[norm(tmp .. "/group/two/loose.txt")])
    assert.is_nil(listed.map[norm(tmp .. "/group/two/b.txt")])
    assert.is_nil(listed.map[norm(tmp .. "/node_modules/hid/secret.txt")])

    local tree = tree_mod.new({ git_view = true, root = tmp })
    tree:open()
    tree._branch_view = true
    tree:_load_git_view()
    assert.is_true(vim.wait(8000, function()
      return tree._branch_repos ~= nil and not tree._refreshing
    end))
    local a_node = node_named(tree, "a.txt")
    local b_node = node_named(tree, "b.txt")
    assert.equals("M", a_node.git_letter)
    assert.equals("M", b_node.git_letter)
    assert.is_nil(node_named(tree, "secret.txt"))

    panel.show(tree, a_node.path)
    assert.is_true(vim.wait(8000, function()
      if not tree._bsi_a_buf or not tree._bsi_b_buf then
        return false
      end
      local left = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, -1, false), "\n")
      local right = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_b_buf, 0, -1, false), "\n")
      return left:find("gamma", 1, true) and right:find("alpha", 1, true) and not right:find("beta", 1, true)
    end))
    assert.is_not_nil((vim.wo[tree._bsi_b].winbar or ""):find("main", 1, true))

    panel.show(tree, b_node.path)
    assert.is_true(vim.wait(8000, function()
      if not tree._bsi_a_buf or not tree._bsi_b_buf then
        return false
      end
      local left = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, -1, false), "\n")
      local right = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_b_buf, 0, -1, false), "\n")
      return left:find("epsilon", 1, true) and right:find("delta", 1, true)
    end))
    assert.is_not_nil((vim.wo[tree._bsi_b].winbar or ""):find("master", 1, true))
    assert.is_not_nil((vim.wo[tree.winid].winbar or ""):find("repos...WORK", 1, true))

    local before = vim.fn.readfile(tmp .. "/one/a.txt")[1]
    panel.discard(tree)
    assert.equals(before, vim.fn.readfile(tmp .. "/one/a.txt")[1])
    assert.equals(1, vim.fn.filereadable(tmp .. "/one/extra.txt"))

    tree._branch_view = false
    tree:_load_git_view()
    assert.is_true(vim.wait(8000, function()
      if tree._refreshing or tree._branch_view then
        return false
      end
      return node_named(tree, "extra.txt") ~= nil and node_named(tree, "b.txt") == nil
    end))
    local dirty = node_named(tree, "a.txt")
    panel.show(tree, dirty.path)
    assert.is_true(vim.wait(8000, function()
      if not tree._bsi_a_buf or not tree._bsi_b_buf then
        return false
      end
      local left = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, -1, false), "\n")
      local right = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_b_buf, 0, -1, false), "\n")
      return left:find("gamma", 1, true) and right:find("beta", 1, true) and not right:find("alpha", 1, true)
    end))
    vim.api.nvim_set_current_win(tree._bsi_a)
    local orig_confirm = vim.fn.confirm
    vim.fn.confirm = function()
      return 1
    end
    panel.discard(tree)
    vim.fn.confirm = orig_confirm
    assert.is_true(vim.wait(8000, function()
      local lines = vim.fn.readfile(tmp .. "/one/a.txt")
      return lines[1] == "beta"
    end))
    close_tree(tree)
  end)
end)
