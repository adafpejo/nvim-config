# ui/glabui Specification

## Purpose

Show open GitLab merge requests inside Neovim and review one of them in BsiDiffViewPanel. The modal is `lua/glabui`. Project identity, the API client, and the commit range live in `bsi.git` (`openspec/specs/git/gitlab/spec.md`). The modal does not approve, merge, or run jobs.

## Requirements

### Requirement: The sidebar lists open merge requests

`<leader>gu` and `:GlabUI` SHALL open a modal named glabui for the current repository's GitLab project. The modal SHALL be a sidebar and a content view. The list SHALL come from `bsi.git.gitlab`. The modal MUST NOT parse the remote, encode the project path, or call `curl`. The token MUST NOT be written into the modal. The current branch SHALL come from `bsi.git.gitlab`. When that branch is the source branch of an open merge request, the modal SHALL select it and open it in the content view. Otherwise the sidebar SHALL start focused. A branch that is only the target of a merge request SHALL NOT be opened. It SHALL show the host, project, open merge request count, and how many of those requests have an in-flight head pipeline. Each row SHALL show the head pipeline status, the iid, the draft state, and the title.

#### Scenario: List open merge requests

- **WHEN** the current repository has a GitLab origin and a token
- **AND** the user presses `<leader>gu`
- **THEN** the sidebar lists the open merge requests
- **AND** the sidebar shows how many of those pipelines are running or pending
- **AND** the token is not visible

#### Scenario: Open the current branch

- **WHEN** the current branch is the source branch of an open merge request
- **THEN** the content view shows that merge request
- **WHEN** the current branch has no open merge request from it
- **THEN** the sidebar stays focused

### Requirement: The content view shows the merge request

Enter or `l` on a merge request SHALL load that request in the content view and focus it. The content SHALL show the author, source and target branches, when the merge request was opened and last updated, the reviewers, the description, the comments, and the latest pipelines. Each pipeline SHALL show whether it came from a branch or a merge request, its ref, its short sha, and when it was created. A merged-results pipeline SHALL be labeled merged results, and a merge-train pipeline SHALL be labeled merge train. Duration, the user who ran it, coverage, and a pipeline name SHALL be shown when GitLab sends them. A reviewer who approved SHALL be marked approved. The description SHALL be shown under a summary section and rendered from markdown: headings, lists, quotes, fenced code, and links as text. An empty description SHALL say that there is none. Comments SHALL count notes that are not system notes and unresolved resolvable discussions, and SHALL show each non-system note on the first page as an indented sub-item of the comments section, with its author, time, and markdown body highlighted. A full page of discussions SHALL say that it is the first page. The content SHALL open on the description. `j` and `k` SHALL move the pipeline selection. `h` SHALL step back from the log to the jobs, from the jobs to the pipelines, and from the pipelines to the sidebar.

#### Scenario: Read the merge request page

- **WHEN** the user presses Enter on a merge request
- **THEN** the content view shows the opened and updated times, the reviewers, and the description
- **AND** the content view shows each comment and that merge request's pipelines
- **AND** a branch pipeline is labeled branch and a merge request pipeline is labeled merge request
- **AND** the modal stays open

### Requirement: Comments can be posted and read

`c` SHALL open a comment buffer for the merge request in the content view, or for the selected merge request when the sidebar is focused. `<C-s>` SHALL post that text as a note through `bsi.git.gitlab`. An empty comment SHALL NOT be posted. Esc or `q` SHALL cancel the comment and return to the merge request. After a successful post, the content view SHALL show that note and place the cursor on it. `n` SHALL focus the notes. `j` and `k` SHALL then move between notes. `h` SHALL return to the merge request page. The client MUST NOT write the token into the buffer.

#### Scenario: Post a comment

- **WHEN** the user writes a comment and posts it
- **THEN** the note is sent to GitLab
- **AND** the content view shows that comment

#### Scenario: Read comments

- **WHEN** the user presses `n` on an open merge request
- **THEN** the cursor is on a comment
- **AND** `h` returns to the merge request page

### Requirement: The content view lists jobs for the selected pipeline

The content view SHALL list the jobs of the selected pipeline from `bsi.git.gitlab`. Each job SHALL show its status, stage, and name. While the pipeline list is focused, `j` and `k` SHALL move that selection and load that pipeline's jobs. Enter or `l` SHALL focus the job list, and `j` and `k` SHALL then move the job. A full page of jobs SHALL say that it is the first page.

#### Scenario: Inspect a pipeline by its jobs

- **WHEN** a merge request is open in the content view
- **THEN** the content view lists the jobs of the selected pipeline
- **WHEN** the user moves to another pipeline
- **THEN** the content view lists that pipeline's jobs

### Requirement: The content view shows a job log

Enter on a focused job SHALL show that job's trace from `bsi.git.gitlab`. ANSI sequences SHALL be removed. Each timestamped line SHALL show the date and time as `MM-DD HH:MM:SS`. A section SHALL be a colored block: a header line and a gutter on the lines inside it, with adjacent sections in different colors. Nested sections SHALL indent. stderr SHALL use the failure color. A `$ ` command SHALL be bold green, and the lines it prints SHALL be indented in the same green. stderr output SHALL stay the failure color. A line outside a section SHALL stay uncolored. Carriage returns SHALL keep the visible end of the line. `j` and `k` SHALL scroll the log. A log longer than 400 lines SHALL show the last 400 lines. The token MUST NOT appear in the log. The modal MUST NOT run the job.

#### Scenario: Read a job log

- **WHEN** the user opens a job from the pipeline's jobs
- **THEN** the content view shows the job trace
- **AND** ANSI color codes are not shown
- **AND** a timestamped line shows `MM-DD HH:MM:SS`
- **AND** a section is a colored block
- **AND** a `$ ` command and the lines it prints are highlighted together
- **AND** `h` returns to that job

### Requirement: r refreshes the modal from scratch

`r` SHALL close the open modal and open it again. The new view SHALL load open merge requests from `bsi.git.gitlab`. It SHALL NOT keep the previous selection, content view, job list, or job log. The current-branch rule SHALL apply as on the first open. `r` during a comment draft SHALL leave that draft in place.

#### Scenario: Refresh after moving through the modal

- **WHEN** the user has selected another merge request or opened a job log
- **AND** the user presses `r`
- **THEN** the previous windows are gone
- **AND** the modal lists the open merge requests again
- **AND** the previous job log is not shown

### Requirement: d reviews the merge request in BsiDiffViewPanel

`d` in the sidebar SHALL review the selected merge request. `d` in the content view SHALL review the merge request opened there. The modal SHALL close first. The shas SHALL come from `bsi.git.range`. The diff SHALL be the merge-base of the merge request head and the target branch. BsiDiffViewPanel SHALL show the merge request blob on the left and the merge-base blob on the right. `d` in that diff SHALL leave the worktree unchanged. `<leader>eg` and `<leader>egb` SHALL keep their own comparisons.

#### Scenario: Review the pushed merge request

- **WHEN** the user presses `d` on a merge request
- **THEN** the modal closes
- **AND** the diff shows the merge request blob on the left and the merge-base blob on the right
- **AND** a dirty worktree copy of that file is not the left pane
- **AND** `d` in the diff does not change the file
