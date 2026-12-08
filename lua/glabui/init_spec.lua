local glab = require("glabui")
local gitlab = require("bsi.git.gitlab")
local config = require("bsi.config")

local function press(lhs)
  local maps = vim.api.nvim_buf_get_keymap(0, "n")
  for _, map in ipairs(maps) do
    if map.lhs == lhs and map.callback then
      map.callback()
      return
    end
  end
  error("missing map " .. lhs)
end

describe("glabui", function()
  local orig_request
  local orig_discover
  local orig_review
  local orig_draft
  local orig_cmd
  local orig_open
  local reviewed
  local paths

  local list_body
  local one_body
  local pipes_body
  local disc_body
  local jobs_9
  local jobs_8
  local posted

  before_each(function()
    reviewed = nil
    paths = {}
    posted = nil
    orig_request = gitlab.request
    orig_discover = glab.discover
    orig_review = glab.review
    orig_draft = glab.draft_summary
    orig_cmd = config.glabui_summary_cmd
    orig_open = require("bsi.system").open_url
    list_body = vim.json.encode({
      {
        iid = 42,
        title = "First change",
        author = { username = "ann" },
        source_branch = "feat",
        target_branch = "main",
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
        head_pipeline = { id = 3, status = "success", sha = "1234abcd5678" },
      },
    })
    one_body = vim.json.encode({
      iid = 42,
      title = "First change",
      author = { username = "ann" },
      source_branch = "feat",
      target_branch = "main",
      created_at = "2026-02-01T14:03:22.000Z",
      updated_at = "2026-02-02T09:10:00.000Z",
      description = "## Summary\n\nAdds the **widget**.",
      web_url = "https://gitlab.example.com/group/repo/-/merge_requests/42",
      reviewers = { { username = "cam" } },
    })
    pipes_body = vim.json.encode({
      {
        id = 9,
        status = "running",
        sha = "abcdef1234567890",
        ref = "feat",
        source = "push",
        created_at = "2026-03-03T08:15:00.000Z",
        duration = 64,
        user = { username = "lee" },
      },
      {
        id = 8,
        status = "failed",
        sha = "1111222233334444",
        ref = "refs/merge-requests/42/head",
        source = "merge_request_event",
        created_at = "2026-03-04T11:20:00.000Z",
      },
    })
    jobs_9 = vim.json.encode({
      { id = 11, name = "rspec", stage = "test", status = "running", duration = 4 },
    })
    jobs_8 = vim.json.encode({
      { id = 12, name = "lint", stage = "test", status = "failed", duration = 8, failure_reason = "script_failure" },
    })
    disc_body = vim.json.encode({
      {
        notes = {
          { system = true, body = "changed the description" },
          {
            system = false,
            body = "please fix",
            resolvable = true,
            resolved = false,
            author = { username = "ann" },
            created_at = "2026-02-01",
          },
        },
      },
    })
    glab.discover = function(cb)
      cb({
        root = "/tmp/glabui-test",
        host = "gitlab.example.com",
        project = "group/repo",
        token = "test-token-should-not-appear",
      })
    end
    gitlab.request = function(session, path, cb, opts)
      paths[#paths + 1] = path
      assert.equals("test-token-should-not-appear", session.token)
      if type(opts) == "table" and opts.method == "POST" then
        posted = { path = path, body = opts.body, method = "POST" }
        local sent = vim.json.decode(opts.body)
        cb(vim.json.encode({
          id = 99,
          body = sent.body,
          created_at = "2026-03-05T12:00:00.000Z",
          author = { username = "lee" },
        }))
        return
      end
      if type(opts) == "table" and opts.method == "PUT" then
        posted = { path = path, body = opts.body, method = "PUT" }
        local sent = vim.json.decode(opts.body)
        if path:find("/notes/", 1, true) then
          cb(vim.json.encode({
            id = 5,
            body = sent.body,
            created_at = "2026-02-01T15:04:00.000Z",
            author = { username = "ann" },
          }))
          return
        end
        cb(vim.json.encode({
          iid = 42,
          title = "First change",
          description = sent.description,
          author = { username = "ann" },
          source_branch = "feat",
          target_branch = "main",
        }))
        return
      end
      if path:find("/trace", 1, true) then
        cb("\27[32mcompiling sources\27[0m\nsee test-token-should-not-appear now\nerror: failed\n")
      elseif path:find("/jobs", 1, true) then
        if path:find("/pipelines/8/jobs", 1, true) then
          cb(jobs_8)
        else
          cb(jobs_9)
        end
      elseif path:find("/discussions", 1, true) then
        cb(disc_body)
      elseif path:find("/pipelines", 1, true) then
        cb(pipes_body)
      elseif path == "/user" then
        cb(vim.json.encode({ username = "ann" }))
      elseif path:find("/approvals", 1, true) then
        cb(vim.json.encode({
          approved_by = { { user = { username = "cam" } } },
          approvals_required = 1,
          approvals_left = 0,
        }))
      elseif path:find("?", 1, true) then
        cb(list_body)
      else
        cb(one_body)
      end
    end
    glab.review = function(ctx, mr)
      reviewed = { ctx = ctx, mr = mr }
    end
  end)

  after_each(function()
    glab.close()
    gitlab.request = orig_request
    glab.discover = orig_discover
    glab.review = orig_review
    glab.draft_summary = orig_draft
    config.glabui_summary_cmd = orig_cmd
    require("bsi.system").open_url = orig_open
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_valid(bufnr) then
        local name = vim.api.nvim_buf_get_name(bufnr)
        if name:find("glabui://", 1, true) then
          for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
            if #vim.api.nvim_list_wins() > 1 and vim.api.nvim_win_is_valid(win) then
              pcall(vim.api.nvim_win_close, win, true)
            end
          end
          if vim.api.nvim_buf_is_valid(bufnr) then
            vim.bo[bufnr].modified = false
            vim.bo[bufnr].bufhidden = "hide"
          end
          if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_get_current_buf() == bufnr then
            vim.cmd("enew!")
          end
          if vim.api.nvim_buf_is_valid(bufnr) then
            pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
          end
        end
      end
    end
  end)

  local function modal_text()
    local chunks = {}
    for _, target in ipairs(vim.api.nvim_list_wins()) do
      local bufnr = vim.api.nvim_win_get_buf(target)
      if vim.bo[bufnr].filetype == "glabui" then
        chunks[#chunks + 1] = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
      end
    end
    return table.concat(chunks, "\n")
  end

  local function modal_wins()
    local wins = {}
    for _, target in ipairs(vim.api.nvim_list_wins()) do
      local bufnr = vim.api.nvim_win_get_buf(target)
      if vim.bo[bufnr].filetype == "glabui" then
        wins[#wins + 1] = target
      end
    end
    return wins
  end

  it("opens merge requests in the sidebar and reviews the selected one", function()
    glab.open()
    local text = modal_text()
    assert.equals("glabui", vim.bo.filetype)
    assert.equals(2, #modal_wins())
    assert.is_truthy(text:find("!42", 1, true))
    assert.is_truthy(text:find("running 1", 1, true))
    assert.is_falsy(text:find("test-token-should-not-appear", 1, true))
    assert.is_truthy(paths[1]:find("group%2Frepo", 1, true))
    assert.is_truthy(paths[1]:find("state=opened", 1, true))
    press("j")
    local cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("!7", 1, true))
    assert.is_truthy(cursor:find("draft", 1, true))
    local floats = modal_wins()
    press("d")
    assert.equals(7, reviewed.mr.iid)
    assert.equals("/tmp/glabui-test", reviewed.ctx.root)
    assert.is_nil(reviewed.ctx.token)
    for _, target in ipairs(floats) do
      assert.is_false(vim.api.nvim_win_is_valid(target))
    end
  end)

  it("opens the selected merge request in the browser with o", function()
    local opened
    require("bsi.system").open_url = function(url)
      opened = url
    end
    glab.open()
    press("j")
    local before = #paths
    press("o")
    assert.are.equal("https://gitlab.example.com/group/repo/-/merge_requests/7", opened)
    assert.is_truthy(vim.api.nvim_get_current_line():find("!7", 1, true))
    assert.equals(before, #paths)
    press("l")
    press("o")
    assert.are.equal("https://gitlab.example.com/group/repo/-/merge_requests/42", opened)
    assert.equals("glabui", vim.bo.filetype)
  end)

  it("opens the merge request for the current branch", function()
    glab.discover = function(cb)
      cb({
        root = "/tmp/glabui-test",
        host = "gitlab.example.com",
        project = "group/repo",
        token = "test-token-should-not-appear",
        branch = "feat",
      })
    end
    glab.open()
    local text = modal_text()
    assert.is_truthy(text:find("please fix", 1, true))
    assert.is_truthy(text:find("First change", 1, true))
    assert.is_falsy(text:find("test-token-should-not-appear", 1, true))
    local cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("!42", 1, true))
    press("h")
    cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("!42", 1, true))
    assert.is_falsy(cursor:find("!7", 1, true))
  end)

  it("stays on the list when the current branch is only a target", function()
    glab.discover = function(cb)
      cb({
        root = "/tmp/glabui-test",
        host = "gitlab.example.com",
        project = "group/repo",
        token = "test-token-should-not-appear",
        branch = "main",
      })
    end
    glab.open()
    local cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("!42", 1, true))
    assert.is_falsy(modal_text():find("please fix", 1, true))
    press("j")
    cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("!7", 1, true))
  end)

  it("opens one merge request and lists jobs for the selected pipeline", function()
    glab.open()
    for _, target in ipairs(modal_wins()) do
      vim.api.nvim_win_set_height(target, math.max(24, vim.api.nvim_win_get_height(target)))
    end
    press("<CR>")
    local text = modal_text()
    assert.is_truthy(text:find("please fix", 1, true))
    assert.is_truthy(text:find("1 notes, 1 unresolved", 1, true))
    assert.is_truthy(text:find("2026-02-01 14:03", 1, true))
    assert.is_truthy(text:find("2026-02-02 09:10", 1, true))
    assert.is_truthy(text:find("@cam", 1, true))
    assert.is_truthy(text:find("approved", 1, true))
    assert.is_truthy(text:find("Summary", 1, true))
    assert.is_truthy(text:find("Adds the widget", 1, true))
    assert.is_truthy(text:find("#9", 1, true))
    assert.is_truthy(text:find("#8", 1, true))
    assert.is_truthy(text:find("branch", 1, true))
    assert.is_truthy(text:find("merge request", 1, true))
    assert.is_truthy(text:find("!42 head", 1, true))
    assert.is_truthy(text:find("2026-03-03 08:15", 1, true))
    assert.is_truthy(text:find("1m04s", 1, true))
    assert.is_truthy(text:find("lee", 1, true))
    assert.is_truthy(text:find("rspec", 1, true))
    assert.is_falsy(text:find("test-token-should-not-appear", 1, true))
    local saw_jobs = false
    for _, path in ipairs(paths) do
      if path:find("/pipelines/9/jobs", 1, true) and path:find("group%2Frepo", 1, true) then
        saw_jobs = true
      end
    end
    assert.is_true(saw_jobs)
    press("j")
    text = modal_text()
    assert.is_truthy(text:find("lint", 1, true))
    assert.is_truthy(text:find("script_failure", 1, true))
    local saw_next = false
    for _, path in ipairs(paths) do
      if path:find("/pipelines/8/jobs", 1, true) then
        saw_next = true
      end
    end
    assert.is_true(saw_next)
    local cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("#8", 1, true))
    press("d")
    assert.equals(42, reviewed.mr.iid)
    assert.equals("feat", reviewed.mr.source_branch)
    assert.equals("main", reviewed.mr.target_branch)
  end)

  local function press_ctrl_s()
    for _, lhs in ipairs({ "<C-s>", "<C-S>" }) do
      for _, mode in ipairs({ "n", "i" }) do
        for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, mode)) do
          if map.lhs == lhs and map.callback then
            map.callback()
            return
          end
        end
      end
    end
    error("missing map C-s")
  end

  it("posts a comment and shows it", function()
    glab.open()
    press("<CR>")
    press("c")
    assert.is_true(vim.bo.modifiable)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "ship it" })
    press_ctrl_s()
    local text = modal_text()
    assert.is_truthy(text:find("ship it", 1, true))
    assert.is_truthy(text:find("2026-03-05 12:00", 1, true))
    assert.is_falsy(text:find("test-token-should-not-appear", 1, true))
    local cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("2026-03-05", 1, true))
    assert.is_truthy(posted.path:find("/notes", 1, true))
    assert.is_truthy(posted.path:find("group%2Frepo", 1, true))
    assert.is_truthy(posted.body:find("ship it", 1, true))
  end)

  it("reads one comment at a time and edits your own", function()
    disc_body = vim.json.encode({
      {
        notes = {
          {
            id = 5,
            system = false,
            body = "paragraph 1 stays.\n\nparagraph 2 stays.\n\nparagraph 3 stays.\n\nparagraph 4 stays.\n\nparagraph 5 stays.\n\nparagraph 6 stays.\n\nparagraph 7 stays.\n\nparagraph 8 stays.\n\nparagraph 9 stays.\n\nparagraph 10 stays.\n\nparagraph 11 stays.\n\nparagraph 12 stays.",
            author = { username = "ann" },
            created_at = "2026-02-01T15:04:00.000Z",
            resolvable = true,
            resolved = false,
          },
          {
            id = 6,
            system = false,
            body = "second note",
            author = { username = "bob" },
            created_at = "2026-02-02T09:00:00.000Z",
          },
        },
      },
    })
    glab.open()
    press("<CR>")
    press("n")
    vim.api.nvim_win_set_height(0, 8)
    local text = modal_text()
    assert.is_truthy(text:find("paragraph 1", 1, true))
    assert.is_truthy(text:find("1/2", 1, true))
    assert.is_falsy(text:find("second note", 1, true))
    assert.is_falsy(text:find("pipelines", 1, true))
    local first = vim.api.nvim_win_get_cursor(0)[1]
    press("j")
    assert.is_true(vim.api.nvim_win_get_cursor(0)[1] > first)
    assert.is_truthy(modal_text():find("paragraph 1", 1, true))
    assert.is_falsy(modal_text():find("second note", 1, true))
    for _ = 1, 80 do
      press("j")
    end
    text = modal_text()
    assert.is_truthy(text:find("second note", 1, true))
    assert.is_falsy(text:find("paragraph 12", 1, true))
    press("e")
    assert.is_false(vim.bo.modifiable)
    assert.is_nil(posted)
    press("k")
    assert.is_truthy(modal_text():find("paragraph 1", 1, true))
    press("e")
    assert.is_true(vim.bo.modifiable)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, {})
    press_ctrl_s()
    assert.is_nil(posted)
    assert.is_true(vim.bo.modifiable)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "rewritten" })
    press_ctrl_s()
    assert.equals("PUT", posted.method)
    assert.is_truthy(posted.path:find("/notes/5", 1, true))
    assert.is_truthy(posted.path:find("group%2Frepo", 1, true))
    assert.equals("rewritten", vim.json.decode(posted.body).body)
    assert.is_truthy(modal_text():find("rewritten", 1, true))
    assert.is_falsy(modal_text():find("second note", 1, true))
    assert.is_false(vim.bo.modifiable)
  end)

  it("reads merge request comments", function()
    glab.open()
    press("<CR>")
    press("n")
    local cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("ann", 1, true))
    assert.is_truthy(cursor:find("unresolved", 1, true))
    assert.is_truthy(modal_text():find("please fix", 1, true))
    press("h")
    cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("!42", 1, true))
    assert.is_falsy(cursor:find("unresolved", 1, true))
  end)

  it("opens a job log and steps back to the job", function()
    glab.open()
    for _, target in ipairs(modal_wins()) do
      vim.api.nvim_win_set_height(target, math.max(24, vim.api.nvim_win_get_height(target)))
    end
    press("<CR>")
    press("l")
    local cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("rspec", 1, true))
    press("<CR>")
    local text = modal_text()
    assert.is_truthy(text:find("compiling sources", 1, true))
    assert.is_truthy(text:find("error: failed", 1, true))
    assert.is_truthy(text:find("****", 1, true))
    assert.is_falsy(text:find("test-token-should-not-appear", 1, true))
    assert.is_falsy(text:find("\27", 1, true))
    local saw_trace = false
    for _, path in ipairs(paths) do
      if path:find("/jobs/11/trace", 1, true) and path:find("group%2Frepo", 1, true) then
        saw_trace = true
      end
    end
    assert.is_true(saw_trace)
    press("h")
    cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("rspec", 1, true))
    press("h")
    cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("#9", 1, true))
  end)

  it("refreshes the modal from scratch", function()
    glab.open()
    for _, target in ipairs(modal_wins()) do
      vim.api.nvim_win_set_height(target, math.max(24, vim.api.nvim_win_get_height(target)))
    end
    press("<CR>")
    press("l")
    press("<CR>")
    assert.is_truthy(modal_text():find("compiling sources", 1, true))
    local old = modal_wins()
    assert.equals(2, #old)
    local before = #paths
    press("r")
    for _, target in ipairs(old) do
      assert.is_false(vim.api.nvim_win_is_valid(target))
    end
    assert.equals(2, #modal_wins())
    local text = modal_text()
    assert.is_truthy(text:find("!42", 1, true))
    assert.is_truthy(text:find("!7", 1, true))
    assert.is_falsy(text:find("compiling sources", 1, true))
    assert.is_falsy(text:find("please fix", 1, true))
    local cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("!42", 1, true))
    assert.is_true(#paths > before)
  end)

  it("applies the current branch rule on refresh", function()
    glab.discover = function(cb)
      cb({
        root = "/tmp/glabui-test",
        host = "gitlab.example.com",
        project = "group/repo",
        token = "test-token-should-not-appear",
        branch = "feat",
      })
    end
    glab.open()
    press("h")
    press("j")
    local cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("!7", 1, true))
    local old = modal_wins()
    press("r")
    for _, target in ipairs(old) do
      assert.is_false(vim.api.nvim_win_is_valid(target))
    end
    assert.is_truthy(modal_text():find("please fix", 1, true))
    cursor = vim.api.nvim_get_current_line()
    assert.is_truthy(cursor:find("!42", 1, true))
    assert.is_falsy(cursor:find("!7", 1, true))
  end)

  it("leaves a comment draft in place on refresh", function()
    glab.open()
    press("<CR>")
    press("c")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "keep this" })
    local old = modal_wins()
    press("r")
    for _, target in ipairs(old) do
      assert.is_true(vim.api.nvim_win_is_valid(target))
    end
    assert.is_true(vim.bo.modifiable)
    assert.equals("keep this", vim.api.nvim_buf_get_lines(0, 0, -1, false)[1])
  end)

  it("passes the merge request diff to the summary command", function()
    local range = require("bsi.git.range")
    local summary_mod = require("glabui.summary")
    local orig_resolve = range.resolve_mr
    local orig_diff = range.diff_text
    local orig_run = summary_mod.run
    range.resolve_mr = function(_, _, cb)
      cb({ base = "aaa", head = "bbb" })
    end
    range.diff_text = function(_, base, head, cb)
      assert.equals("aaa", base)
      assert.equals("bbb", head)
      cb("DIFF")
    end
    summary_mod.run = function(diff, cb)
      assert.equals("DIFF", diff)
      cb("SUM")
    end
    local got
    local ok, err = pcall(function()
      glab.draft_summary({ root = "/tmp/glabui-test" }, { iid = 42, source_branch = "feat", target_branch = "main" }, function(text)
        got = text
      end)
      assert.equals("SUM", got)
    end)
    range.resolve_mr = orig_resolve
    range.diff_text = orig_diff
    summary_mod.run = orig_run
    if not ok then
      error(err)
    end
  end)

  it("reviews a local summary before updating the merge request", function()
    config.glabui_summary_cmd = { "cat" }
    glab.draft_summary = function(_, _, cb)
      cb("Ships the widget.")
    end
    glab.open()
    press("s")
    assert.equals("glabui", vim.bo.filetype)
    local shown = modal_text()
    assert.is_truthy(shown:find("!42/summary.md", 1, true))
    assert.is_truthy(shown:find("!42/comment.md", 1, true))
    assert.is_falsy(shown:find("Ships the widget.", 1, true))
    assert.is_falsy(shown:find("test-token-should-not-appear", 1, true))
    glab.open_summary_buffer()
    assert.equals("markdown", vim.bo.filetype)
    assert.is_true(vim.bo.modifiable)
    assert.equals("Ships the widget.", table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"))
    press_ctrl_s()
    assert.is_nil(posted)
    assert.equals("diff", vim.bo.filetype)
    local review = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert.is_truthy(review:find("update !42", 1, true))
    assert.is_truthy(review:find("set description", 1, true))
    assert.is_truthy(review:find("Ships the widget.", 1, true))
    assert.is_falsy(review:find("test-token-should-not-appear", 1, true))
    assert.equals("acwrite", vim.bo.buftype)
    assert.is_truthy(vim.api.nvim_buf_get_name(0):find("/transaction", 1, true))
    vim.cmd("write")
    assert.equals("PUT", posted.method)
    assert.is_truthy(posted.path:find("/merge_requests/42", 1, true))
    assert.is_truthy(posted.path:find("group%2Frepo", 1, true))
    assert.is_falsy(posted.path:find("/notes", 1, true))
    assert.equals("Ships the widget.", vim.json.decode(posted.body).description)
    local draft = vim.fn.bufnr("glabui://mr/42/summary")
    assert.is_false(vim.bo[draft].modified)
  end)

  it("does not send a summary that matches the current description", function()
    config.glabui_summary_cmd = { "cat" }
    glab.draft_summary = function(_, _, cb)
      cb("## Summary\n\nAdds the **widget**.")
    end
    glab.open()
    press("s")
    press("e")
    press_ctrl_s()
    local review = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert.is_truthy(review:find("No changes", 1, true))
    press_ctrl_s()
    assert.is_nil(posted)
  end)

  it("refreshes the transaction when the local summary changes", function()
    config.glabui_summary_cmd = { "cat" }
    glab.draft_summary = function(_, _, cb)
      cb("Ships the widget.")
    end
    glab.open()
    press("s")
    press("e")
    press_ctrl_s()
    local draft = vim.fn.bufnr("glabui://mr/42/summary")
    vim.api.nvim_buf_set_lines(draft, 0, -1, false, { "Changed again" })
    press_ctrl_s()
    assert.is_nil(posted)
    local review = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert.is_truthy(review:find("Changed again", 1, true))
  end)

  it("focuses the summary file and the comment file", function()
    config.glabui_summary_cmd = { "cat" }
    glab.draft_summary = function(_, _, cb)
      cb(nil, "model missing", { "request failed", "model missing" })
    end
    glab.open()
    press("<CR>")
    press("k")
    assert.is_truthy(vim.api.nvim_get_current_line():find("!42/summary.md", 1, true))
    press("j")
    assert.is_truthy(vim.api.nvim_get_current_line():find("!42/comment.md", 1, true))
    press("k")
    assert.is_truthy(vim.api.nvim_get_current_line():find("!42/summary.md", 1, true))
    press("s")
    local line = vim.api.nvim_get_current_line()
    assert.is_truthy(line:find("!42/summary.md", 1, true))
    assert.is_truthy(line:find("model missing", 1, true))
    assert.is_falsy(line:find("request failed", 1, true))
    press("h")
    assert.is_truthy(vim.api.nvim_get_current_line():find("First change", 1, true))
  end)

  it("posts a comment from the comment file", function()
    glab.open()
    press("<CR>")
    press("k")
    press("j")
    press("l")
    assert.equals("markdown", vim.bo.filetype)
    assert.is_truthy(vim.api.nvim_buf_get_name(0):find("glabui://mr/42/comment", 1, true))
    vim.cmd("write")
    assert.is_nil(posted)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "ship the note" })
    vim.cmd("write")
    assert.equals("POST", posted.method)
    assert.is_truthy(posted.path:find("/notes", 1, true))
    assert.is_truthy(posted.path:find("group%2Frepo", 1, true))
    assert.equals("ship the note", vim.json.decode(posted.body).body)
    assert.is_falsy(vim.api.nvim_buf_get_name(0):find("test-token-should-not-appear", 1, true))
    assert.is_false(vim.bo.modified)
  end)

  it("keeps a failed summary on the file and generates again", function()
    config.glabui_summary_cmd = { "cat" }
    local calls = 0
    glab.draft_summary = function(_, _, cb)
      calls = calls + 1
      if calls == 1 then
        cb(nil, "model missing")
        return
      end
      cb("Ships the widget.")
    end
    glab.open()
    press("s")
    local shown = modal_text()
    assert.is_truthy(shown:find("!42/summary.md", 1, true))
    assert.is_truthy(shown:find("model missing", 1, true))
    assert.equals(-1, vim.fn.bufnr("glabui://mr/42/summary"))
    press("s")
    shown = modal_text()
    assert.is_falsy(shown:find("Ships the widget.", 1, true))
    assert.is_falsy(shown:find("model missing", 1, true))
    assert.equals("glabui", vim.bo.filetype)
    press("e")
    assert.equals("Ships the widget.", table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"))
  end)

  it("regenerates the summary file", function()
    config.glabui_summary_cmd = { "cat" }
    local calls = 0
    glab.draft_summary = function(_, _, cb)
      calls = calls + 1
      cb(calls == 1 and "First draft." or "Second draft.")
    end
    glab.open()
    press("s")
    press("S")
    local shown = modal_text()
    assert.is_truthy(shown:find("!42/summary.md", 1, true))
    assert.is_falsy(shown:find("Second draft.", 1, true))
    assert.is_falsy(shown:find("First draft.", 1, true))
    press("e")
    assert.equals("markdown", vim.bo.filetype)
    assert.equals("Second draft.", table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"))
  end)

  it("opens the current description when no summary command is set", function()
    config.glabui_summary_cmd = nil
    glab.open()
    press("s")
    assert.equals("glabui", vim.bo.filetype)
    local shown = modal_text()
    assert.is_truthy(shown:find("!42/summary.md", 1, true))
    assert.is_truthy(shown:find("widget", 1, true))
    press("e")
    assert.equals("markdown", vim.bo.filetype)
    local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert.is_truthy(text:find("Adds the **widget**.", 1, true))
    assert.is_nil(posted)
  end)

  it("leaves a comment draft in place when summarizing", function()
    config.glabui_summary_cmd = { "cat" }
    glab.draft_summary = function()
      error("summary should not start")
    end
    glab.open()
    press("<CR>")
    press("c")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "keep this" })
    press("s")
    assert.is_true(vim.bo.modifiable)
    assert.equals("keep this", vim.api.nvim_buf_get_lines(0, 0, -1, false)[1])
    assert.equals(-1, vim.fn.bufnr("glabui://mr/42/summary"))
  end)
end)
