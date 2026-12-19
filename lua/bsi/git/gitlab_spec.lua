local gitlab = require("bsi.git.gitlab")

describe("bsi.git.gitlab", function()
  it("reads a GitLab project from ssh and https remotes", function()
    assert.same({
      host = "gitlab.example.com",
      path = "group/sub/repo",
    }, gitlab.project_from_remote("git@gitlab.example.com:group/sub/repo.git"))
    assert.same({
      host = "gitlab.example.com",
      path = "group/sub/repo",
    }, gitlab.project_from_remote("https://gitlab.example.com/group/sub/repo.git"))
    assert.is_nil(gitlab.project_from_remote("git@github.com:group/repo.git"))
    assert.is_nil(gitlab.project_from_remote("git@git.example.com:group/repo.git"))
    assert.is_truthy(gitlab.mr_list_path("group/sub/repo"):find("/projects/group%%2Fsub%%2Frepo/merge_requests", 1, false))
  end)

  it("parses open merge requests and counts in-flight pipelines", function()
    local body = vim.json.encode({
      {
        iid = 42,
        title = "Add thing",
        draft = true,
        author = { username = "ann" },
        source_branch = "feat",
        target_branch = "main",
        web_url = "https://gitlab.example.com/group/repo/-/merge_requests/42",
        head_pipeline = { id = 9, status = "running", sha = "abcdef1234567890" },
      },
      {
        iid = 7,
        title = "Fix thing",
        author = { username = "bob" },
        source_branch = "fix",
        target_branch = "main",
        head_pipeline = { id = 3, status = "success", sha = "1234abcd" },
      },
      {
        iid = 8,
        title = "Wait",
        author = { username = "cam" },
        source_branch = "wait",
        target_branch = "main",
        head_pipeline = { id = 4, status = "pending", sha = "zzzzzzzz" },
      },
    })
    local mrs = gitlab.parse_mrs(body)
    assert.equals(3, #mrs)
    assert.equals(42, mrs[1].iid)
    assert.is_true(mrs[1].draft)
    assert.equals("ann", mrs[1].author)
    assert.equals("running", mrs[1].pipeline.status)
    assert.equals("abcdef12", mrs[1].pipeline.sha)
    assert.equals("success", mrs[2].pipeline.status)
    assert.equals(2, gitlab.running_count(mrs))
    local mr = gitlab.parse_mr(vim.json.encode({
      iid = 42,
      title = "Add thing",
      description = "Hello",
      created_at = "2026-02-01T14:03:22.000Z",
      updated_at = "2026-02-02T09:10:00.000Z",
      author = { username = "ann" },
      source_branch = "feat",
      target_branch = "main",
      reviewers = { { username = "cam" }, { username = "ann" } },
    }))
    assert.equals("Hello", mr.description)
    assert.equals("2026-02-01T14:03:22.000Z", mr.created_at)
    assert.equals("2026-02-02T09:10:00.000Z", mr.updated_at)
    assert.equals("cam", mr.reviewers[1])
    assert.equals("ann", mr.reviewers[2])
    local approvals = gitlab.parse_approvals(vim.json.encode({
      approvals_required = 1,
      approvals_left = 0,
      approved_by = { { user = { username = "cam" } } },
    }))
    assert.equals("cam", approvals.approved[1])
    assert.equals(0, approvals.left)
    assert.equals(1, approvals.required)
    assert.is_truthy(gitlab.approvals_path("group/sub/repo", 42):find("/merge_requests/42/approvals", 1, true))
    local bad, err = gitlab.parse_mrs('{"message":"401 Unauthorized"}')
    assert.is_nil(bad)
    assert.equals("401 Unauthorized", err)
  end)

  it("summarizes discussions and pipelines", function()
    local discussions = {
      {
        notes = {
          { system = true, body = "changed the description", created_at = "2026-01-04" },
          {
            system = false,
            body = "please fix",
            resolvable = true,
            resolved = false,
            author = { username = "ann" },
            created_at = "2026-01-02",
          },
          {
            system = false,
            body = "done",
            resolvable = true,
            resolved = true,
            author = { username = "bob" },
            created_at = "2026-01-03",
          },
        },
      },
      {
        notes = {
          {
            system = false,
            id = 11,
            body = "lgtm",
            resolvable = false,
            author = { username = "cam" },
            created_at = "2026-01-01",
          },
        },
      },
    }
    local summary = gitlab.summarize_discussions(vim.json.encode(discussions))
    assert.equals(3, summary.notes)
    assert.equals(1, summary.unresolved)
    assert.equals("bob", summary.snippets[1].author)
    assert.equals("done", summary.snippets[1].text)
    assert.equals("please fix", summary.snippets[2].text)
    assert.is_false(summary.truncated)
    assert.equals(3, #summary.items)
    assert.equals("cam", summary.items[1].author)
    assert.equals(11, summary.items[1].id)
    assert.equals("lgtm", summary.items[1].text)
    assert.equals("ann", summary.items[2].author)
    assert.equals("please fix", summary.items[2].text)
    assert.is_true(summary.items[2].resolvable)
    assert.is_false(summary.items[2].resolved)
    assert.equals("bob", summary.items[3].author)
    assert.equals("done", summary.items[3].text)

    local page = {}
    for i = 1, 100 do
      page[i] = { notes = { { system = false, body = "n" .. i, created_at = "2026-01-01" } } }
    end
    local full = gitlab.summarize_discussions(vim.json.encode(page))
    assert.equals(100, full.notes)
    assert.is_true(full.truncated)
    assert.equals(5, #full.snippets)
    assert.equals(100, #full.items)

    local pipes = gitlab.parse_pipelines(vim.json.encode({
      {
        id = 9,
        status = "failed",
        sha = "abcdef1234567890",
        ref = "feat",
        source = "push",
        created_at = "2026-03-03T08:15:00.000Z",
        updated_at = "2026-03-03T08:20:00.000Z",
        duration = 64,
        user = { username = "lee" },
        coverage = "81.50",
        name = "check",
      },
      {
        id = 8,
        status = "success",
        sha = "1111222233334444",
        ref = "refs/merge-requests/42/merge",
        source = "merge_request_event",
      },
      {
        id = 7,
        status = "running",
        sha = "aaaaaaaabbbbbbbb",
        ref = "feat",
        source = "merge_request_event",
      },
      {
        id = 6,
        status = "pending",
        sha = "bbbbbbbbcccccccc",
        ref = "refs/merge-requests/42/train",
        source = "merge_request_event",
      },
    }))
    assert.equals(9, pipes[1].id)
    assert.equals("failed", pipes[1].status)
    assert.equals("abcdef12", pipes[1].sha)
    assert.equals("branch", pipes[1].kind)
    assert.equals("feat", pipes[1].ref)
    assert.equals("lee", pipes[1].user)
    assert.equals(64, pipes[1].duration)
    assert.equals("81.50", pipes[1].coverage)
    assert.equals("check", pipes[1].name)
    assert.equals("2026-03-03T08:15:00.000Z", pipes[1].created_at)
    assert.equals("merged results", pipes[2].kind)
    assert.equals("merge request", pipes[3].kind)
    assert.equals("merge train", pipes[4].kind)

    local note = gitlab.parse_note(vim.json.encode({
      id = 99,
      body = "ship it",
      created_at = "2026-03-05T12:00:00.000Z",
      author = { username = "lee" },
    }))
    assert.equals("ship it", note.text)
    assert.equals("lee", note.author)
    assert.equals("2026-03-05T12:00:00.000Z", note.at)
    local notes_path = gitlab.notes_path("group/sub/repo", 42)
    assert.is_truthy(notes_path:find("/merge_requests/42/notes", 1, true))
    assert.is_falsy(notes_path:find("?", 1, true))

    local jobs_path = gitlab.jobs_path("group/sub/repo", 9)
    assert.is_truthy(jobs_path:find("/projects/group%%2Fsub%%2Frepo/pipelines/9/jobs", 1, false))
    local jobs = gitlab.parse_jobs(vim.json.encode({
      {
        id = 3,
        name = "rspec",
        stage = "test",
        status = "failed",
        duration = 12.5,
        failure_reason = "script_failure",
      },
      { id = 1, name = "compile", stage = "build", status = "success", duration = 3 },
    }))
    assert.equals(1, jobs[1].id)
    assert.equals("compile", jobs[1].name)
    assert.equals("build", jobs[1].stage)
    assert.equals(3, jobs[2].id)
    assert.equals("rspec", jobs[2].name)
    assert.equals("script_failure", jobs[2].failure_reason)
    assert.equals(12.5, jobs[2].duration)
    assert.is_false(jobs.truncated)

    local job_page = {}
    for i = 1, 100 do
      job_page[i] = { id = i, name = "job" .. i, stage = "test", status = "success" }
    end
    local job_full = gitlab.parse_jobs(vim.json.encode(job_page))
    assert.equals(100, #job_full)
    assert.is_true(job_full.truncated)

    local trace_path = gitlab.job_trace_path("group/sub/repo", 11)
    assert.is_truthy(trace_path:find("/projects/group%%2Fsub%%2Frepo/jobs/11/trace", 1, false))
    local trace = gitlab.trace_lines("\27[31mboom\27[0m\rok\nkept\n", nil)
    assert.equals("ok", trace.lines[1].text)
    assert.equals("kept", trace.lines[2].text)
    assert.equals("", trace.lines[1].time)
    assert.is_false(trace.truncated)
    local secret = gitlab.trace_lines("see secret now\n", "secret")
    assert.equals("see **** now", secret.lines[1].text)
    local long = {}
    for i = 1, 405 do
      long[i] = "L" .. i
    end
    local tailed = gitlab.trace_lines(table.concat(long, "\n"))
    assert.equals(400, #tailed.lines)
    assert.is_true(tailed.truncated)
    assert.equals("L6", tailed.lines[1].text)
    assert.equals("L405", tailed.lines[400].text)
  end)

  it("colors a job trace as timed sections", function()
    local raw = table.concat({
      "2024-05-14T11:19:20.000000Z 00O Running with gitlab-runner",
      "2024-05-14T11:19:21.000000Z 00O \27[0Ksection_start:1715678361:get_sources[collapsed=true]\r\27[0KGetting source from Git repository",
      "2024-05-14T11:19:22.000000Z 00O Fetching changes",
      "2024-05-14T11:19:22.500000Z 00O+ with depth 20",
      "2024-05-14T11:19:23.000000Z 01E fatal: no repo",
      "2024-05-14T11:19:24.000000Z 00O \27[0Ksection_end:1715678364:get_sources\r\27[0K",
      "2024-05-14T11:19:25.000000Z 00O section_start:1715678365:step_script\rRunning script",
      "2024-05-14T11:19:26.000000Z 00O \27[0Ksection_start:1715678366:nested_step\r\27[0KNested",
      "2024-05-14T11:19:27.000000Z 00O inside",
      "2024-05-14T11:19:28.000000Z 00O section_end:1715678368:nested_step\r",
      "2024-05-14T11:19:29.000000Z 00O+ \r100%",
      "2024-05-14T11:19:30.000000Z 00O see SECRET now",
    }, "\n")
    local trace = gitlab.trace_lines(raw, "SECRET")
    assert.equals("Running with gitlab-runner", trace.lines[1].text)
    assert.equals("05-14 11:19:20", trace.lines[1].time)
    assert.equals("O", trace.lines[1].stream)
    assert.equals(0, trace.lines[1].block)
    assert.equals("Getting source from Git repository", trace.lines[2].text)
    assert.equals("header", trace.lines[2].kind)
    assert.equals("get_sources", trace.lines[2].section)
    assert.equals(1, trace.lines[2].block)
    assert.equals(1, trace.lines[2].depth)
    assert.equals("05-14 11:19:21", trace.lines[2].time)
    assert.equals("Fetching changes with depth 20", trace.lines[3].text)
    assert.equals("05-14 11:19:22", trace.lines[3].time)
    assert.equals(1, trace.lines[3].block)
    assert.equals("fatal: no repo", trace.lines[4].text)
    assert.equals("E", trace.lines[4].stream)
    assert.equals("Running script", trace.lines[5].text)
    assert.equals("header", trace.lines[5].kind)
    assert.equals(2, trace.lines[5].block)
    assert.equals("Nested", trace.lines[6].text)
    assert.equals(2, trace.lines[6].depth)
    assert.equals(2, trace.lines[6].block)
    assert.equals("inside", trace.lines[7].text)
    assert.equals(2, trace.lines[7].depth)
    assert.equals("100%", trace.lines[8].text)
    assert.equals("05-14 11:19:29", trace.lines[8].time)
    assert.equals("see **** now", trace.lines[9].text)
    assert.is_nil(trace.lines[10])
    local plain = gitlab.trace_lines(table.concat({
      "\27[0Ksection_start:1560896352:my_first_section\r\27[0KHeader of the 1st collapsible section",
      "this line should be hidden when collapsed",
      "\27[0Ksection_end:1560896353:my_first_section\r\27[0K",
    }, "\n"))
    assert.equals("Header of the 1st collapsible section", plain.lines[1].text)
    assert.equals("header", plain.lines[1].kind)
    assert.equals("", plain.lines[1].time)
    assert.equals("this line should be hidden when collapsed", plain.lines[2].text)
    assert.equals(1, plain.lines[2].block)
    assert.is_nil(plain.lines[3])
  end)

  it("marks a shell command and the lines it prints", function()
    local raw = table.concat({
      "2024-05-14T11:19:20.000000Z 00O \27[32;1m$ echo hello\27[0m",
      "2024-05-14T11:19:21.000000Z 00O hello",
      "2024-05-14T11:19:22.000000Z 01E warn",
      "2024-05-14T11:19:23.000000Z 00O \27[0Ksection_start:1715678363:cleanup_file_variables\r\27[0KCleaning up file based variables",
      "2024-05-14T11:19:24.000000Z 00O done",
      "2024-05-14T11:19:25.000000Z 00O \27[0Ksection_start:1715678365:section_script_step_0\r\27[0K\27[32;1m$ make test\27[0m",
      "2024-05-14T11:19:26.000000Z 00O ok pkg",
      "2024-05-14T11:19:27.000000Z 00O \27[0Ksection_end:1715678367:section_script_step_0\r\27[0K",
      "2024-05-14T11:19:28.000000Z 00O Job succeeded",
    }, "\n")
    local trace = gitlab.trace_lines(raw)
    assert.equals("$ echo hello", trace.lines[1].text)
    assert.equals("command", trace.lines[1].role)
    assert.equals("hello", trace.lines[2].text)
    assert.equals("output", trace.lines[2].role)
    assert.equals("warn", trace.lines[3].text)
    assert.equals("output", trace.lines[3].role)
    assert.equals("E", trace.lines[3].stream)
    assert.equals("Cleaning up file based variables", trace.lines[4].text)
    assert.equals("", trace.lines[4].role)
    assert.equals("done", trace.lines[5].text)
    assert.equals("", trace.lines[5].role)
    assert.equals("$ make test", trace.lines[6].text)
    assert.equals("command", trace.lines[6].role)
    assert.equals("header", trace.lines[6].kind)
    assert.equals("ok pkg", trace.lines[7].text)
    assert.equals("output", trace.lines[7].role)
    assert.equals("Job succeeded", trace.lines[8].text)
    assert.equals("", trace.lines[8].role)
  end)

  it("parses issues, diff refs, and a line discussion", function()
    assert.is_truthy(gitlab.issues_path("group/sub/repo"):find("/issues?state=opened", 1, true))
    assert.is_truthy(gitlab.project_pipelines_path("group/sub/repo"):find("/pipelines?per_page=20", 1, true))
    local issues = gitlab.parse_issues(vim.json.encode({
      {
        iid = 3,
        title = "Broken build",
        description = "See the log",
        updated_at = "2026-04-01T00:00:00.000Z",
        web_url = "https://gitlab.example.com/group/repo/-/issues/3",
        author = { username = "ann" },
      },
    }))
    assert.equals(3, issues[1].iid)
    assert.equals("Broken build", issues[1].title)
    assert.equals("ann", issues[1].author)
    assert.equals("See the log", issues[1].description)
    assert.is_truthy(gitlab.issue_path("group/sub/repo", 3):find("/issues/3", 1, true))
    local issue = gitlab.parse_issue(vim.json.encode({
      iid = 3,
      title = "Broken build",
      description = "See the log",
      updated_at = "2026-04-01T00:00:00.000Z",
      web_url = "https://gitlab.example.com/group/repo/-/issues/3",
      author = { username = "ann" },
    }))
    assert.equals(3, issue.iid)
    assert.equals("Broken build", issue.title)
    assert.equals("ann", issue.author)
    assert.equals("See the log", issue.description)
    local mr = gitlab.parse_mr(vim.json.encode({
      iid = 42,
      title = "Add thing",
      diff_refs = {
        base_sha = "aaa",
        start_sha = "bbb",
        head_sha = "ccc",
      },
    }))
    assert.equals("aaa", mr.diff_refs.base_sha)
    assert.equals("bbb", mr.diff_refs.start_sha)
    assert.equals("ccc", mr.diff_refs.head_sha)
    local labeled = gitlab.parse_mr(vim.json.encode({
      iid = 42,
      title = "Add thing",
      labels = { "bug" },
      assignees = { { id = 3, username = "ann" } },
      milestone = { id = 9, title = "v1" },
    }))
    assert.equals("bug", labeled.labels[1])
    assert.equals(3, labeled.assignee_ids[1])
    assert.equals("v1", labeled.milestone)
    assert.equals(9, labeled.milestone_id)
    assert.equals("bug", gitlab.parse_labels(vim.json.encode({ { name = "bug" } }))[1].name)
    assert.equals(3, gitlab.parse_members(vim.json.encode({ { id = 3, username = "ann" } }))[1].id)
    local summary = gitlab.summarize_discussions(vim.json.encode({
      {
        notes = {
          {
            id = 5,
            system = false,
            body = "here",
            author = { username = "ann" },
            created_at = "2026-04-02",
            position = {
              old_path = "a.lua",
              new_path = "a.lua",
              old_line = nil,
              new_line = 12,
            },
          },
        },
      },
    }))
    assert.equals("a.lua", summary.items[1].position.new_path)
    assert.equals(12, summary.items[1].position.new_line)
    assert.is_nil(summary.items[1].position.old_line)
    local body = gitlab.discussion_body("look", {
      base_sha = "aaa",
      start_sha = "bbb",
      head_sha = "ccc",
      new_path = "a.lua",
      new_line = 12,
    })
    local sent = vim.json.decode(body)
    assert.equals("look", sent.body)
    assert.equals("text", sent.position.position_type)
    assert.equals(12, sent.position.new_line)
    assert.equals("a.lua", sent.position.old_path)
    assert.is_nil(gitlab.discussion_body("  ", {
      base_sha = "a",
      start_sha = "b",
      head_sha = "c",
      new_line = 1,
      new_path = "a",
    }))
    local posted = gitlab.parse_discussion(vim.json.encode({
      id = "disc",
      notes = {
        { id = 8, body = "look", created_at = "2026-04-02", author = { username = "ann" } },
      },
    }))
    assert.equals("look", posted.text)
    assert.equals("ann", posted.author)
  end)
end)
