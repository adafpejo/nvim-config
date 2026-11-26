local tree_mod = require("bsi.ui.tree")
local amd = require("bsi.git.amd")
local numstat = require("bsi.git.numstat")

local function mkdir(path)
  vim.fn.mkdir(path, "p")
end

local function touch(path)
  mkdir(vim.fn.fnamemodify(path, ":h"))
  local fd = assert(vim.uv.fs_open(path, "w", 420))
  vim.uv.fs_close(fd)
end

local function child_by_name(node, name)
  for _, c in ipairs(node.children or {}) do
    if c.name == name or c.name:match("^" .. name .. "/") then
      return c
    end
  end
end

local function expand(tree, node)
  local scanned = tree.provider:scan(node.path, node.depth, {
    show_ignored = tree.show_ignored,
  })
  if scanned and scanned.children then
    node.children = scanned.children
    node._unpopulated = false
  end
  node.expanded = true
end

describe("bsi.ui.tree refresh (R)", function()
  local tmp

  after_each(function()
    if tmp then
      vim.fn.delete(tmp, "rf")
      tmp = nil
    end
  end)

  it("keeps expanded subdirectory files after refresh", function()
    tmp = vim.fn.tempname()
    touch(tmp .. "/keep.txt")
    touch(tmp .. "/src/a.ts")
    touch(tmp .. "/src/lib/util.ts")

    local t = tree_mod.new({ root = tmp })
    local src = child_by_name(t.state.root, "src")
    assert.is_not_nil(src)
    expand(t, src)
    local lib = child_by_name(src, "lib")
    assert.is_not_nil(lib)
    expand(t, lib)
    assert.is_not_nil(child_by_name(lib, "util.ts"))

    t:refresh()

    src = child_by_name(t.state.root, "src")
    assert.is_not_nil(src)
    assert.is_true(src.expanded)
    assert.is_not_nil(child_by_name(src, "a.ts"))
    lib = child_by_name(src, "lib")
    assert.is_not_nil(lib)
    assert.is_true(lib.expanded)
    assert.is_not_nil(child_by_name(lib, "util.ts"))
  end)

  it("keeps files under a collapsed single-child chain after refresh", function()
    tmp = vim.fn.tempname()
    touch(tmp .. "/keep.txt")
    touch(tmp .. "/foo/bar/x.ts")

    local t = tree_mod.new({ root = tmp })
    local foo = child_by_name(t.state.root, "foo")
    assert.is_not_nil(foo)
    expand(t, foo)
    if not child_by_name(foo, "x.ts") then
      local bar = child_by_name(foo, "bar")
      assert.is_not_nil(bar)
      expand(t, bar)
    end
    assert.is_not_nil(child_by_name(foo, "x.ts") or (child_by_name(foo, "bar") and child_by_name(child_by_name(foo, "bar"), "x.ts")))

    t:refresh()

    foo = child_by_name(t.state.root, "foo")
    assert.is_not_nil(foo)
    local x = child_by_name(foo, "x.ts")
    if not x then
      local bar = child_by_name(foo, "bar")
      x = bar and child_by_name(bar, "x.ts")
    end
    assert.is_not_nil(x)
  end)

  it("auto refresh picks up a new file and keeps the cursor path and manual width", function()
    tmp = vim.fn.tempname()
    touch(tmp .. "/keep.txt")
    touch(tmp .. "/src/a.ts")
    local t = tree_mod.new({ root = tmp })
    t:open()
    local keep
    for i, node in ipairs(t.visible_nodes or {}) do
      if node.name == "keep.txt" then
        keep = i
        break
      end
    end
    assert.is_not_nil(keep)
    vim.api.nvim_win_set_cursor(t.winid, { keep, 0 })
    t._width_manual = true
    local focused = vim.api.nvim_get_current_win()
    touch(tmp .. "/fresh.txt")
    t:refresh({ auto = true })
    assert.is_not_nil(child_by_name(t.state.root, "fresh.txt"))
    assert.is_true(t._width_manual)
    local cursor = vim.api.nvim_win_get_cursor(t.winid)
    assert.equals(t:_cursor_path(), (t.visible_nodes[cursor[1]] or {}).path)
    assert.is_true((t.visible_nodes[cursor[1]].path or ""):find("keep.txt", 1, true) ~= nil)
    assert.equals(focused, vim.api.nvim_get_current_win())
    t:_stop_autorefresh()
    pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = t.winid })
    pcall(vim.api.nvim_win_close, t.winid, true)
  end)

  it("auto refresh does not change width and manual refresh does", function()
    tmp = vim.fn.tempname()
    touch(tmp .. "/a.txt")
    local t = tree_mod.new({ root = tmp })
    t:open()
    t._width_manual = false
    vim.api.nvim_win_set_width(t.winid, 40)
    touch(tmp .. "/this-name-is-long-enough-to-grow-the-tree.txt")
    t:refresh({ auto = true })
    vim.wait(200)
    assert.equals(40, vim.api.nvim_win_get_width(t.winid))
    t:refresh()
    assert.is_true(vim.wait(2000, function()
      return vim.api.nvim_win_get_width(t.winid) > 40
    end))
    t:_stop_autorefresh()
    pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = t.winid })
    pcall(vim.api.nvim_win_close, t.winid, true)
  end)

  it("refresh paints once after both git results", function()
    tmp = vim.fn.tempname()
    touch(tmp .. "/keep.txt")
    local num_cbs = {}
    local amd_cbs = {}
    local t = tree_mod.new({
      root = tmp,
      numstat = {
        fetch_async = function(_, cb)
          num_cbs[#num_cbs + 1] = cb
        end,
        format = numstat.format,
      },
      amd = {
        fetch_async = function(_, cb)
          amd_cbs[#amd_cbs + 1] = cb
        end,
        stamp = amd.stamp,
      },
    })
    t:open()
    local paints = 0
    local orig = t.renderer.render
    t.renderer.render = function(renderer, bufnr, nodes, winid)
      paints = paints + 1
      return orig(renderer, bufnr, nodes, winid)
    end
    t:refresh()
    assert.equals(0, paints)
    num_cbs[#num_cbs]({})
    assert.equals(0, paints)
    amd_cbs[#amd_cbs]({})
    assert.equals(1, paints)
    local text = table.concat(vim.api.nvim_buf_get_lines(t.bufnr, 0, -1, false), "\n")
    assert.is_true(text:find("keep.txt", 1, true) ~= nil)
    t:_stop_autorefresh()
    pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = t.winid })
    pcall(vim.api.nvim_win_close, t.winid, true)
  end)

  it("auto refresh runs at most once per refresh_ms", function()
    tmp = vim.fn.tempname()
    touch(tmp .. "/keep.txt")
    local t = tree_mod.new({ root = tmp })
    t:open()
    t._refresh_at = vim.uv.now()
    touch(tmp .. "/early.txt")
    t:_autorefresh_tick()
    assert.is_nil(child_by_name(t.state.root, "early.txt"))
    t._refresh_at = vim.uv.now() - (tree_mod.config.refresh_ms or 5000)
    t:_autorefresh_tick()
    assert.is_not_nil(child_by_name(t.state.root, "early.txt"))
    assert.equals(5000, t._refresh_timer:get_repeat())
    t:_stop_autorefresh()
    assert.is_nil(t._refresh_timer)
    pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = t.winid })
    pcall(vim.api.nvim_win_close, t.winid, true)
  end)

  it("renders empty nested dirs as one row and Enter opens the last dir with files", function()
    tmp = vim.fn.tempname()
    mkdir(tmp .. "/empty/nested")
    touch(tmp .. "/src/deep/a.ts")

    local t = tree_mod.new({ root = tmp })
    local empty = child_by_name(t.state.root, "empty")
    assert.is_not_nil(empty)
    assert.equals("empty/nested", empty.name)

    local src = child_by_name(t.state.root, "src")
    assert.is_not_nil(src)
    assert.equals("src/deep", src.name)

    t:_load_directory(src)
    src.expanded = true
    assert.is_not_nil(child_by_name(src, "a.ts"))
    src.expanded = false
    assert.is_false(src.expanded)
    src.expanded = true
    assert.is_not_nil(child_by_name(src, "a.ts"))
  end)
end)
