local panel = require("bsi.ui.bsi_diff_view_panel")
local tree_mod = require("bsi.ui.tree")

local MARK = "bsi_diff_view_panel"

local function git(cwd, args)
  local cmd = { "git", "-C", cwd }
  for _, arg in ipairs(args) do
    cmd[#cmd + 1] = arg
  end
  local out = vim.system(cmd, { text = true }):wait()
  assert.equals(0, out.code, out.stderr or out.stdout)
end

local function write_file(path, text)
  local fd = assert(vim.uv.fs_open(path, "w", 420))
  assert(vim.uv.fs_write(fd, text, 0))
  vim.uv.fs_close(fd)
end

describe("bsi.ui.bsi_diff_view_panel", function()
  it("pairs diff lines instead of the same row number", function()
    local insert = { { 1, 0, 2, 1 } }
    assert.equals(1, panel.pair_line(insert, 1, true))
    assert.equals(3, panel.pair_line(insert, 2, true))
    assert.equals(1, panel.pair_line(insert, 1, false))
    assert.equals(1, panel.pair_line(insert, 2, false))
    assert.equals(2, panel.pair_line(insert, 3, false))
    local shift = { { 0, 0, 1, 1 } }
    assert.equals(2, panel.pair_line(shift, 1, true))
    assert.equals(1, panel.pair_line(shift, 2, false))
  end)

  it("steps between files and wraps", function()
    local nodes = {
      { type = "directory", name = "src" },
      { type = "file", name = "a" },
      { type = "directory", name = "pkg" },
      { type = "file", name = "b" },
    }
    assert.equals(2, panel.step(nodes, 1, "next", 1))
    assert.equals(4, panel.step(nodes, 2, "next", 1))
    assert.equals(2, panel.step(nodes, 4, "next", 1))
    assert.equals(4, panel.step(nodes, 2, "prev", 1))
    assert.equals(2, panel.step(nodes, 3, "prev", 1))
    assert.is_nil(panel.step({ { type = "directory" } }, 1, "next", 1))
  end)

  it("prefers a horizontal split for a few long lines", function()
    local long = string.rep("x", 180)
    local short = "short"
    local opts = { pane_cols = 40, few_limit = 12 }
    assert.is_true(panel.prefer_horizontal({ long, long }, { long, "y" .. long }, { { 2, 1, 2, 1 } }, opts))
    assert.is_true(panel.prefer_horizontal({ long }, { "" }, { { 0, 0, 1, 1 } }, opts))
    local many = {}
    local hunks = {}
    for i = 1, 30 do
      many[i] = long
      hunks[i] = { i, 1, i, 1 }
    end
    assert.is_false(panel.prefer_horizontal(many, many, hunks, opts))
    assert.is_false(panel.prefer_horizontal({ short, short }, { short, "edit" }, { { 2, 1, 2, 1 } }, opts))
  end)

  describe("panel windows", function()
    local tmp
    local tree
    local orig_confirm
    local confirm_msg

    before_each(function()
      confirm_msg = nil
      orig_confirm = vim.fn.confirm
      vim.fn.confirm = function(msg)
        confirm_msg = msg
        return 1
      end
      tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p")
      git(tmp, { "init" })
      git(tmp, { "config", "user.email", "t@example.com" })
      git(tmp, { "config", "user.name", "t" })
      write_file(tmp .. "/note.txt", "old\n")
      git(tmp, { "add", "note.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "init" })
      write_file(tmp .. "/note.txt", "new\n")
    end)

    after_each(function()
      if orig_confirm then
        vim.fn.confirm = orig_confirm
      end
      if tree then
        panel.close(tree)
        if tree.winid and vim.api.nvim_win_is_valid(tree.winid) then
          pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { win = tree.winid })
          pcall(vim.api.nvim_win_close, tree.winid, true)
        end
        if tree.bufnr and vim.api.nvim_buf_is_valid(tree.bufnr) then
          pcall(vim.api.nvim_buf_delete, tree.bufnr, { force = true })
        end
        tree = nil
      end
      if tmp then
        vim.fn.delete(tmp, "rf")
        tmp = nil
      end
      local ok_image, image_mod = pcall(require, "bsi.ui.image")
      if ok_image then
        image_mod._api = nil
      end
      local wins = vim.api.nvim_tabpage_list_wins(0)
      for i, win in ipairs(wins) do
        if i < #wins and vim.api.nvim_win_is_valid(win) then
          pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { win = win })
          pcall(vim.api.nvim_win_close, win, true)
        end
      end
    end)

    local function sides()
      local head, work
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) and win ~= tree.winid then
          local buf = vim.api.nvim_win_get_buf(win)
          local name = vim.api.nvim_buf_get_name(buf)
          if name:find(MARK, 1, true) and vim.wo[win].diff then
            local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
            local bar = vim.wo[win].winbar or ""
            if bar:find("HEAD", 1, true) then
              head = line
            elseif bar:find("WORK", 1, true) then
              work = line
            end
          end
        end
      end
      return head, work
    end

    it("shows HEAD and worktree in the same tab and keeps the tree focused", function()
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      local ok = vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new" and vim.api.nvim_get_current_win() == tree.winid
      end)
      local head, work = sides()
      assert.is_true(ok)
      assert.equals("old", head)
      assert.equals("new", work)
      assert.equals(tree.winid, vim.api.nvim_get_current_win())
      assert.equals(tree.bufnr, vim.api.nvim_win_get_buf(tree.winid))
      assert.equals(1, #vim.api.nvim_list_tabpages())
      assert.equals(3, #vim.api.nvim_tabpage_list_wins(0))
      local borrowed = false
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(buf) then
          local name = vim.api.nvim_buf_get_name(buf)
          if name:find("diffview://", 1, true) then
            borrowed = true
          end
        end
      end
      assert.is_false(borrowed)
    end)

    it("l focuses the worktree diff and h returns to the tree", function()
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new" and vim.api.nvim_get_current_win() == tree.winid
      end))
      vim.api.nvim_set_current_win(tree.winid)
      vim.cmd("normal l")
      assert.equals(tree._bsi_a, vim.api.nvim_get_current_win())
      vim.cmd("normal h")
      assert.equals(tree.winid, vim.api.nvim_get_current_win())
    end)

    it("switches files in the same windows and close leaves the tab and the tree", function()
      write_file(tmp .. "/other.txt", "aaa\n")
      git(tmp, { "add", "other.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "other" })
      write_file(tmp .. "/other.txt", "bbb\n")
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new" and vim.api.nvim_get_current_win() == tree.winid
      end))
      local left = tree._bsi_a
      local right = tree._bsi_b
      panel.show(tree, tree.root_path .. "/other.txt")
      local switched = vim.wait(4000, function()
        local head, work = sides()
        return head == "aaa" and work == "bbb" and vim.api.nvim_get_current_win() == tree.winid
      end)
      assert.is_true(switched)
      assert.equals(left, tree._bsi_a)
      assert.equals(right, tree._bsi_b)
      assert.equals(3, #vim.api.nvim_tabpage_list_wins(0))
      local tab = vim.api.nvim_get_current_tabpage()
      panel.close(tree)
      assert.equals(tab, vim.api.nvim_get_current_tabpage())
      assert.equals(1, #vim.api.nvim_list_tabpages())
      assert.is_true(vim.api.nvim_win_is_valid(tree.winid))
      local extra = 0
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if win ~= tree.winid and vim.api.nvim_win_is_valid(win) then
          extra = extra + 1
        end
      end
      assert.equals(0, extra)
    end)

    it("q closes the panel and opens the filesystem tree and the previous buffer", function()
      write_file(tmp .. "/keep.txt", "keep\n")
      git(tmp, { "add", "keep.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "keep" })
      vim.cmd("edit " .. vim.fn.fnameescape(tmp .. "/keep.txt"))
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new" and vim.api.nvim_get_current_win() == tree.winid
      end))
      assert.is_not_nil(tree._bsi_b)
      vim.api.nvim_set_current_win(tree._bsi_b)
      vim.cmd("normal q")
      assert.is_false(tree.git_view)
      assert.is_true(vim.api.nvim_win_is_valid(tree.winid))
      assert.equals(1, #vim.api.nvim_list_tabpages())
      local saw_keep = false
      local saw_panel = false
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) then
          local buf = vim.api.nvim_win_get_buf(win)
          local name = vim.api.nvim_buf_get_name(buf)
          if name:find(MARK, 1, true) then
            saw_panel = true
          end
          if win ~= tree.winid and name:find("keep.txt", 1, true) then
            local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
            if line == "keep" then
              saw_keep = true
            end
          end
        end
      end
      assert.is_false(saw_panel)
      assert.is_true(saw_keep)
      local delete_desc
      for _, map in ipairs(vim.api.nvim_buf_get_keymap(tree.bufnr, "n")) do
        if map.lhs == "d" then
          delete_desc = map.desc
        end
      end
      assert.equals("Tree: Delete file or directory", delete_desc)
      local names = {}
      for _, child in ipairs(tree.state.root.children or {}) do
        names[child.name] = true
      end
      assert.is_true(names["keep.txt"])
      assert.is_true(names["note.txt"])
      assert.equals(tree.bufnr, vim.api.nvim_win_get_buf(tree.winid))
    end)

    local function cursor_text(role)
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) and win ~= tree.winid then
          local bar = vim.wo[win].winbar or ""
          if bar:find(role, 1, true) then
            local buf = vim.api.nvim_win_get_buf(win)
            local lnum = vim.api.nvim_win_get_cursor(win)[1]
            return vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1], win
          end
        end
      end
    end

    it("opens the worktree change on the left and aligns head to that change", function()
      local head_rows = {}
      local work_rows = {}
      for i = 1, 12 do
        head_rows[i] = "row " .. i
        work_rows[i] = "row " .. i
      end
      table.insert(work_rows, 2, "INSERTED")
      work_rows[9] = "row 8 edited"
      write_file(tmp .. "/long.txt", table.concat(head_rows, "\n") .. "\n")
      git(tmp, { "add", "long.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "long" })
      write_file(tmp .. "/long.txt", table.concat(work_rows, "\n") .. "\n")
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/long.txt")
      assert.is_true(vim.wait(4000, function()
        local work, head = cursor_text("WORK"), cursor_text("HEAD")
        return work == "INSERTED" and head == "row 1" and vim.api.nvim_get_current_win() == tree.winid
      end))
      panel.jump(tree, 1)
      local work, head = cursor_text("WORK"), cursor_text("HEAD")
      assert.equals("row 8 edited", work)
      assert.equals("row 8", head)
    end)

    it("keeps a nudged diff width across a file switch", function()
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new"
      end))
      panel.nudge(tree, -200)
      local narrow = vim.api.nvim_win_get_width(tree._bsi_a)
      panel.nudge(tree, 12)
      local wider = vim.api.nvim_win_get_width(tree._bsi_a)
      assert.is_true(wider > narrow)
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        return vim.api.nvim_win_is_valid(tree._bsi_a) and vim.api.nvim_win_get_width(tree._bsi_a) == wider
      end))
    end)

    it("stacks a few long lines and returns to a side-by-side diff", function()
      vim.o.columns = 160
      vim.o.lines = 40
      local long = string.rep("x", 180)
      write_file(tmp .. "/wide.txt", long .. "\n" .. long .. "\n")
      git(tmp, { "add", "wide.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "wide" })
      write_file(tmp .. "/wide.txt", long .. "\ny" .. long .. "\n")
      local many = {}
      for i = 1, 100 do
        many[i] = long .. i
      end
      write_file(tmp .. "/tall.txt", table.concat(many, "\n") .. "\n")

      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/wide.txt")
      assert.is_true(vim.wait(4000, function()
        if not tree._bsi_a or not vim.api.nvim_win_is_valid(tree._bsi_a) then
          return false
        end
        local work = vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 1, 2, false)[1]
        return work == "y" .. long and tree._bsi_horizontal
      end))
      local work_pos = vim.api.nvim_win_get_position(tree._bsi_a)
      local head_pos = vim.api.nvim_win_get_position(tree._bsi_b)
      local tree_pos = vim.api.nvim_win_get_position(tree.winid)
      assert.is_true(head_pos[1] > work_pos[1])
      assert.is_true(work_pos[2] > tree_pos[2])
      local beside = vim.o.columns - vim.api.nvim_win_get_width(tree.winid)
      assert.is_true(vim.api.nvim_win_get_width(tree._bsi_a) > beside / 2)
      assert.is_true(vim.api.nvim_win_get_width(tree._bsi_b) > beside / 2)
      local before = vim.api.nvim_win_get_height(tree._bsi_a)
      vim.api.nvim_set_current_win(tree._bsi_a)
      vim.cmd("normal >")
      assert.is_true(vim.api.nvim_win_get_height(tree._bsi_a) > before)

      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        if not tree._bsi_a or not vim.api.nvim_win_is_valid(tree._bsi_a) then
          return false
        end
        local line = vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, 1, false)[1]
        return line == "new" and not tree._bsi_horizontal
      end))
      work_pos = vim.api.nvim_win_get_position(tree._bsi_a)
      head_pos = vim.api.nvim_win_get_position(tree._bsi_b)
      assert.equals(work_pos[1], head_pos[1])
      assert.is_true(head_pos[2] > work_pos[2])

      panel.show(tree, tree.root_path .. "/tall.txt")
      assert.is_true(vim.wait(4000, function()
        if not tree._bsi_a_buf or not vim.api.nvim_buf_is_valid(tree._bsi_a_buf) then
          return false
        end
        local line = vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 7, 8, false)[1]
        return line == long .. "8" and not tree._bsi_horizontal
      end))
      work_pos = vim.api.nvim_win_get_position(tree._bsi_a)
      head_pos = vim.api.nvim_win_get_position(tree._bsi_b)
      assert.equals(work_pos[1], head_pos[1])
    end)

    it("H stacks the panes and V returns them side by side", function()
      vim.o.columns = 160
      vim.o.lines = 40
      local long = string.rep("x", 180)
      write_file(tmp .. "/wide.txt", long .. "\n" .. long .. "\n")
      git(tmp, { "add", "wide.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "wide" })
      write_file(tmp .. "/wide.txt", long .. "\ny" .. long .. "\n")
      local many = {}
      for i = 1, 100 do
        many[i] = long .. i
      end
      write_file(tmp .. "/tall.txt", table.concat(many, "\n") .. "\n")

      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      tree:_bind_git_keys()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        if not tree._bsi_a_buf or not vim.api.nvim_buf_is_valid(tree._bsi_a_buf) then
          return false
        end
        local line = vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, 1, false)[1]
        return line == "new" and not tree._bsi_horizontal
      end))
      vim.api.nvim_set_current_win(tree.winid)
      vim.cmd("normal H")
      local work_pos = vim.api.nvim_win_get_position(tree._bsi_a)
      local head_pos = vim.api.nvim_win_get_position(tree._bsi_b)
      assert.is_true(head_pos[1] > work_pos[1])
      assert.equals("h", tree._bsi_layout)

      panel.show(tree, tree.root_path .. "/tall.txt")
      assert.is_true(vim.wait(4000, function()
        if not tree._bsi_a_buf or not vim.api.nvim_buf_is_valid(tree._bsi_a_buf) then
          return false
        end
        local line = vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 7, 8, false)[1]
        return line == long .. "8" and tree._bsi_horizontal
      end))
      work_pos = vim.api.nvim_win_get_position(tree._bsi_a)
      head_pos = vim.api.nvim_win_get_position(tree._bsi_b)
      assert.is_true(head_pos[1] > work_pos[1])

      vim.api.nvim_set_current_win(tree._bsi_a)
      vim.cmd("normal V")
      work_pos = vim.api.nvim_win_get_position(tree._bsi_a)
      head_pos = vim.api.nvim_win_get_position(tree._bsi_b)
      assert.equals(work_pos[1], head_pos[1])
      assert.is_true(head_pos[2] > work_pos[2])
      assert.equals("v", tree._bsi_layout)

      panel.show(tree, tree.root_path .. "/wide.txt")
      assert.is_true(vim.wait(4000, function()
        if not tree._bsi_a_buf or not vim.api.nvim_buf_is_valid(tree._bsi_a_buf) then
          return false
        end
        local line = vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 1, 2, false)[1]
        return line == "y" .. long and not tree._bsi_horizontal
      end))
      work_pos = vim.api.nvim_win_get_position(tree._bsi_a)
      head_pos = vim.api.nvim_win_get_position(tree._bsi_b)
      assert.equals(work_pos[1], head_pos[1])

      panel.close(tree)
      panel.show(tree, tree.root_path .. "/wide.txt")
      assert.is_true(vim.wait(4000, function()
        if not tree._bsi_a_buf or not vim.api.nvim_buf_is_valid(tree._bsi_a_buf) then
          return false
        end
        local line = vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 1, 2, false)[1]
        return line == "y" .. long and tree._bsi_horizontal and tree._bsi_layout == nil
      end))
    end)

    it("keeps a stacked tree at most 120 columns wide", function()
      vim.o.columns = 320
      vim.o.lines = 40
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      tree:_bind_git_keys()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        if not tree._bsi_a_buf or not vim.api.nvim_buf_is_valid(tree._bsi_a_buf) then
          return false
        end
        local line = vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, 1, false)[1]
        return line == "new" and not tree._bsi_horizontal
      end))
      vim.api.nvim_set_current_win(tree.winid)
      vim.cmd("normal H")
      assert.equals(30, vim.api.nvim_win_get_width(tree.winid))

      local long_name = string.rep("n", 150) .. ".txt"
      write_file(tmp .. "/" .. long_name, "x\n")
      tree:refresh()
      assert.is_true(vim.wait(4000, function()
        local saw = false
        for _, line in ipairs(tree._last_lines or {}) do
          if line:find(long_name, 1, true) then
            saw = true
            break
          end
        end
        return saw and tree._bsi_horizontal and vim.api.nvim_win_get_width(tree.winid) == 30
      end))
      assert.is_true(30 < math.floor(vim.o.columns / 2))
    end)

    it("leader ee closes the diff and returns the previous buffer", function()
      write_file(tmp .. "/keep.txt", "keep\n")
      git(tmp, { "add", "keep.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "keep" })
      vim.cmd("edit " .. vim.fn.fnameescape(tmp .. "/keep.txt"))
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new"
      end))
      local tree_win = tree.winid
      tree_mod.toggle_tree()
      assert.is_false(vim.api.nvim_win_is_valid(tree_win))
      assert.equals(1, #vim.api.nvim_list_tabpages())
      local saw_keep = false
      local saw_panel = false
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) then
          local buf = vim.api.nvim_win_get_buf(win)
          local name = vim.api.nvim_buf_get_name(buf)
          if name:find(MARK, 1, true) then
            saw_panel = true
          end
          if name:find("keep.txt", 1, true) then
            local line = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
            if line == "keep" then
              saw_keep = true
            end
          end
        end
      end
      assert.is_false(saw_panel)
      assert.is_true(saw_keep)
      tree = nil
    end)

    local function file_open(name, line)
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) and win ~= tree.winid then
          local buf = vim.api.nvim_win_get_buf(win)
          local bufname = vim.api.nvim_buf_get_name(buf)
          if vim.bo[buf].buftype == "" and bufname:find(name, 1, true) then
            if vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == line then
              return true
            end
          end
        end
      end
      return false
    end

    local function tree_on(name)
      if not tree.winid or not vim.api.nvim_win_is_valid(tree.winid) then
        return false
      end
      local row = vim.api.nvim_win_get_cursor(tree.winid)[1]
      local node = (tree.visible_nodes or {})[row]
      return node and node.name == name
    end

    it("i in the diff opens that file in the filesystem tree", function()
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new"
      end))
      vim.api.nvim_set_current_win(tree._bsi_a)
      vim.cmd("normal i")
      assert.is_false(tree.git_view)
      assert.is_true(file_open("note.txt", "new"))
      assert.is_true(tree_on("note.txt"))
      assert.is_true(tree_mod.get_opened_file():find("note.txt", 1, true) ~= nil)
      local saw_panel = false
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) then
          local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win))
          if name:find(MARK, 1, true) then
            saw_panel = true
          end
        end
      end
      assert.is_false(saw_panel)
    end)

    it("i in the tree opens the file under the cursor", function()
      write_file(tmp .. "/keep.txt", "keep\n")
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new"
      end))
      local keep = tree.root_path .. "/keep.txt"
      tree.visible_nodes = { { type = "file", name = "keep.txt", path = keep } }
      vim.api.nvim_set_current_win(tree.winid)
      vim.api.nvim_win_set_cursor(tree.winid, { 1, 0 })
      vim.cmd("normal i")
      assert.is_false(tree.git_view)
      assert.is_true(file_open("keep.txt", "keep"))
      assert.is_true(tree_on("keep.txt"))
      assert.is_true(tree_mod.get_opened_file():find("keep.txt", 1, true) ~= nil)
    end)

    local function editor_for(name)
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) and win ~= tree.winid then
          local buf = vim.api.nvim_win_get_buf(win)
          local bufname = vim.api.nvim_buf_get_name(buf)
          if vim.bo[buf].buftype == "" and bufname:find(name, 1, true) then
            return win, buf
          end
        end
      end
    end

    it("i in the work pane opens the buffer at the same position", function()
      vim.o.number = true
      vim.o.relativenumber = true
      vim.o.wrap = true
      local rows = {}
      for i = 1, 20 do
        rows[i] = "row " .. i .. " xxxx"
      end
      write_file(tmp .. "/long.txt", table.concat(rows, "\n") .. "\n")
      git(tmp, { "add", "long.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "long" })
      rows[15] = "row 15 edited"
      write_file(tmp .. "/long.txt", table.concat(rows, "\n") .. "\n")
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/long.txt")
      assert.is_true(vim.wait(4000, function()
        return tree._bsi_a and vim.api.nvim_win_is_valid(tree._bsi_a) and vim.wo[tree._bsi_a].diff
      end))
      vim.api.nvim_set_current_win(tree._bsi_a)
      vim.wo[tree._bsi_a].foldenable = false
      vim.api.nvim_win_set_cursor(tree._bsi_a, { 8, 2 })
      vim.cmd("normal! zt")
      vim.cmd("normal! 2\x19")
      local want_line = vim.api.nvim_win_get_cursor(0)[1]
      local want_col = vim.api.nvim_win_get_cursor(0)[2]
      local want_row = vim.fn.winline()
      vim.cmd("normal i")
      local win = editor_for("long.txt")
      assert.is_not_nil(win)
      local cursor = vim.api.nvim_win_get_cursor(win)
      local row = vim.api.nvim_win_call(win, function()
        return vim.fn.winline()
      end)
      assert.equals(want_line, cursor[1])
      assert.equals(want_col, cursor[2])
      assert.equals(want_row, row)
      assert.equals(8, cursor[1])
      assert.equals(2, cursor[2])
      local editor_col = vim.api.nvim_win_get_position(win)[2]
      local tree_col = vim.api.nvim_win_get_position(tree.winid)[2]
      assert.is_true(editor_col > tree_col)
      assert.not_equals(tree.bufnr, vim.api.nvim_win_get_buf(win))
      assert.equals("", vim.wo[win].winhighlight)
      assert.equals("", vim.go.winhighlight)
      assert.equals("", vim.wo[win].winbar)
      assert.is_false(vim.wo[win].winfixwidth)
      assert.is_false(vim.go.winfixwidth)
      assert.is_false(vim.wo[win].diff)
      assert.is_true(vim.wo[win].number)
      assert.is_true(vim.wo[win].relativenumber)
      assert.is_true(vim.wo[win].wrap)
      assert.is_true(vim.o.number)
      assert.is_true(vim.api.nvim_win_get_width(win) > vim.api.nvim_win_get_width(tree.winid))
    end)

    it("i in the head pane opens the worktree line at the same screen row", function()
      local head_rows = {}
      local work_rows = {}
      for i = 1, 16 do
        head_rows[i] = "row " .. i .. " xxxx"
        work_rows[i] = head_rows[i]
      end
      table.insert(work_rows, 1, "INSERTED")
      write_file(tmp .. "/shift.txt", table.concat(head_rows, "\n") .. "\n")
      git(tmp, { "add", "shift.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "shift" })
      write_file(tmp .. "/shift.txt", table.concat(work_rows, "\n") .. "\n")
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/shift.txt")
      assert.is_true(vim.wait(4000, function()
        return tree._bsi_hunks and tree._bsi_hunks[1] and vim.api.nvim_win_is_valid(tree._bsi_b)
      end))
      vim.api.nvim_set_current_win(tree._bsi_b)
      vim.wo[tree._bsi_b].foldenable = false
      vim.api.nvim_win_set_cursor(tree._bsi_b, { 8, 4 })
      vim.cmd("normal! zt")
      vim.cmd("normal! \x19")
      local want_row = vim.fn.winline()
      local want_col = vim.api.nvim_win_get_cursor(0)[2]
      vim.cmd("normal i")
      local win, buf = editor_for("shift.txt")
      assert.is_not_nil(win)
      local cursor = vim.api.nvim_win_get_cursor(win)
      local text = vim.api.nvim_buf_get_lines(buf, cursor[1] - 1, cursor[1], false)[1]
      local row = vim.api.nvim_win_call(win, function()
        return vim.fn.winline()
      end)
      assert.equals(9, cursor[1])
      assert.equals("row 8 xxxx", text)
      assert.equals(want_col, cursor[2])
      assert.equals(want_row, row)
    end)

    it("d in the work pane discards staged and unstaged changes", function()
      git(tmp, { "add", "note.txt" })
      write_file(tmp .. "/note.txt", "newer\n")
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "newer" and vim.api.nvim_win_is_valid(tree._bsi_a)
      end))
      local discard_desc
      for _, map in ipairs(vim.api.nvim_buf_get_keymap(tree._bsi_a_buf, "n")) do
        if map.lhs == "d" then
          discard_desc = map.desc
        end
      end
      assert.equals("Discard file changes", discard_desc)
      vim.api.nvim_set_current_win(tree._bsi_a)
      vim.cmd("normal d")
      assert.equals("Discard changes in note.txt?", confirm_msg)
      assert.equals("old", vim.fn.readfile(tree.root_path .. "/note.txt")[1])
      assert.is_true(vim.wait(4000, function()
        return tree._bsi_a == nil and not tree._refreshing
      end))
      local st = vim.system({ "git", "-C", tmp, "status", "--porcelain" }, { text = true }):wait()
      assert.equals("", (st.stdout or ""):gsub("%s+$", ""))
      assert.is_true(tree.git_view)
    end)

    it("d keeps the file when discard is declined", function()
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new" and vim.api.nvim_win_is_valid(tree._bsi_a)
      end))
      vim.fn.confirm = function(msg)
        confirm_msg = msg
        return 2
      end
      vim.api.nvim_set_current_win(tree._bsi_a)
      vim.cmd("normal d")
      assert.equals("Discard changes in note.txt?", confirm_msg)
      assert.equals("new", vim.fn.readfile(tree.root_path .. "/note.txt")[1])
      assert.is_true(vim.api.nvim_win_is_valid(tree._bsi_a))
    end)

    it("d in the git tree discards the file under the cursor", function()
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      tree:refresh()
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new" and not tree._refreshing
      end))
      vim.api.nvim_set_current_win(tree.winid)
      local row = vim.api.nvim_win_get_cursor(tree.winid)[1]
      local node = tree.visible_nodes[row]
      assert.equals("file", node.type)
      assert.equals(tree.root_path .. "/note.txt", node.path)
      vim.cmd("normal d")
      assert.equals(1, vim.fn.filereadable(tree.root_path .. "/note.txt"))
      assert.equals("old", vim.fn.readfile(tree.root_path .. "/note.txt")[1])
      assert.is_true(vim.wait(4000, function()
        return tree._bsi_a == nil and not tree._refreshing
      end))
    end)

    it("d deletes an untracked file and shows a remaining change", function()
      write_file(tmp .. "/extra.txt", "extra\n")
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/extra.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "" and work == "extra" and vim.api.nvim_win_is_valid(tree._bsi_a)
      end))
      vim.api.nvim_set_current_win(tree._bsi_a)
      vim.cmd("normal d")
      assert.equals(0, vim.fn.filereadable(tmp .. "/extra.txt"))
      assert.equals("new", vim.fn.readfile(tmp .. "/note.txt")[1])
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new" and not tree._refreshing
      end))
    end)

    it("d removes a staged new file", function()
      write_file(tmp .. "/add.txt", "added\n")
      git(tmp, { "add", "add.txt" })
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/add.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "" and work == "added" and vim.api.nvim_win_is_valid(tree._bsi_a)
      end))
      vim.api.nvim_set_current_win(tree._bsi_a)
      vim.cmd("normal d")
      assert.equals(0, vim.fn.filereadable(tmp .. "/add.txt"))
      assert.equals("new", vim.fn.readfile(tmp .. "/note.txt")[1])
      local st = vim.system({ "git", "-C", tmp, "status", "--porcelain" }, { text = true }):wait()
      assert.is_nil((st.stdout or ""):find("add.txt", 1, true))
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new" and not tree._refreshing
      end))
    end)

    it("paints an added file as additions and a modified file as edits", function()
      write_file(tmp .. "/mod.txt", "alpha\nbeta\ngamma\n")
      git(tmp, { "add", "mod.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "mod" })
      write_file(tmp .. "/mod.txt", "alpha\nBETA\ngamma\nextra\n")
      write_file(tmp .. "/add.txt", "one\ntwo\nthree\n")
      write_file(tmp .. "/gone.txt", "del1\ndel2\n")
      git(tmp, { "add", "gone.txt" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "gone" })
      vim.fn.delete(tmp .. "/gone.txt")
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()

      local function hl(win, line)
        return vim.api.nvim_win_call(win, function()
          local id = vim.fn.diff_hlID(line, 1)
          if id == 0 then
            return ""
          end
          return vim.fn.synIDattr(id, "name")
        end)
      end

      local function show(path, needle)
        panel.show(tree, path)
        assert.is_true(vim.wait(4000, function()
          if not tree._bsi_a_buf or not tree._bsi_b_buf then
            return false
          end
          if not vim.api.nvim_buf_is_valid(tree._bsi_a_buf) or not vim.api.nvim_buf_is_valid(tree._bsi_b_buf) then
            return false
          end
          local work = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, -1, false), "\n")
          local head = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_b_buf, 0, -1, false), "\n")
          local found = work:find(needle, 1, true) or head:find(needle, 1, true)
          return found ~= nil
        end))
      end

      show(tree.root_path .. "/add.txt", "one")
      assert.equals("DiffAdd", hl(tree._bsi_a, 1))
      assert.equals("DiffAdd", hl(tree._bsi_a, 2))
      assert.equals("DiffAdd", hl(tree._bsi_a, 3))
      assert.equals("", hl(tree._bsi_a, 4))
      assert.equals("", hl(tree._bsi_b, 1))
      assert.equals(1, vim.api.nvim_win_call(tree._bsi_a, function()
        return vim.fn.line("w0")
      end))

      show(tree.root_path .. "/mod.txt", "BETA")
      assert.equals("", hl(tree._bsi_a, 1))
      assert.equals("DiffText", hl(tree._bsi_a, 2))
      assert.equals("", hl(tree._bsi_a, 3))
      assert.equals("DiffAdd", hl(tree._bsi_a, 4))
      assert.equals("", hl(tree._bsi_b, 1))
      assert.equals("DiffText", hl(tree._bsi_b, 2))
      assert.equals("", hl(tree._bsi_b, 3))

      show(tree.root_path .. "/add.txt", "one")
      assert.equals("DiffAdd", hl(tree._bsi_a, 1))
      assert.equals("DiffAdd", hl(tree._bsi_a, 3))
      assert.equals("", hl(tree._bsi_b, 1))

      show(tree.root_path .. "/gone.txt", "del1")
      assert.equals("", hl(tree._bsi_a, 1))
      assert.equals("DiffAdd", hl(tree._bsi_b, 1))
      assert.equals("DiffAdd", hl(tree._bsi_b, 2))
      assert.equals("", hl(tree._bsi_b, 3))
    end)

    it("lists a new directory of added files and paints each line as an addition", function()
      vim.fn.mkdir(tmp .. "/fresh/nested", "p")
      write_file(tmp .. "/fresh/a.lua", "one\ntwo\nthree\n")
      write_file(tmp .. "/fresh/nested/b.lua", "beta\n")
      write_file(tmp .. "/.gitignore", "skip/\n")
      git(tmp, { "add", ".gitignore" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "gi" })
      vim.fn.mkdir(tmp .. "/skip", "p")
      write_file(tmp .. "/skip/nope.lua", "nope\n")
      vim.fn.mkdir(tmp .. "/inner", "p")
      git(tmp .. "/inner", { "init" })
      write_file(tmp .. "/inner/z.txt", "z\n")

      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      tree:_load_git_view()
      assert.is_true(vim.wait(4000, function()
        return not tree._refreshing and tree.state and tree.state.root
      end))

      local files = {}
      local function walk(node)
        if node.type == "file" then
          files[node.name] = node
        end
        for _, child in ipairs(node.children or {}) do
          walk(child)
        end
      end
      walk(tree.state.root)
      assert.equals("file", files["a.lua"] and files["a.lua"].type)
      assert.equals("A", files["a.lua"].git_letter)
      assert.equals("file", files["b.lua"] and files["b.lua"].type)
      assert.equals("A", files["b.lua"].git_letter)
      assert.is_nil(files["nope.lua"])
      assert.is_nil(files["z.txt"])

      panel.show(tree, files["a.lua"].path)
      assert.is_true(vim.wait(4000, function()
        if not tree._bsi_a_buf or not vim.api.nvim_buf_is_valid(tree._bsi_a_buf) then
          return false
        end
        local work = table.concat(vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, -1, false), "\n")
        return work:find("one", 1, true) and work:find("three", 1, true)
      end))

      local function hl(win, line)
        return vim.api.nvim_win_call(win, function()
          local id = vim.fn.diff_hlID(line, 1)
          if id == 0 then
            return ""
          end
          return vim.fn.synIDattr(id, "name")
        end)
      end

      assert.equals("DiffAdd", hl(tree._bsi_a, 1))
      assert.equals("DiffAdd", hl(tree._bsi_a, 2))
      assert.equals("DiffAdd", hl(tree._bsi_a, 3))
      assert.equals("", hl(tree._bsi_a, 4))
      assert.equals("", hl(tree._bsi_b, 1))
    end)

    local function read_all(path)
      local fd = assert(vim.uv.fs_open(path, "r", 438))
      local stat = assert(vim.uv.fs_fstat(fd))
      local data = vim.uv.fs_read(fd, stat.size, 0) or ""
      vim.uv.fs_close(fd)
      return data
    end

    local function stub_image()
      local image_mod = require("bsi.ui.image")
      local calls = {}
      image_mod._api = {
        get_images = function()
          return {}
        end,
        from_file = function(path, opts)
          calls[#calls + 1] = { path = path, win = opts.window, buf = opts.buffer }
          return {
            render = function() end,
            clear = function() end,
          }
        end,
      }
      return calls
    end

    it("renders a changed image in both diff panes", function()
      write_file(tmp .. "/pic.png", "OLDIMG")
      git(tmp, { "add", "pic.png" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "pic" })
      write_file(tmp .. "/pic.png", "NEWIMG")
      local calls = stub_image()
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/pic.png")
      assert.is_true(vim.wait(4000, function()
        return #calls >= 2 and vim.bo[tree._bsi_a_buf].filetype == "image_nvim"
      end))
      assert.equals(tree._bsi_a, calls[1].win)
      assert.equals(tree._bsi_b, calls[2].win)
      assert.equals(vim.fn.resolve(tmp .. "/pic.png"), vim.fn.resolve(calls[1].path))
      assert.equals("NEWIMG", read_all(calls[1].path))
      assert.equals("OLDIMG", read_all(calls[2].path))
      assert.is_false(vim.wo[tree._bsi_a].diff)
      assert.is_false(vim.wo[tree._bsi_b].diff)
      assert.is_truthy((vim.wo[tree._bsi_a].winbar or ""):find("WORK", 1, true))
      assert.is_truthy((vim.wo[tree._bsi_b].winbar or ""):find("HEAD", 1, true))
      assert.equals(tree.winid, vim.api.nvim_get_current_win())
      local before = #calls
      panel.show(tree, tree.root_path .. "/note.txt")
      assert.is_true(vim.wait(4000, function()
        local head, work = sides()
        return head == "old" and work == "new" and vim.wo[tree._bsi_a].diff
      end))
      assert.equals(before, #calls)
    end)

    it("renders a deleted image on the HEAD side only", function()
      write_file(tmp .. "/gone.png", "OLDIMG")
      git(tmp, { "add", "gone.png" })
      git(tmp, { "-c", "commit.gpgsign=false", "commit", "-m", "gone-pic" })
      vim.fn.delete(tmp .. "/gone.png")
      local calls = stub_image()
      tree = tree_mod.new({ git_view = true, root = tmp })
      tree:open()
      panel.show(tree, tree.root_path .. "/gone.png")
      assert.is_true(vim.wait(4000, function()
        return #calls == 1 and vim.bo[tree._bsi_b_buf].filetype == "image_nvim"
      end))
      assert.equals(tree._bsi_b, calls[1].win)
      assert.equals("OLDIMG", read_all(calls[1].path))
      assert.equals("", vim.api.nvim_buf_get_lines(tree._bsi_a_buf, 0, 1, false)[1])
      assert.is_false(vim.wo[tree._bsi_a].diff)
      assert.is_false(vim.wo[tree._bsi_b].diff)
    end)
  end)
end)
