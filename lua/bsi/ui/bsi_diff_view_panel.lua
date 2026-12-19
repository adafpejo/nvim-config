local M = {}

local MARK = "bsi_diff_view_panel"
local image_view = require("bsi.ui.image")

function M.step(nodes, row, direction, count)
  local files = {}
  for i, node in ipairs(nodes or {}) do
    if node.type == "file" then
      files[#files + 1] = i
    end
  end
  if #files == 0 then
    return nil
  end
  count = count or 1
  if count < 1 then
    count = 1
  end
  local at
  for i, line in ipairs(files) do
    if line == row then
      at = i
      break
    end
  end
  local idx
  if at then
    local delta = direction == "prev" and -count or count
    idx = ((at - 1 + delta) % #files) + 1
  elseif direction == "prev" then
    idx = 1
    for i = #files, 1, -1 do
      if files[i] < row then
        idx = i
        break
      end
    end
    if count > 1 then
      idx = ((idx - 1 - (count - 1)) % #files) + 1
    end
  else
    idx = #files
    for i, line in ipairs(files) do
      if line > row then
        idx = i
        break
      end
    end
    if count > 1 then
      idx = ((idx - 1 + (count - 1)) % #files) + 1
    end
  end
  return files[idx]
end

function M.pair_line(hunks, line, from_head)
  line = line or 1
  if line < 1 then
    line = 1
  end
  local delta = 0
  for _, h in ipairs(hunks or {}) do
    local sa, ca, sb, cb = h[1] or 0, h[2] or 0, h[3] or 0, h[4] or 0
    local src_s, src_c, dst_s, dst_c
    if from_head then
      src_s, src_c, dst_s, dst_c = sa, ca, sb, cb
    else
      src_s, src_c, dst_s, dst_c = sb, cb, sa, ca
    end
    if src_c == 0 then
      if line <= src_s then
        local mapped = line + delta
        if mapped < 1 then
          mapped = 1
        end
        return mapped
      end
      delta = delta + dst_c
    else
      local src_last = src_s + src_c - 1
      if line < src_s then
        local mapped = line + delta
        if mapped < 1 then
          mapped = 1
        end
        return mapped
      end
      if line <= src_last then
        if dst_c == 0 then
          if dst_s < 1 then
            return 1
          end
          return dst_s
        end
        local rel = line - src_s
        local add = math.floor(rel * dst_c / src_c)
        if add >= dst_c then
          add = dst_c - 1
        end
        return dst_s + add
      end
      delta = delta + (dst_c - src_c)
    end
  end
  local mapped = line + delta
  if mapped < 1 then
    mapped = 1
  end
  return mapped
end

function M.change_lines(h)
  local sa = h[1] or 0
  local sb = h[3] or 0
  local head = sa
  local work = sb
  if head < 1 then
    head = 1
  end
  if work < 1 then
    work = 1
  end
  return head, work
end

local function tally_lines(rows, pane_cols, start, count)
  local seen, long = 0, 0
  local from = start or 1
  local till = count and (from + count - 1) or #rows
  if from < 1 then
    from = 1
  end
  for i = from, till do
    local line = rows[i]
    if line == nil then
      break
    end
    if line ~= "" then
      seen = seen + 1
      if vim.fn.strdisplaywidth(line) > pane_cols then
        long = long + 1
      end
    end
  end
  return seen, long
end

local function mostly_long(seen, long)
  return seen > 0 and long * 2 >= seen
end

function M.prefer_horizontal(left_rows, right_rows, hunks, opts)
  opts = opts or {}
  local pane_cols = opts.pane_cols or 40
  local few_limit = opts.few_limit or 12
  if pane_cols < 1 then
    pane_cols = 1
  end
  if few_limit < 1 then
    few_limit = 1
  end
  left_rows = left_rows or {}
  right_rows = right_rows or {}
  local span = 0
  local changed, changed_long = 0, 0
  local function take(rows, start, count)
    if not count or count < 1 or not start or start < 1 then
      return 0
    end
    local n = 0
    for i = start, start + count - 1 do
      if rows[i] == nil then
        break
      end
      n = n + 1
    end
    local seen, long = tally_lines(rows, pane_cols, start, count)
    changed = changed + seen
    changed_long = changed_long + long
    return n
  end
  for _, h in ipairs(hunks or {}) do
    local head_n = take(right_rows, h[1], h[2])
    local work_n = take(left_rows, h[3], h[4])
    if work_n > head_n then
      span = span + work_n
    else
      span = span + head_n
    end
  end
  if span == 0 or span > few_limit then
    return false
  end
  if mostly_long(changed, changed_long) then
    return true
  end
  local left_n, left_long = tally_lines(left_rows, pane_cols)
  local right_n, right_long = tally_lines(right_rows, pane_cols)
  return mostly_long(left_n + right_n, left_long + right_long)
end

local function repo_rel(root, abs)
  root = root or ""
  abs = abs or ""
  root = root:gsub("/+$", "")
  root = vim.fn.resolve(root)
  abs = vim.fn.resolve(abs)
  if root ~= "" and abs:sub(1, #root + 1) == root .. "/" then
    return abs:sub(#root + 2)
  end
  return abs
end

local function text_lines(text)
  if not text or text == "" then
    return { "" }
  end
  if text:find("\0", 1, true) then
    return { "Binary file" }
  end
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
  local rows = vim.split(text, "\n", { plain = true })
  if #rows > 1 and rows[#rows] == "" then
    rows[#rows] = nil
  end
  if #rows == 0 then
    return { "" }
  end
  return rows
end

local function read_disk(path)
  local uv = vim.uv or vim.loop
  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local stat = uv.fs_fstat(fd)
  local data = uv.fs_read(fd, stat and stat.size or 0, 0) or ""
  uv.fs_close(fd)
  return data
end

local function valid_win(win)
  return win and vim.api.nvim_win_is_valid(win)
end

local function set_win(win, name, value)
  pcall(vim.api.nvim_set_option_value, name, value, { scope = "local", win = win })
end

local function unlock(win)
  if not valid_win(win) then
    return
  end
  set_win(win, "winfixbuf", false)
  set_win(win, "winfixwidth", false)
  set_win(win, "winfixheight", false)
end

function M.remember(tree)
  if not tree or tree._bsi_saved_path and tree._bsi_saved_path ~= "" then
    return
  end
  if not valid_win(tree.winid) then
    return
  end
  local tab = vim.api.nvim_win_get_tabpage(tree.winid)
  local fallback
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if win ~= tree.winid and win ~= tree._bsi_a and win ~= tree._bsi_b and valid_win(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      local name = vim.api.nvim_buf_get_name(buf)
      if vim.bo[buf].buftype == "" and not name:find(MARK, 1, true) then
        if name ~= "" then
          tree._bsi_saved_buf = buf
          tree._bsi_saved_path = name
          return
        end
        fallback = buf
      end
    end
  end
  if fallback and not tree._bsi_saved_buf then
    tree._bsi_saved_buf = fallback
  end
end

local function focus_tree(tree)
  if valid_win(tree.winid) then
    pcall(vim.api.nvim_set_current_win, tree.winid)
  end
end

function M.focus_work(tree)
  if not tree or not valid_win(tree._bsi_a) then
    return false
  end
  pcall(vim.api.nvim_set_current_win, tree._bsi_a)
  return true
end

local function blank_rows(rows)
  return #rows == 1 and rows[1] == ""
end

local function anchor_rows(rows)
  if rows[#rows] == "" then
    return rows
  end
  local copy = {}
  for i, line in ipairs(rows) do
    copy[i] = line
  end
  copy[#copy + 1] = ""
  return copy
end

local function fill(buf, rows, path)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rows)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  local ft = vim.filetype.match({ filename = path }) or ""
  if vim.bo[buf].filetype ~= ft then
    vim.bo[buf].filetype = ft
  end
end

local function pause_diff(win)
  if not valid_win(win) or not vim.wo[win].diff then
    return
  end
  vim.api.nvim_win_call(win, function()
    pcall(vim.cmd, "diffoff")
  end)
end

local function paint(win, title)
  if valid_win(win) then
    pcall(function()
      vim.wo[win].winbar = title
    end)
  end
end

local function sync_diff(win)
  if not valid_win(win) then
    return
  end
  vim.api.nvim_win_call(win, function()
    if vim.wo.diff then
      pcall(vim.cmd, "diffupdate")
    else
      pcall(vim.cmd, "diffthis")
    end
    vim.wo.scrollbind = false
    vim.wo.cursorbind = false
  end)
end

local function diff_indices(head, work)
  local fn = (vim.text and vim.text.diff) or vim.diff
  local ok, hunks = pcall(fn, head or "", work or "", { result_type = "indices" })
  if ok and type(hunks) == "table" then
    return hunks
  end
  return {}
end

local function topline(win)
  return vim.api.nvim_win_call(win, function()
    return vim.fn.line("w0")
  end)
end

local function align_top(win, line)
  if not valid_win(win) then
    return
  end
  local last = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win))
  if line < 1 then
    line = 1
  end
  if line > last then
    line = last
  end
  pcall(vim.api.nvim_win_set_cursor, win, { line, 0 })
  vim.api.nvim_win_call(win, function()
    if vim.fn.line("w0") ~= line then
      pcall(vim.cmd, "normal! zt")
    end
  end)
end

local function release_sync(tree)
  vim.schedule(function()
    if tree then
      tree._bsi_syncing = false
    end
  end)
end

local function align_change(tree, head_line, work_line)
  tree._bsi_syncing = true
  align_top(tree._bsi_a, work_line)
  align_top(tree._bsi_b, head_line)
  release_sync(tree)
end

local function hook_scroll(tree)
  if tree._bsi_scroll_au then
    return
  end
  local group = vim.api.nvim_create_augroup("BsiDiffViewPanel", { clear = true })
  tree._bsi_scroll_au = group
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = function()
      if tree._bsi_syncing then
        return
      end
      local cur = vim.api.nvim_get_current_win()
      local other
      local from_head
      if cur == tree._bsi_a then
        other = tree._bsi_b
        from_head = false
      elseif cur == tree._bsi_b then
        other = tree._bsi_a
        from_head = true
      else
        return
      end
      if not valid_win(other) then
        return
      end
      local mapped = M.pair_line(tree._bsi_hunks, topline(cur), from_head)
      tree._bsi_syncing = true
      align_top(other, mapped)
      release_sync(tree)
    end,
  })
end

local function drop_scroll(tree)
  if tree._bsi_scroll_au then
    pcall(vim.api.nvim_del_augroup_by_id, tree._bsi_scroll_au)
    tree._bsi_scroll_au = nil
  end
end

local function drop_win(win)
  if not valid_win(win) then
    return
  end
  unlock(win)
  vim.api.nvim_win_call(win, function()
    pcall(vim.cmd, "diffoff")
  end)
  pcall(vim.api.nvim_win_close, win, true)
end

local function drop_image_tmp(tree)
  for _, path in ipairs(tree._bsi_image_tmp or {}) do
    pcall(vim.fn.delete, path)
  end
  tree._bsi_image_tmp = nil
end

local function image_window_opts(win, on)
  if not valid_win(win) then
    return
  end
  if on then
    set_win(win, "number", false)
    set_win(win, "relativenumber", false)
    set_win(win, "signcolumn", "no")
    set_win(win, "cursorline", false)
    return
  end
  for _, name in ipairs({ "number", "relativenumber", "signcolumn", "cursorline" }) do
    local ok, value = pcall(vim.api.nvim_get_option_value, name, { scope = "global" })
    if ok then
      set_win(win, name, value)
    end
  end
end

local function release_images(tree)
  if not tree or not tree._bsi_image then
    return
  end
  tree._bsi_image = false
  image_view.clear(tree._bsi_a, tree._bsi_a_buf)
  image_view.clear(tree._bsi_b, tree._bsi_b_buf)
  image_window_opts(tree._bsi_a, false)
  image_window_opts(tree._bsi_b, false)
  drop_image_tmp(tree)
end

function M.close(tree)
  if not tree then
    return
  end
  tree._bsi_gen = (tree._bsi_gen or 0) + 1
  tree._bsi_placed = false
  tree._bsi_editor_cleared = false
  release_images(tree)
  drop_scroll(tree)
  drop_win(tree._bsi_a)
  drop_win(tree._bsi_b)
  tree._bsi_a = nil
  tree._bsi_b = nil
  tree._bsi_a_buf = nil
  tree._bsi_b_buf = nil
  tree._bsi_hunks = nil
  tree._bsi_layout = nil
  tree._bsi_horizontal = nil
end

local function pane_width(tree, win)
  if not valid_win(win) then
    return
  end
  local minw = 16
  local tree_w = valid_win(tree.winid) and vim.api.nvim_win_get_width(tree.winid) or 30
  local maxw = math.max(minw, (vim.o.columns or 120) - tree_w - minw)
  return minw, maxw
end

local nudge_height

function M.nudge(tree, delta, win)
  if not tree then
    return
  end
  win = win or tree._bsi_a
  if win ~= tree._bsi_a and win ~= tree._bsi_b then
    win = tree._bsi_a
  end
  if not valid_win(win) then
    return
  end
  if tree._bsi_horizontal then
    nudge_height(tree, win, delta)
    return
  end
  local other = win == tree._bsi_a and tree._bsi_b or tree._bsi_a
  if valid_win(other) then
    set_win(other, "winfixwidth", false)
  end
  local minw, maxw = pane_width(tree, win)
  local cur = vim.api.nvim_win_get_width(win)
  local w = cur + (delta or 0)
  if w < minw then
    w = minw
  end
  if w > maxw then
    w = maxw
  end
  set_win(win, "winfixwidth", true)
  if cur ~= w then
    vim.api.nvim_win_set_width(win, w)
  end
  if win == tree._bsi_a then
    tree._bsi_pane_width = w
    tree._bsi_pane_width_b = nil
  else
    tree._bsi_pane_width_b = w
    tree._bsi_pane_width = nil
  end
end

local function apply_width(tree)
  if tree._bsi_horizontal then
    return
  end
  if tree._bsi_pane_width and valid_win(tree._bsi_a) then
    set_win(tree._bsi_a, "winfixwidth", true)
    pcall(vim.api.nvim_win_set_width, tree._bsi_a, tree._bsi_pane_width)
  end
  if tree._bsi_pane_width_b and valid_win(tree._bsi_b) then
    set_win(tree._bsi_b, "winfixwidth", true)
    pcall(vim.api.nvim_win_set_width, tree._bsi_b, tree._bsi_pane_width_b)
  end
end

local function apply_height(tree)
  if not tree._bsi_horizontal then
    return
  end
  if tree._bsi_pane_height and valid_win(tree._bsi_a) then
    set_win(tree._bsi_a, "winfixheight", true)
    pcall(vim.api.nvim_win_set_height, tree._bsi_a, tree._bsi_pane_height)
  end
  if tree._bsi_pane_height_b and valid_win(tree._bsi_b) then
    set_win(tree._bsi_b, "winfixheight", true)
    pcall(vim.api.nvim_win_set_height, tree._bsi_b, tree._bsi_pane_height_b)
  end
end

local function panes_stacked(tree)
  if not valid_win(tree._bsi_a) or not valid_win(tree._bsi_b) then
    return false
  end
  local above = vim.api.nvim_win_get_position(tree._bsi_a)
  local below = vim.api.nvim_win_get_position(tree._bsi_b)
  return below[1] > above[1]
end

local function release_pane_fix(tree)
  for _, win in ipairs({ tree._bsi_a, tree._bsi_b }) do
    if valid_win(win) then
      set_win(win, "winfixwidth", false)
      set_win(win, "winfixheight", false)
    end
  end
end

local function move_pane(win, target, vertical)
  pcall(vim.fn.win_splitmove, win, target, { vertical = vertical, rightbelow = true })
end

local function bound_width(tree, w, cap)
  local minw = 30
  if type(tree._width_bounds) == "function" then
    minw = select(1, tree:_width_bounds())
  end
  local frame = math.max(minw, (vim.o.columns or 120) - 1)
  if cap > frame then
    cap = frame
  end
  if not w or w < minw then
    w = minw
  end
  if w > cap then
    w = cap
  end
  return w
end

local function layout_tree_width(tree)
  if not valid_win(tree.winid) then
    return
  end
  if tree._width_manual then
    local cap = tree._bsi_horizontal and 120 or 140
    local w = bound_width(tree, tree._width_applied, cap)
    if vim.api.nvim_win_get_width(tree.winid) ~= w then
      pcall(vim.api.nvim_win_set_width, tree.winid, w)
    end
    return
  end
  if type(tree._apply_width) == "function" then
    tree:_apply_width()
  end
end

local function stack_panes(tree, horizontal)
  if not valid_win(tree.winid) or not valid_win(tree._bsi_a) or not valid_win(tree._bsi_b) then
    return
  end
  local stacked = panes_stacked(tree)
  if horizontal == stacked then
    tree._bsi_horizontal = horizontal
    layout_tree_width(tree)
    return
  end
  local back = vim.api.nvim_get_current_win()
  release_pane_fix(tree)
  move_pane(tree._bsi_a, tree.winid, true)
  move_pane(tree._bsi_b, tree._bsi_a, not horizontal)
  focus_tree(tree)
  pcall(vim.cmd, "wincmd H")
  tree._bsi_horizontal = horizontal
  tree._bsi_placed = true
  layout_tree_width(tree)
  if valid_win(back) and back ~= tree.winid then
    pcall(vim.api.nvim_set_current_win, back)
  end
end

function M.layout(tree, horizontal)
  if not tree then
    return
  end
  tree._bsi_layout = horizontal and "h" or "v"
  if not valid_win(tree._bsi_a) or not valid_win(tree._bsi_b) then
    return
  end
  stack_panes(tree, horizontal)
  if valid_win(tree._bsi_a) then
    sync_diff(tree._bsi_a)
  end
  if valid_win(tree._bsi_b) then
    sync_diff(tree._bsi_b)
  end
  apply_width(tree)
  apply_height(tree)
end

local function vertical_pane_cols(tree)
  local cols = vim.o.columns or 120
  local tree_w = 30
  if tree and valid_win(tree.winid) then
    tree_w = vim.api.nvim_win_get_width(tree.winid)
  end
  local avail = cols - tree_w - 2
  if avail < 2 then
    avail = 2
  end
  return math.floor(avail / 2)
end

local function few_changed_limit()
  local rows = vim.o.lines or 40
  local half = math.floor((rows - 6) / 2)
  if half < 8 then
    return 8
  end
  return half
end

function nudge_height(tree, win, delta)
  local other = win == tree._bsi_a and tree._bsi_b or tree._bsi_a
  if valid_win(other) then
    set_win(other, "winfixheight", false)
  end
  local minh = 4
  local total = vim.api.nvim_win_get_height(win)
  if valid_win(other) then
    total = total + vim.api.nvim_win_get_height(other)
  end
  local maxh = total - minh
  if maxh < minh then
    maxh = minh
  end
  local cur = vim.api.nvim_win_get_height(win)
  local h = cur + (delta or 0)
  if h < minh then
    h = minh
  end
  if h > maxh then
    h = maxh
  end
  set_win(win, "winfixheight", true)
  if cur ~= h then
    pcall(vim.api.nvim_win_set_height, win, h)
  end
  if win == tree._bsi_a then
    tree._bsi_pane_height = h
    tree._bsi_pane_height_b = nil
  else
    tree._bsi_pane_height_b = h
    tree._bsi_pane_height = nil
  end
end

local function jump_one(tree, dir)
  local hunks = tree._bsi_hunks or {}
  if #hunks == 0 or not valid_win(tree._bsi_a) then
    return false
  end
  local cur = vim.api.nvim_win_get_cursor(tree._bsi_a)[1]
  local pick
  if dir < 0 then
    for i = #hunks, 1, -1 do
      local _, work = M.change_lines(hunks[i])
      if work < cur then
        pick = hunks[i]
        break
      end
    end
  else
    for _, h in ipairs(hunks) do
      local _, work = M.change_lines(h)
      if work > cur then
        pick = h
        break
      end
    end
  end
  if not pick then
    return false
  end
  local head_line, work_line = M.change_lines(pick)
  local back = vim.api.nvim_get_current_win()
  align_change(tree, head_line, work_line)
  if valid_win(back) then
    pcall(vim.api.nvim_set_current_win, back)
  end
  return true
end

function M.jump(tree, dir)
  if not tree then
    return
  end
  local times = dir or 1
  local step = 1
  if times < 0 then
    step = -1
    times = -times
  end
  if times < 1 then
    times = 1
  end
  for _ = 1, times do
    if not jump_one(tree, step) then
      return
    end
  end
end

local function arm_keys(tree, buf, win)
  local opts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", function()
    M.quit(tree)
  end, vim.tbl_extend("force", opts, { desc = "Close BsiDiffViewPanel" }))
  vim.keymap.set("n", ">", function()
    M.nudge(tree, 8, win)
  end, vim.tbl_extend("force", opts, { desc = "Widen diff pane" }))
  vim.keymap.set("n", "<", function()
    M.nudge(tree, -8, win)
  end, vim.tbl_extend("force", opts, { desc = "Narrow diff pane" }))
  vim.keymap.set("n", "]c", function()
    M.jump(tree, vim.v.count1)
  end, vim.tbl_extend("force", opts, { desc = "Next change" }))
  vim.keymap.set("n", "[c", function()
    M.jump(tree, -vim.v.count1)
  end, vim.tbl_extend("force", opts, { desc = "Previous change" }))
  vim.keymap.set("n", "i", function()
    M.open_in_tree(tree)
  end, vim.tbl_extend("force", opts, { desc = "Open file in tree" }))
  vim.keymap.set("n", "d", function()
    M.discard(tree)
  end, vim.tbl_extend("force", opts, { desc = "Discard file changes" }))
  vim.keymap.set("n", "h", function()
    focus_tree(tree)
  end, vim.tbl_extend("force", opts, { desc = "Focus the tree" }))
  vim.keymap.set("n", "H", function()
    M.layout(tree, true)
  end, vim.tbl_extend("force", opts, { desc = "Stack diff panes" }))
  vim.keymap.set("n", "V", function()
    M.layout(tree, false)
  end, vim.tbl_extend("force", opts, { desc = "Side-by-side diff panes" }))
  vim.keymap.set("n", "m", function()
    tree:toggle_reviewed()
  end, vim.tbl_extend("force", opts, { desc = "Mark file reviewed" }))
  vim.keymap.set("n", "M", function()
    tree:toggle_hide_reviewed()
  end, vim.tbl_extend("force", opts, { desc = "Hide reviewed files" }))
  vim.keymap.set("n", "c", function()
    M.comment_line(tree, win)
  end, vim.tbl_extend("force", opts, { desc = "Comment on this line" }))
end

local function make_side(tree, role)
  vim.api.nvim_set_current_win(tree.winid)
  vim.cmd("botright vsplit")
  local win = vim.api.nvim_get_current_win()
  unlock(win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  pcall(vim.api.nvim_buf_set_name, buf, MARK .. "://" .. role .. "/" .. buf)
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_win_set_var(win, MARK, role)
  vim.wo[win].wrap = false
  vim.wo[win].foldmethod = "diff"
  vim.wo[win].scrollbind = false
  vim.wo[win].cursorbind = false
  set_win(win, "winfixbuf", true)
  arm_keys(tree, buf, win)
  return win, buf
end

local function side_mark(win)
  if not valid_win(win) then
    return nil
  end
  local ok, val = pcall(vim.api.nvim_win_get_var, win, MARK)
  if ok then
    return val
  end
end

local function side_ok(tree, win, buf, role)
  return valid_win(win)
    and side_mark(win) == role
    and buf
    and vim.api.nvim_buf_is_valid(buf)
    and vim.api.nvim_win_get_buf(win) == buf
end

local function ensure(tree)
  if side_ok(tree, tree._bsi_a, tree._bsi_a_buf, "a") and side_ok(tree, tree._bsi_b, tree._bsi_b_buf, "b") then
    return true
  end
  M.close(tree)
  if not valid_win(tree.winid) then
    return false
  end
  M.remember(tree)
  tree._bsi_a, tree._bsi_a_buf = make_side(tree, "a")
  tree._bsi_b, tree._bsi_b_buf = make_side(tree, "b")
  hook_scroll(tree)
  return true
end

local function clear_editor(tree)
  if tree._bsi_editor_cleared or not valid_win(tree.winid) then
    return
  end
  local keep = {}
  if tree.winid then
    keep[tree.winid] = true
  end
  if tree._bsi_a then
    keep[tree._bsi_a] = true
  end
  if tree._bsi_b then
    keep[tree._bsi_b] = true
  end
  local tab = vim.api.nvim_win_get_tabpage(tree.winid)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
    if not keep[win] and valid_win(win) then
      local cfg = vim.api.nvim_win_get_config(win)
      if cfg.relative == "" then
        unlock(win)
        pcall(vim.api.nvim_win_close, win, true)
      end
    end
  end
  tree._bsi_editor_cleared = true
end

local function place(tree)
  if tree._bsi_placed or not valid_win(tree.winid) then
    return
  end
  focus_tree(tree)
  pcall(vim.cmd, "wincmd H")
  tree._bsi_placed = true
end

local function unmap_tree(tree)
  tree._git_keys_bound = false
  if not tree.bufnr or not vim.api.nvim_buf_is_valid(tree.bufnr) then
    return
  end
  for _, lhs in ipairs({ "j", "k", "]c", "[c", "i", "l", "H", "V", "zc", "zo", "m", "M" }) do
    pcall(vim.keymap.del, "n", lhs, { buffer = tree.bufnr })
  end
  vim.keymap.set("n", "h", function()
    tree:toggle_show_ignored()
  end, { buffer = tree.bufnr, silent = true, nowait = true, desc = "Tree: Toggle ignored dirs" })
  vim.keymap.set("n", ">", function()
    tree:nudge_width(3)
  end, { buffer = tree.bufnr, silent = true, desc = "Tree: Widen tree by 3 columns" })
  vim.keymap.set("n", "<", function()
    tree:nudge_width(-3)
  end, { buffer = tree.bufnr, silent = true, desc = "Tree: Narrow tree by 3 columns" })
  vim.keymap.set("n", "d", function()
    tree:_delete_node()
  end, { buffer = tree.bufnr, silent = true, desc = "Tree: Delete file or directory" })
end

local function plain_editor(win)
  if not valid_win(win) then
    return
  end
  unlock(win)
  set_win(win, "winhighlight", "")
  set_win(win, "winbar", "")
  local names = {
    "cursorline",
    "number",
    "relativenumber",
    "wrap",
    "linebreak",
    "foldmethod",
    "foldenable",
    "foldcolumn",
    "signcolumn",
  }
  for _, name in ipairs(names) do
    local ok, value = pcall(vim.api.nvim_get_option_value, name, { scope = "global" })
    if ok then
      set_win(win, name, value)
    end
  end
  set_win(win, "diff", false)
  set_win(win, "scrollbind", false)
  set_win(win, "cursorbind", false)
end

local function widen_editor(tree, win)
  if not valid_win(tree.winid) or not valid_win(win) then
    return
  end
  local tree_w = vim.api.nvim_win_get_width(tree.winid)
  local cur = vim.api.nvim_win_get_width(win)
  if cur > tree_w then
    return
  end
  local want = (vim.o.columns or 0) - tree_w - 1
  if want > cur then
    pcall(vim.api.nvim_win_set_width, win, want)
  end
end

local function show_saved(tree, buf, path)
  if not valid_win(tree.winid) then
    return
  end
  local named = path and path ~= ""
  local plain = buf and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == ""
  if not named and not plain then
    focus_tree(tree)
    return
  end
  vim.api.nvim_set_current_win(tree.winid)
  vim.cmd("botright vsplit")
  local win = vim.api.nvim_get_current_win()
  plain_editor(win)
  if named then
    vim.cmd("edit " .. vim.fn.fnameescape(path))
  else
    vim.api.nvim_win_set_buf(win, buf)
  end
  if vim.api.nvim_win_get_buf(win) == tree.bufnr then
    plain_editor(win)
    if named then
      vim.cmd("edit " .. vim.fn.fnameescape(path))
    elseif plain then
      vim.api.nvim_win_set_buf(win, buf)
    end
  end
  plain_editor(win)
  widen_editor(tree, win)
end

local function git_run(root, args)
  local cmd = { "git", "-C", root, "--no-optional-locks" }
  for _, arg in ipairs(args) do
    cmd[#cmd + 1] = arg
  end
  local ok, out = pcall(function()
    return vim.system(cmd, { text = true }):wait()
  end)
  if not ok then
    return nil
  end
  return out
end

local function discard_file(root, abs)
  local rel = repo_rel(root, abs)
  if rel == "" or rel:sub(1, 1) == "/" then
    return false
  end
  for seg in rel:gmatch("[^/]+") do
    if seg == "." or seg == ".." then
      return false
    end
  end
  local uv = vim.uv or vim.loop
  local lst = uv.fs_lstat(abs)
  if lst and lst.type == "directory" then
    return false
  end
  local probe = git_run(root, { "cat-file", "-e", "HEAD:" .. rel })
  if probe and probe.code == 0 then
    local restored = git_run(root, { "restore", "--source=HEAD", "--staged", "--worktree", "--", rel })
    return restored and restored.code == 0
  end
  if not probe or probe.code ~= 128 then
    return false
  end
  git_run(root, { "reset", "-q", "HEAD", "--", rel })
  git_run(root, { "rm", "-q", "--cached", "-f", "--", rel })
  if not lst then
    return true
  end
  return vim.fn.delete(abs) == 0
end

local function clear_branch(tree)
  tree._branch_view = false
  tree._branch_base = nil
  tree._branch_rename = nil
  tree._branch_label = nil
  tree._branch_repos = nil
  tree._review = nil
end

local function find_git_root(abs, stop)
  local uv = vim.uv or vim.loop
  if not abs or abs == "" then
    return nil
  end
  local dir = vim.fn.resolve(vim.fn.fnamemodify(abs, ":p")):gsub("/+$", "")
  local st = uv.fs_stat(dir)
  if not st or st.type ~= "directory" then
    dir = vim.fn.fnamemodify(dir, ":h"):gsub("/+$", "")
  end
  if stop and stop ~= "" then
    stop = vim.fn.resolve(stop):gsub("/+$", "")
  else
    stop = nil
  end
  while dir and dir ~= "" do
    if uv.fs_stat(dir .. "/.git") then
      return dir
    end
    if stop and dir == stop then
      return nil
    end
    local parent = vim.fn.fnamemodify(dir, ":h"):gsub("/+$", "")
    if parent == dir then
      return nil
    end
    dir = parent
  end
end

local function branch_hit(tree, abs)
  local repos = tree._branch_repos
  if type(repos) ~= "table" then
    return nil
  end
  local abs_n = vim.fn.resolve(vim.fn.fnamemodify(abs, ":p")):gsub("/+$", "")
  local best_root, best
  for root, info in pairs(repos) do
    local resolved = vim.fn.resolve(root):gsub("/+$", "")
    if abs_n == resolved or abs_n:sub(1, #resolved + 1) == resolved .. "/" then
      if not best_root or #resolved > #best_root then
        best_root = resolved
        best = info
      end
    end
  end
  if not best then
    return nil
  end
  return best_root, best
end

function M.discard(tree)
  if not tree or not tree.git_view then
    return
  end
  if tree._review and tree._review.head and tree._review.head ~= "" then
    vim.notify("Merge request review is read-only", vim.log.levels.WARN)
    return
  end
  if tree._branch_view or (tree._branch_base and tree._branch_base ~= "") then
    vim.notify("Branch comparison is read-only", vim.log.levels.WARN)
    return
  end
  local path = M.file_at(tree)
  if not path or path == "" or not tree.root_path or tree.root_path == "" then
    return
  end
  local full = vim.fn.fnamemodify(path, ":p")
  full = full:gsub("/+$", "")
  local abs = vim.fn.resolve(full)
  local root = find_git_root(abs, tree.root_path) or tree.root_path
  local rel = repo_rel(root, abs)
  local label = rel
  if label == "" then
    label = vim.fn.fnamemodify(abs, ":t")
  end
  local choice = vim.fn.confirm("Discard changes in " .. label .. "?", "&Yes\n&No", 2)
  if choice ~= 1 then
    return
  end
  if not discard_file(root, abs) then
    vim.notify("Failed to discard " .. rel, vim.log.levels.ERROR)
    return
  end
  pcall(vim.cmd, "checktime")
  tree:refresh()
end

function M.file_at(tree)
  if not tree then
    return nil
  end
  if valid_win(tree.winid) and vim.api.nvim_get_current_win() == tree.winid then
    local row = vim.api.nvim_win_get_cursor(tree.winid)[1]
    local node = (tree.visible_nodes or {})[row]
    if node and node.type == "file" and node.path and node.path ~= "" then
      return node.path
    end
  end
  if tree._bsi_file and tree._bsi_file ~= "" then
    return tree._bsi_file
  end
  if tree._git_selected and tree._git_selected ~= "" then
    return tree._git_selected
  end
end

local function capture_place(tree)
  local cur = vim.api.nvim_get_current_win()
  local from_head = cur == tree._bsi_b
  if cur ~= tree._bsi_a and not from_head then
    return nil
  end
  if not valid_win(cur) then
    return nil
  end
  return vim.api.nvim_win_call(cur, function()
    local view = vim.fn.winsaveview()
    local lnum = view.lnum or 1
    if from_head then
      lnum = M.pair_line(tree._bsi_hunks, lnum, true)
    end
    return {
      lnum = lnum,
      col = view.col or 0,
      leftcol = view.leftcol or 0,
      winline = vim.fn.winline(),
    }
  end)
end

local function apply_place(place)
  if not place then
    return
  end
  local last = vim.api.nvim_buf_line_count(0)
  local lnum = place.lnum or 1
  if lnum < 1 then
    lnum = 1
  end
  if lnum > last then
    lnum = last
  end
  local text = vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, false)[1] or ""
  local col = place.col or 0
  if col < 0 then
    col = 0
  end
  if col > #text then
    col = #text
  end
  vim.api.nvim_win_set_cursor(0, { lnum, col })
  pcall(vim.cmd, "normal! zt")
  local want = place.winline or 1
  local height = vim.api.nvim_win_get_height(0)
  if want > height then
    want = height
  end
  if want > 1 then
    pcall(vim.cmd, "normal! " .. (want - 1) .. "\x19")
  end
  local view = vim.fn.winsaveview()
  view.lnum = lnum
  view.col = col
  view.leftcol = place.leftcol or 0
  view.curswant = col
  vim.fn.winrestview(view)
end

function M.open_in_tree(tree)
  if not tree then
    return
  end
  local path = M.file_at(tree)
  if not path or path == "" then
    return
  end
  local place = capture_place(tree)
  local full = vim.fn.fnamemodify(path, ":p")
  full = full:gsub("/+$", "")
  path = vim.fn.resolve(full)
  local uv = vim.uv or vim.loop
  local stat = uv.fs_stat(path)
  local exists = stat and stat.type == "file"
  tree._git_gen = (tree._git_gen or 0) + 1
  tree.git_view = false
  clear_branch(tree)
  tree._git_selected = nil
  tree._bsi_file = nil
  unmap_tree(tree)
  M.close(tree)
  tree._bsi_saved_buf = nil
  tree._bsi_saved_path = nil
  tree:refresh()
  if not exists then
    focus_tree(tree)
    return
  end
  show_saved(tree, nil, path)
  apply_place(place)
  vim.cmd.stopinsert()
  local tree_mod = require("bsi.ui.tree")
  tree_mod.set_opened_buffer(vim.api.nvim_get_current_buf())
  tree._visible_dirty = true
  tree:render()
  tree:find_file(path)
end

function M.show_text(tree, text, label)
  if not tree or not valid_win(tree.winid) then
    return false
  end
  M.remember(tree)
  if not side_ok(tree, tree._bsi_a, tree._bsi_a_buf, "a") then
    M.close(tree)
    if not valid_win(tree.winid) then
      return false
    end
    place(tree)
    clear_editor(tree)
    focus_tree(tree)
    tree._bsi_a, tree._bsi_a_buf = make_side(tree, "a")
  else
    place(tree)
    if valid_win(tree._bsi_b) then
      unlock(tree._bsi_b)
      pcall(vim.api.nvim_win_close, tree._bsi_b, true)
    end
    tree._bsi_b = nil
    tree._bsi_b_buf = nil
  end
  if not valid_win(tree._bsi_a) or not tree._bsi_a_buf then
    return false
  end
  tree._bsi_text = true
  tree._bsi_gen = (tree._bsi_gen or 0) + 1
  pause_diff(tree._bsi_a)
  local rows = text_lines(text or "")
  fill(tree._bsi_a_buf, rows, "bsigit.md")
  vim.bo[tree._bsi_a_buf].filetype = "markdown"
  vim.wo[tree._bsi_a].wrap = true
  paint(tree._bsi_a, " BsiGit  " .. (label or ""))
  if vim.api.nvim_win_get_buf(tree._bsi_a) ~= tree._bsi_a_buf then
    unlock(tree._bsi_a)
    vim.api.nvim_win_set_buf(tree._bsi_a, tree._bsi_a_buf)
    set_win(tree._bsi_a, "winfixbuf", true)
  end
  focus_tree(tree)
  return true
end

function M.quit(tree)
  if not tree then
    return
  end
  local on_close = type(tree._review) == "table" and tree._review.on_close or nil
  if tree._bsigit and on_close then
    tree._git_gen = (tree._git_gen or 0) + 1
    clear_branch(tree)
    unmap_tree(tree)
    M.close(tree)
    on_close()
    return
  end
  local leaving = tree._bsigit
  tree._bsigit = nil
  tree._bsigit_nodes = nil
  tree._bsigit_bar = nil
  local path = tree._bsi_saved_path
  local buf = tree._bsi_saved_buf
  tree._git_gen = (tree._git_gen or 0) + 1
  tree.git_view = false
  clear_branch(tree)
  unmap_tree(tree)
  if leaving and tree.restore_list_keys then
    tree:restore_list_keys()
  end
  M.close(tree)
  tree._bsi_saved_buf = nil
  tree._bsi_saved_path = nil
  tree:refresh()
  show_saved(tree, buf, path)
  if on_close then
    on_close()
  end
end

function M.comment_line(tree, win)
  local review = tree and tree._review
  if type(review) ~= "table" or not review.iid or type(review.on_comment) ~= "function" then
    return
  end
  if not valid_win(win) then
    return
  end
  local line = vim.api.nvim_win_get_cursor(win)[1]
  local rel = repo_rel(tree.root_path or "", tree._bsi_file or "")
  local old_path = rel
  local ren = review.rename
  if ren and tree._bsi_file and ren[tree._bsi_file] and ren[tree._bsi_file] ~= "" then
    old_path = ren[tree._bsi_file]
  end
  local side = "new"
  if win == tree._bsi_b then
    side = "old"
  end
  review.on_comment({
    path = rel,
    old_path = old_path,
    line = line,
    side = side,
  })
end

function M.show_comments(tree)
  if not tree or not tree._bsi_a_buf or not tree._bsi_b_buf then
    return
  end
  if not vim.api.nvim_buf_is_valid(tree._bsi_a_buf) or not vim.api.nvim_buf_is_valid(tree._bsi_b_buf) then
    return
  end
  local ns = vim.api.nvim_create_namespace("bsi_review_notes")
  vim.api.nvim_buf_clear_namespace(tree._bsi_a_buf, ns, 0, -1)
  vim.api.nvim_buf_clear_namespace(tree._bsi_b_buf, ns, 0, -1)
  local review = tree._review
  if type(review) ~= "table" or type(review.comments) ~= "table" then
    return
  end
  vim.api.nvim_set_hl(0, "BsiReviewNote", { fg = "#7aa2f7" })
  local rel = repo_rel(tree.root_path or "", tree._bsi_file or "")
  local old_rel = rel
  local ren = review.rename
  if ren and tree._bsi_file and ren[tree._bsi_file] and ren[tree._bsi_file] ~= "" then
    old_rel = ren[tree._bsi_file]
  end
  local function place(buf, line, text)
    local count = vim.api.nvim_buf_line_count(buf)
    if type(line) ~= "number" or line < 1 or line > count then
      return
    end
    local excerpt = (text or ""):gsub("%s+", " ")
    if #excerpt > 80 then
      excerpt = excerpt:sub(1, 77) .. "..."
    end
    pcall(vim.api.nvim_buf_set_extmark, buf, ns, line - 1, 0, {
      sign_text = "▶",
      sign_hl_group = "BsiReviewNote",
      virt_text = { { excerpt, "BsiReviewNote" } },
      virt_text_pos = "eol",
    })
  end
  for _, item in ipairs(review.comments) do
    local pos = item.position
    if type(pos) == "table" then
      if pos.new_line and (pos.new_path == rel or pos.new_path == "") then
        place(tree._bsi_a_buf, pos.new_line, item.text)
      end
      if pos.old_line and (pos.old_path == old_rel or pos.old_path == rel) then
        place(tree._bsi_b_buf, pos.old_line, item.text)
      end
    end
  end
  if valid_win(tree._bsi_a) then
    vim.wo[tree._bsi_a].signcolumn = "yes"
  end
  if valid_win(tree._bsi_b) then
    vim.wo[tree._bsi_b].signcolumn = "yes"
  end
end

function M.leave(tree)
  if not tree then
    return
  end
  local path = tree._bsi_saved_path
  local buf = tree._bsi_saved_buf
  tree._git_gen = (tree._git_gen or 0) + 1
  tree.git_view = false
  clear_branch(tree)
  unmap_tree(tree)
  M.close(tree)
  tree._bsi_saved_buf = nil
  tree._bsi_saved_path = nil
  show_saved(tree, buf, path)
end

local function suffix(path)
  local ext = path:match("(%.[^%.\\/]+)$")
  if ext and #ext <= 8 then
    return ext
  end
  return ""
end

local function remember_tmp(tree, path)
  if not path or path == "" then
    return
  end
  tree._bsi_image_tmp = tree._bsi_image_tmp or {}
  tree._bsi_image_tmp[#tree._bsi_image_tmp + 1] = path
end

local function git_blob_file(root, spec, ext, done)
  vim.system({ "git", "-C", root, "--no-optional-locks", "cat-file", "blob", spec }, { text = false }, function(obj)
    vim.schedule(function()
      if not obj or obj.code ~= 0 or type(obj.stdout) ~= "string" or obj.stdout == "" then
        done(nil)
        return
      end
      local path = vim.fn.tempname() .. (ext or "")
      local fd = vim.uv.fs_open(path, "w", 420)
      if not fd then
        done(nil)
        return
      end
      vim.uv.fs_write(fd, obj.stdout, 0)
      vim.uv.fs_close(fd)
      done(path)
    end)
  end)
end

local function blank_image_buf(buf)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = "image_nvim"
end

local function show_image_side(win, buf, path)
  image_window_opts(win, true)
  blank_image_buf(buf)
  if path and path ~= "" and vim.uv.fs_stat(path) then
    image_view.place(path, win, buf)
    return
  end
  image_view.clear(win, buf)
end

local function present_images(tree, gen, rel, left_path, right_path, left_label, right_label)
  if gen ~= tree._bsi_gen then
    return
  end
  if not side_ok(tree, tree._bsi_a, tree._bsi_a_buf, "a") or not side_ok(tree, tree._bsi_b, tree._bsi_b_buf, "b") then
    return
  end
  tree._bsi_hunks = {}
  pause_diff(tree._bsi_a)
  pause_diff(tree._bsi_b)
  show_image_side(tree._bsi_a, tree._bsi_a_buf, left_path)
  show_image_side(tree._bsi_b, tree._bsi_b_buf, right_path)
  paint(tree._bsi_a, " BsiDiffViewPanel  " .. left_label .. "  " .. rel)
  paint(tree._bsi_b, " BsiDiffViewPanel  " .. right_label .. "  " .. rel)
  align_change(tree, 1, 1)
  stack_panes(tree, tree._bsi_layout == "h")
  apply_width(tree)
  if tree._bsi_focus_diff then
    tree._bsi_focus_diff = nil
    if not M.focus_work(tree) then
      focus_tree(tree)
    end
    return
  end
  focus_tree(tree)
end

local function image_request(tree, abs_path, rel)
  local review = tree._review
  if type(review) == "table" and review.head and review.head ~= "" and review.base and review.base ~= "" then
    local old_rel = rel
    local ren = review.rename
    if ren and ren[abs_path] and ren[abs_path] ~= "" then
      old_rel = ren[abs_path]
    end
    return { spec = review.head .. ":" .. rel },
      { spec = review.base .. ":" .. old_rel },
      review.head_label or "MR",
      review.base_label or "BASE"
  end
  local _, info = branch_hit(tree, abs_path)
  local base = info and info.base or nil
  local right_label = info and info.label or nil
  local ren = info and info.rename or nil
  if not base or base == "" then
    base = tree._branch_base
    right_label = tree._branch_label
    ren = tree._branch_rename
  end
  if type(base) == "string" and base ~= "" then
    local old_rel = rel
    if ren and ren[abs_path] and ren[abs_path] ~= "" then
      old_rel = ren[abs_path]
    end
    return { disk = abs_path }, { spec = base .. ":" .. old_rel }, "WORK", right_label or "BASE"
  end
  return { disk = abs_path }, { spec = "HEAD:" .. rel }, "WORK", "HEAD"
end

local function show_image_diff(tree, gen, abs_path, root, rel)
  local left, right, left_label, right_label = image_request(tree, abs_path, rel)
  local ext = suffix(abs_path)
  local pending = 2
  local left_path, right_path
  local function finish()
    pending = pending - 1
    if pending > 0 then
      return
    end
    present_images(tree, gen, rel, left_path, right_path, left_label, right_label)
  end
  local function load(side, assign)
    if side.disk then
      if vim.uv.fs_stat(side.disk) then
        assign(side.disk)
      else
        assign(nil)
      end
      finish()
      return
    end
    if not side.spec or side.spec == "" then
      assign(nil)
      finish()
      return
    end
    git_blob_file(root, side.spec, ext, function(path)
      if gen ~= tree._bsi_gen then
        if path then
          pcall(vim.fn.delete, path)
        end
        return
      end
      if path then
        remember_tmp(tree, path)
      end
      assign(path)
      finish()
    end)
  end
  load(left, function(path)
    left_path = path
  end)
  load(right, function(path)
    right_path = path
  end)
end

local function git_blob(root, spec, done)
  vim.system({ "git", "-C", root, "--no-optional-locks", "show", spec }, { text = true }, function(obj)
    vim.schedule(function()
      if obj and obj.code == 0 then
        done(obj.stdout or "")
      else
        done("")
      end
    end)
  end)
end

local function present(tree, gen, rel, path, left_text, right_text, left_label, right_label)
  if gen ~= tree._bsi_gen then
    return
  end
  if not side_ok(tree, tree._bsi_a, tree._bsi_a_buf, "a") or not side_ok(tree, tree._bsi_b, tree._bsi_b_buf, "b") then
    return
  end
  release_images(tree)
  local hunks = diff_indices(right_text, left_text)
  tree._bsi_hunks = hunks
  local right_rows = text_lines(right_text)
  local left_rows = text_lines(left_text)
  if blank_rows(right_rows) ~= blank_rows(left_rows) then
    if blank_rows(right_rows) then
      left_rows = anchor_rows(left_rows)
    else
      right_rows = anchor_rows(right_rows)
    end
  end
  local horizontal
  if tree._bsi_layout == "h" then
    horizontal = true
  elseif tree._bsi_layout == "v" then
    horizontal = false
  else
    horizontal = M.prefer_horizontal(left_rows, right_rows, hunks, {
      pane_cols = vertical_pane_cols(tree),
      few_limit = few_changed_limit(),
    })
  end
  pause_diff(tree._bsi_a)
  pause_diff(tree._bsi_b)
  fill(tree._bsi_a_buf, left_rows, path)
  fill(tree._bsi_b_buf, right_rows, path)
  paint(tree._bsi_a, " BsiDiffViewPanel  " .. left_label .. "  " .. rel)
  paint(tree._bsi_b, " BsiDiffViewPanel  " .. right_label .. "  " .. rel)
  stack_panes(tree, horizontal)
  sync_diff(tree._bsi_a)
  sync_diff(tree._bsi_b)
  local head_line, work_line = 1, 1
  if hunks[1] then
    head_line, work_line = M.change_lines(hunks[1])
  end
  align_change(tree, head_line, work_line)
  apply_width(tree)
  apply_height(tree)
  M.show_comments(tree)
  if tree._bsi_focus_diff then
    tree._bsi_focus_diff = nil
    if not M.focus_work(tree) then
      focus_tree(tree)
    end
    return
  end
  focus_tree(tree)
end

function M.show(tree, abs_path)
  if not tree or not abs_path or abs_path == "" or not valid_win(tree.winid) then
    if tree then
      tree._bsi_focus_diff = nil
    end
    return
  end
  tree._bsi_file = abs_path
  if not ensure(tree) then
    tree._bsi_focus_diff = nil
    return
  end
  clear_editor(tree)
  place(tree)
  tree._bsi_gen = (tree._bsi_gen or 0) + 1
  local gen = tree._bsi_gen
  local repo_root, info = branch_hit(tree, abs_path)
  local root = repo_root or find_git_root(abs_path, tree.root_path) or tree.root_path
  local rel = repo_rel(root, abs_path)
  if image_view.is_image(abs_path) then
    release_images(tree)
    tree._bsi_image = true
    show_image_diff(tree, gen, abs_path, root, rel)
    return
  end
  local review = tree._review
  if type(review) == "table" and review.head and review.head ~= "" and review.base and review.base ~= "" then
    local old_rel = rel
    local ren = review.rename
    if ren and ren[abs_path] and ren[abs_path] ~= "" then
      old_rel = ren[abs_path]
    end
    local left_label = review.head_label or "MR"
    local right_label = review.base_label or "BASE"
    local pending = 2
    local left_text, right_text = "", ""
    local function finish()
      pending = pending - 1
      if pending > 0 then
        return
      end
      present(tree, gen, rel, abs_path, left_text, right_text, left_label, right_label)
    end
    git_blob(root, review.head .. ":" .. rel, function(text)
      left_text = text or ""
      finish()
    end)
    git_blob(root, review.base .. ":" .. old_rel, function(text)
      right_text = text or ""
      finish()
    end)
    return
  end
  local base = info and info.base or nil
  local right_label = info and info.label or nil
  local ren = info and info.rename or nil
  if not base or base == "" then
    base = tree._branch_base
    right_label = tree._branch_label
    ren = tree._branch_rename
  end
  if type(base) == "string" and base ~= "" then
    local old_rel = rel
    if ren and ren[abs_path] and ren[abs_path] ~= "" then
      old_rel = ren[abs_path]
    end
    right_label = right_label or "BASE"
    local work = read_disk(abs_path) or ""
    git_blob(root, base .. ":" .. old_rel, function(text)
      present(tree, gen, rel, abs_path, work, text, "WORK", right_label)
    end)
    return
  end
  local work = read_disk(abs_path)
  git_blob(root, "HEAD:" .. rel, function(head)
    present(tree, gen, rel, abs_path, work or "", head, "WORK", "HEAD")
  end)
end

return M
