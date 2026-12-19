local view = require("glabui.view")

local function groups_on(pane, line)
  local out = {}
  for _, hl in ipairs(pane.highlights) do
    if hl.line == line then
      out[hl.group] = true
    end
  end
  return out
end

local function line_with(pane, text)
  for i, line in ipairs(pane.lines) do
    if line:find(text, 1, true) then
      return i, line
    end
  end
end

describe("glabui.view", function()
  local state

  before_each(function()
    state = {
      host = "gitlab.example.com",
      project = "group/repo",
      focus = "side",
      selected = 1,
      running = 1,
      mrs = {
        {
          iid = 42,
          title = "First change",
          author = "ann",
          source_branch = "feat",
          target_branch = "main",
          pipeline = { status = "running", sha = "abcdef12" },
        },
        {
          iid = 7,
          title = "Second change",
          author = "bob",
          source_branch = "wip",
          target_branch = "main",
          draft = true,
          pipeline = { status = "success", sha = "1234abcd" },
        },
      },
      detail = {
        iid = 42,
        pipe_at = 1,
        mr = {
          iid = 42,
          title = "First change",
          author = "ann",
          source_branch = "feat",
          target_branch = "main",
          description = "## Summary\n\nFix the parser.\n- one\n",
          created_at = "2026-02-01T14:03:22Z",
          updated_at = "2026-02-02T09:10:00Z",
          reviewers = { "cam" },
        },
        pipelines = {
          {
            id = 9,
            status = "running",
            sha = "abcdef12",
            ref = "feat",
            kind = "branch",
            created_at = "2026-03-03T08:15:00Z",
            duration = 64,
            user = "lee",
            coverage = "81.50",
            name = "check",
          },
          {
            id = 8,
            status = "failed",
            sha = "11112222",
            ref = "refs/merge-requests/42/merge",
            kind = "merged results",
            created_at = "2026-03-04T11:20:00Z",
          },
        },
        approved = { "cam" },
        comments = {
          notes = 3,
          unresolved = 1,
          snippets = { { author = "ann", text = "please fix" } },
          items = {
            {
              author = "ann",
              at = "2026-02-01T15:04:00Z",
              text = "please **fix** the edge",
              resolvable = true,
              resolved = false,
            },
          },
        },
        draft = "Ship the parser.",
        jobs_for = 9,
        jobs = {
          { id = 1, name = "rspec", stage = "test", status = "running", duration = 4 },
          {
            id = 2,
            name = "lint",
            stage = "test",
            status = "failed",
            failure_reason = "script_failure",
          },
        },
      },
    }
  end)

  it("lists merge requests in the sidebar and jobs in the content", function()
    local built = view.build(state, 40, 30, 80, 80)
    local side_text = table.concat(built.side.lines, "\n")
    local body_text = table.concat(built.content.lines, "\n")
    assert.is_truthy(side_text:find("gitlab.example.com", 1, true))
    assert.is_truthy(side_text:find("running 1", 1, true))
    assert.is_truthy(side_text:find("d review", 1, true))
    local cursor = built.side.lines[built.side.cursor]
    assert.is_truthy(cursor:find("!42", 1, true))
    assert.is_truthy(cursor:find("First change", 1, true))
    assert.is_true(groups_on(built.side, built.side.cursor - 1).GlabUISelect)
    assert.is_true(groups_on(built.side, built.side.cursor - 1).GlabUIRun)
    local draft_at = line_with(built.side, "draft")
    assert.is_true(groups_on(built.side, draft_at - 1).GlabUIDim)
    assert.is_truthy(body_text:find("2026-02-01 14:03", 1, true))
    assert.is_truthy(body_text:find("2026-02-02 09:10", 1, true))
    assert.is_truthy(body_text:find("@cam", 1, true))
    assert.is_truthy(body_text:find("approved", 1, true))
    assert.is_truthy(body_text:find("Fix the parser", 1, true))
    assert.is_truthy(body_text:find("• one", 1, true))
    local section_at = line_with(built.content, "summary")
    assert.is_true(groups_on(built.content, section_at - 1).GlabUIHeader)
    local file_at = line_with(built.content, "!42/summary.md")
    assert.equals("  !42/summary.md", built.content.lines[file_at])
    assert.is_true(groups_on(built.content, file_at - 1).GlabUIHeader)
    local comment_at = line_with(built.content, "!42/comment.md")
    assert.equals("  !42/comment.md", built.content.lines[comment_at])
    assert.is_falsy(body_text:find("Ship the parser.", 1, true))
    local summary_at = line_with(built.content, "Summary")
    assert.is_true(groups_on(built.content, summary_at - 1).GlabUIHeader)
    local reviewer_at = line_with(built.content, "@cam")
    assert.is_true(groups_on(built.content, reviewer_at - 1).GlabUIOk)
    assert.is_truthy(body_text:find("3 notes, 1 unresolved", 1, true))
    assert.is_truthy(body_text:find("please fix", 1, true))
    local note_at = line_with(built.content, "• ann")
    assert.is_true(groups_on(built.content, note_at - 1).GlabUINote)
    assert.is_true(groups_on(built.content, note_at - 1).GlabUIHeader)
    local note_body = line_with(built.content, "please fix")
    assert.is_true(groups_on(built.content, note_body - 1).GlabUINote)
    assert.is_truthy(built.content.lines[note_body]:find("^    ", 1))
    assert.is_truthy(body_text:find("branch", 1, true))
    assert.is_truthy(body_text:find("merged results", 1, true))
    assert.is_truthy(body_text:find("!42 merge", 1, true))
    assert.is_truthy(body_text:find("2026-03-03 08:15", 1, true))
    assert.is_truthy(body_text:find("1m04s", 1, true))
    assert.is_truthy(body_text:find("lee", 1, true))
    assert.is_truthy(body_text:find("81.50%", 1, true))
    assert.is_truthy(body_text:find("check", 1, true))
    assert.is_truthy(body_text:find("rspec", 1, true))
    assert.is_truthy(body_text:find("script_failure", 1, true))
    local failed_at = line_with(built.content, "#8")
    assert.is_true(groups_on(built.content, failed_at - 1).GlabUIFail)
    assert.is_truthy(built.content.lines[built.content.cursor]:find("#9", 1, true))

    state.focus = "body"
    state.detail.pipe_at = 2
    state.detail.jobs_for = 8
    state.detail.jobs = {
      { id = 4, name = "package", stage = "build", status = "failed", failure_reason = "script_failure" },
    }
    local detail = view.build(state, 40, 30, 80, 80)
    state.focus = "body"
    state.detail.section = "notes"
    state.detail.note_at = 1
    state.detail.comments.items = {
      {
        id = 5,
        author = "ann",
        at = "2026-02-01T15:04:00Z",
        text = "please **fix** the edge",
        resolvable = true,
        resolved = false,
      },
      {
        id = 6,
        author = "bob",
        at = "2026-02-02T09:00:00Z",
        text = "second note",
      },
    }
    local notes = view.build(state, 40, 30, 80, 40)
    local note_text = table.concat(notes.content.lines, "\n")
    assert.is_truthy(note_text:find("please fix", 1, true))
    assert.is_truthy(note_text:find("1/2", 1, true))
    assert.is_truthy(note_text:find("unresolved", 1, true))
    assert.is_falsy(note_text:find("second note", 1, true))
    assert.is_falsy(note_text:find("pipelines", 1, true))
    assert.is_truthy(notes.content.lines[notes.content.cursor]:find("ann", 1, true))

    assert.is_truthy(detail.content.lines[detail.content.cursor]:find("#8", 1, true))
    assert.is_true(groups_on(detail.content, detail.content.cursor - 1).GlabUISelect)
    assert.is_truthy(table.concat(detail.content.lines, "\n"):find("package", 1, true))
  end)

  it("shows the selected job log", function()
    state.focus = "body"
    state.detail.section = "jobs"
    state.detail.job_at = 2
    local jobs = view.build(state, 40, 30, 80, 80)
    local cursor = jobs.content.lines[jobs.content.cursor]
    assert.is_truthy(cursor:find("lint", 1, true))
    assert.is_true(groups_on(jobs.content, jobs.content.cursor - 1).GlabUISelect)

    state.detail.section = "log"
    state.detail.log = {
      name = "lint",
      stage = "test",
      status = "failed",
      truncated = true,
      lines = { "compile", "error: failed" },
    }
    local log = view.build(state, 40, 30, 80, 40)
    local text = table.concat(log.content.lines, "\n")
    assert.is_truthy(text:find("lint", 1, true))
    assert.is_truthy(text:find("last 400 lines", 1, true))
    assert.is_truthy(text:find("error: failed", 1, true))
    assert.equals("error: failed", log.content.lines[log.content.cursor])

    state.detail.log = {
      name = "lint",
      stage = "test",
      status = "failed",
      lines = {
        {
          text = "Running",
          time = "05-14 11:19:20",
          stream = "O",
          kind = "line",
          section = "",
          depth = 0,
          block = 0,
        },
        {
          text = "Getting source",
          time = "05-14 11:19:21",
          stream = "O",
          kind = "header",
          section = "get_sources",
          depth = 1,
          block = 1,
        },
        {
          text = "fatal: no",
          time = "05-14 11:19:22",
          stream = "E",
          kind = "line",
          section = "get_sources",
          depth = 1,
          block = 1,
        },
        {
          text = "Nested",
          time = "05-14 11:19:23",
          stream = "O",
          kind = "header",
          section = "nested",
          depth = 2,
          block = 1,
        },
        {
          text = "Running script",
          time = "05-14 11:19:25",
          stream = "O",
          kind = "header",
          section = "step_script",
          depth = 1,
          block = 2,
        },
        {
          text = "$ go test",
          time = "05-14 11:19:26",
          stream = "O",
          kind = "line",
          section = "step_script",
          depth = 1,
          block = 2,
          role = "command",
        },
        {
          text = "ok pkg",
          time = "05-14 11:19:27",
          stream = "O",
          kind = "line",
          section = "step_script",
          depth = 1,
          block = 2,
          role = "output",
        },
        {
          text = "boom",
          time = "05-14 11:19:28",
          stream = "E",
          kind = "line",
          section = "step_script",
          depth = 1,
          block = 2,
          role = "output",
        },
      },
    }
    local blocks = view.build(state, 40, 30, 80, 40)
    local running_at = line_with(blocks.content, "Running")
    local source_at = line_with(blocks.content, "Getting source")
    local fatal_at = line_with(blocks.content, "fatal: no")
    local nested_at = line_with(blocks.content, "Nested")
    local script_at = line_with(blocks.content, "Running script")
    assert.is_truthy(blocks.content.lines[running_at]:find("05-14 11:19:20", 1, true))
    assert.is_true(groups_on(blocks.content, running_at - 1).GlabUIDim)
    assert.is_nil(groups_on(blocks.content, running_at - 1).GlabUILog1)
    assert.is_truthy(blocks.content.lines[source_at]:find("▸", 1, true))
    assert.is_true(groups_on(blocks.content, source_at - 1).GlabUILogHead1)
    assert.is_true(groups_on(blocks.content, source_at - 1).GlabUIDim)
    assert.is_truthy(blocks.content.lines[fatal_at]:find("│", 1, true))
    assert.is_true(groups_on(blocks.content, fatal_at - 1).GlabUILog1)
    assert.is_true(groups_on(blocks.content, fatal_at - 1).GlabUIFail)
    assert.is_truthy(blocks.content.lines[nested_at]:find("▸", 1, true))
    assert.is_true(groups_on(blocks.content, nested_at - 1).GlabUILogHead1)
    assert.is_true(groups_on(blocks.content, script_at - 1).GlabUILogHead2)
    local cmd_at = line_with(blocks.content, "$ go test")
    local out_at = line_with(blocks.content, "ok pkg")
    local boom_at = line_with(blocks.content, "boom")
    assert.is_true(groups_on(blocks.content, cmd_at - 1).GlabUILogCmd)
    assert.is_true(groups_on(blocks.content, out_at - 1).GlabUILogOut)
    assert.is_truthy(blocks.content.lines[out_at]:find("  ok pkg", 1, true))
    assert.is_true(groups_on(blocks.content, boom_at - 1).GlabUIFail)
    assert.is_truthy(blocks.content.lines[boom_at]:find("  boom", 1, true))
    assert.equals(blocks.content.lines[boom_at], blocks.content.lines[blocks.content.cursor])
  end)

  it("shows an error in the sidebar", function()
    local built = view.build({
      focus = "side",
      error = "No GitLab token",
      mrs = {},
    }, 40, 24, 60, 24)
    local side_text = table.concat(built.side.lines, "\n")
    assert.is_truthy(side_text:find("No GitLab token", 1, true))
    assert.is_truthy(side_text:find("no open merge requests", 1, true))
    assert.is_truthy(side_text:find("pipelines", 1, true))
  end)

  it("lists issues and filters merge requests", function()
    local built = view.build({
      tab = "issues",
      focus = "body",
      selected = 1,
      issues = {
        {
          iid = 3,
          title = "Broken build",
          author = "ann",
          description = "See the log",
          updated_at = "2026-04-01T00:00:00.000Z",
        },
      },
    }, 40, 24, 60, 24)
    local side_text = table.concat(built.side.lines, "\n")
    assert.is_truthy(side_text:find("#3", 1, true))
    assert.is_truthy(side_text:find("Broken build", 1, true))
    local body = table.concat(built.content.lines, "\n")
    assert.is_truthy(body:find("See the log", 1, true))
    local filtered = view.rows({
      query = "fix",
      mrs = {
        { iid = 1, title = "Add thing" },
        { iid = 2, title = "Fix thing" },
      },
    })
    assert.equals(1, #filtered)
    assert.equals(2, filtered[1].iid)
  end)
end)
