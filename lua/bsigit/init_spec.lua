local git = require("bsigit")
local gitlab = require("bsi.git.gitlab")
local glab = require("glabui")
local tree_mod = require("bsi.ui.tree")

local function press(lhs)
  local names = { lhs }
  local ctrl = lhs:match("^<[Cc]%-(.+)>$")
  if ctrl then
    names[#names + 1] = "<C-" .. ctrl:upper() .. ">"
  end
  local maps = vim.api.nvim_buf_get_keymap(0, "n")
  for _, map in ipairs(maps) do
    if map.callback then
      for _, name in ipairs(names) do
        if map.lhs == name then
          map.callback()
          return
        end
      end
    end
  end
  error("missing map " .. lhs)
end

local function tree_text()
  local inst = tree_mod.the_tree
  if not inst or not inst.bufnr or not vim.api.nvim_buf_is_valid(inst.bufnr) then
    return ""
  end
  return table.concat(vim.api.nvim_buf_get_lines(inst.bufnr, 0, -1, false), "\n")
end

local function all_text()
  local chunks = {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
      local ok, lines = pcall(vim.api.nvim_buf_get_lines, bufnr, 0, -1, false)
      if ok then
        chunks[#chunks + 1] = table.concat(lines, "\n")
      end
    end
  end
  return table.concat(chunks, "\n")
end

describe("bsigit", function()
  local orig_request
  local orig_discover
  local orig_review
  local discovers
  local puts
  local reviewed
  local list_body
  local one_body

  before_each(function()
    discovers = 0
    puts = {}
    reviewed = nil
    orig_request = gitlab.request
    orig_discover = gitlab.discover
    orig_review = glab.review
    list_body = vim.json.encode({
      {
        iid = 42,
        title = "First change",
        author = { username = "ann" },
        source_branch = "feat",
        target_branch = "main",
        description = "See the log",
        web_url = "https://gitlab.example.com/group/repo/-/merge_requests/42",
        head_pipeline = { id = 9, status = "running", sha = "abcdef1234567890" },
      },
      {
        iid = 7,
        title = "Second change",
        author = { username = "bob" },
        source_branch = "fix",
        target_branch = "main",
        draft = true,
        web_url = "https://gitlab.example.com/group/repo/-/merge_requests/7",
      },
    })
    one_body = vim.json.encode({
      iid = 42,
      title = "First change",
      author = { username = "ann" },
      source_branch = "feat",
      target_branch = "main",
      description = "See the log",
      web_url = "https://gitlab.example.com/group/repo/-/merge_requests/42",
    })
    gitlab.discover = function(cb)
      discovers = discovers + 1
      cb({
        root = "/tmp/bsigit-test",
        host = "gitlab.example.com",
        project = "group/repo",
        token = "test-token-should-not-appear",
        branch = "feat",
      })
    end
    gitlab.request = function(session, path, cb, opts)
      assert.equals("test-token-should-not-appear", session.token)
      if type(opts) == "table" and opts.method == "PUT" then
        puts[#puts + 1] = { path = path, body = opts.body }
        local sent = vim.json.decode(opts.body)
        cb(vim.json.encode({
          iid = 42,
          title = sent.title,
          description = sent.description,
          target_branch = sent.target_branch or "main",
          author = { username = "ann" },
          source_branch = "feat",
        }))
        return
      end
      if path:find("?", 1, true) then
        cb(list_body)
      else
        cb(one_body)
      end
    end
    glab.review = function(ctx, mr, hooks)
      reviewed = { ctx = ctx, mr = mr, hooks = hooks }
    end
  end)

  after_each(function()
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_valid(bufnr) then
        local name = vim.api.nvim_buf_get_name(bufnr)
        if name:find("bsigit://", 1, true) then
          vim.bo[bufnr].modified = false
          pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
        end
      end
    end
    git.close()
    gitlab.request = orig_request
    gitlab.discover = orig_discover
    glab.review = orig_review
  end)

  it("lists merge requests in the tree and the diff pane", function()
    git.open()
    local inst = tree_mod.the_tree
    assert.is_true(inst._bsigit)
    assert.is_nil(inst._review)
    assert.equals("Tree", vim.bo[inst.bufnr].filetype)
    assert.is_truthy(vim.wo[inst.winid].winbar:find("BsiGit", 1, true))
    assert.is_truthy(tree_text():find("!42", 1, true))
    assert.is_truthy(tree_text():find("First change", 1, true))
    local pane = vim.api.nvim_win_get_buf(inst._bsi_a)
    local pane_text = table.concat(vim.api.nvim_buf_get_lines(pane, 0, -1, false), "\n")
    assert.is_truthy(vim.wo[inst._bsi_a].winbar:find("BsiGit", 1, true))
    assert.is_truthy(pane_text:find("First change", 1, true))
    assert.is_falsy(all_text():find("test-token-should-not-appear", 1, true))
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      assert.equals("", vim.api.nvim_win_get_config(win).relative)
      assert.not_equals("glabui", vim.bo[vim.api.nvim_win_get_buf(win)].filetype)
    end
    local seen = discovers
    git.open()
    assert.equals(seen, discovers)
    press("j")
    assert.is_truthy(vim.api.nvim_get_current_line():find("!7", 1, true))
    press("r")
    assert.equals(seen + 1, discovers)
    assert.is_truthy(vim.api.nvim_get_current_line():find("!42", 1, true))
    press("d")
    assert.equals(42, reviewed.mr.iid)
    assert.equals("test-token-should-not-appear", reviewed.ctx.token)
    assert.equals("function", type(reviewed.hooks.on_close))
    reviewed.hooks.on_close()
    assert.is_true(tree_mod.the_tree._bsigit)
    assert.is_nil(tree_mod.the_tree._review)
    assert.is_truthy(tree_text():find("!42", 1, true))
  end)

  it("edits merge request fields from a menu and skips an empty title", function()
    git.open()
    press("e")
    assert.equals("nofile", vim.bo.buftype)
    assert.is_false(vim.bo.modifiable)
    local form = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert.is_truthy(form:find("> Title", 1, true))
    assert.is_truthy(form:find("First change", 1, true))
    assert.is_truthy(form:find("Target Branch", 1, true))
    assert.is_truthy(form:find("Labels", 1, true))
    assert.is_falsy(form:find("title:", 1, true))
    local orig_input = vim.ui.input
    vim.ui.input = function(_, cb)
      cb("")
    end
    press("<CR>")
    assert.equals(0, #puts)
    assert.is_truthy(vim.api.nvim_get_current_line():find("First change", 1, true))
    vim.ui.input = function(_, cb)
      cb("Renamed")
    end
    press("<CR>")
    assert.is_truthy(vim.api.nvim_get_current_line():find("Renamed", 1, true))
    press("j")
    press("<CR>")
    press("j")
    press("<CR>")
    assert.equals(0, #puts)
    assert.is_truthy(vim.api.nvim_get_current_line():find("Draft", 1, true))
    for _ = 1, 8 do
      if vim.api.nvim_get_current_line():find("> Description", 1, true) then
        break
      end
      press("j")
    end
    press("<CR>")
    assert.equals("acwrite", vim.bo.buftype)
    assert.is_truthy(vim.api.nvim_buf_get_name(0):find("/description", 1, true))
    assert.equals("See the log", vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    press("q")
    assert.equals(0, #puts)
    assert.equals("nofile", vim.bo.buftype)
    press("<C-s>")
    vim.ui.input = orig_input
    assert.equals(1, #puts)
    local sent = vim.json.decode(puts[1].body)
    assert.equals("Draft: Renamed", sent.title)
    assert.equals("See the log", sent.description)
    assert.equals("main", sent.target_branch)
    assert.equals("", sent.labels)
    assert.is_truthy(puts[1].path:find("/merge_requests/42", 1, true))
    assert.is_falsy(puts[1].body:find("test-token-should-not-appear", 1, true))
    assert.is_falsy(all_text():find("test-token-should-not-appear", 1, true))
    assert.is_truthy(tree_text():find("Draft: Renamed", 1, true))
  end)
end)
