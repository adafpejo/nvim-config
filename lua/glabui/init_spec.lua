local glab = require("glabui")
local gitlab = require("bsi.git.gitlab")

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
    list_body = vim.json.encode({
      {
        iid = 42,
        title = "First change",
        author = { username = "ann" },
        source_branch = "feat",
        target_branch = "main",
        head_pipeline = { id = 9, status = "running", sha = "abcdef1234567890" },
      },
      {
        iid = 7,
        title = "Second change",
        author = { username = "bob" },
        source_branch = "fix",
        target_branch = "main",
        draft = true,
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
        posted = { path = path, body = opts.body }
        local sent = vim.json.decode(opts.body)
        cb(vim.json.encode({
          id = 99,
          body = sent.body,
          created_at = "2026-03-05T12:00:00.000Z",
          author = { username = "lee" },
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
end)
