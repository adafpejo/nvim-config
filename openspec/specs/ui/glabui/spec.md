# ui/glabui Specification

## Purpose

Show the current GitLab project inside Neovim and review one merge request in BsiDiffViewPanel. The fullscreen view is `bsigit` (`lua/bsigit`): BSITree on the left and one BsiDiffViewPanel pane on the right. `<leader>gu`, `:GlabUI`, and `:BsiGit` open that view. `glabui.open` remains the floating modal in `lua/glabui`. Project identity, the API client, and the commit range live in `bsi.git` (`openspec/specs/git/gitlab/spec.md`). Neither view approves, merges, or runs jobs.

## Requirements

### Requirement: bsigit fills the current tab

`<leader>gu`, `:GlabUI`, and `:BsiGit` SHALL open `bsigit` for the current repository's GitLab project. The list SHALL be BSITree. The inspector SHALL be one BsiDiffViewPanel pane in the same tab. The list SHALL come from `bsi.git.gitlab`. `bsigit` MUST NOT parse the remote, encode the project path, or call `curl`. The token MUST NOT be written into a buffer. `Tab` and `Shift-Tab` SHALL switch merge requests, issues, pipelines, and branches. `d` SHALL open the existing merge request review, or a read-only branch range. `q` from that review SHALL return to the `bsigit` list. `r` SHALL load the list again. `e` on a merge request or an issue SHALL open a read-only field menu in the inspector. The menu SHALL list Title, Status, Target Branch, Assignees, Reviewers, Milestone, Labels, and Description for a merge request. Enter on Title SHALL ask for that one line. Enter on Status, Target Branch, Assignees, Reviewers, Milestone, or Labels SHALL open a choice list. Assignees, Reviewers, and Labels SHALL be multi-select. Status, Target Branch, and Milestone SHALL be single-select. The choices SHALL come from `bsi.git.gitlab`. Enter on Description SHALL open only that text. `<C-s>` on the menu SHALL send `PUT` through `bsi.git.gitlab` with the title, description, target branch, assignee ids, reviewer ids, labels, and milestone id. Draft status SHALL prefix the title with `Draft:`. An empty title SHALL NOT be sent. `q` SHALL close the menu without sending.

#### Scenario: Fill the merge request from the field menu

- **WHEN** the user presses `e` on a merge request
- **THEN** the inspector shows a field menu and does not open the description for editing
- **WHEN** the user chooses Draft and saves
- **THEN** GitLab receives the title, the description, and the other selected fields
- **AND** an empty title is not sent
- **AND** the token is not in the buffer

#### Scenario: q returns to the list

- **WHEN** the user presses `q` in a review opened from `bsigit`
- **THEN** the file diff closes
- **AND** the `bsigit` list is shown again

### Requirement: The sidebar lists open merge requests

`glabui.open` SHALL open a modal named glabui for the current repository's GitLab project. The modal SHALL be a sidebar and a content view. The list SHALL come from `bsi.git.gitlab`. The modal MUST NOT parse the remote, encode the project path, or call `curl`. The token MUST NOT be written into the modal. The current branch SHALL come from `bsi.git.gitlab`. When that branch is the source branch of an open merge request, the modal SHALL select it and open it in the content view. Otherwise the sidebar SHALL start focused. A branch that is only the target of a merge request SHALL NOT be opened. It SHALL show the host, project, open merge request count, and how many of those requests have an in-flight head pipeline. Each row SHALL show the head pipeline status, the iid, the draft state, and the title.

#### Scenario: List open merge requests

- **WHEN** the current repository has a GitLab origin and a token
- **AND** `glabui.open` runs
- **THEN** the sidebar lists the open merge requests
- **AND** the sidebar shows how many of those pipelines are running or pending
- **AND** the token is not visible

#### Scenario: Open the current branch

- **WHEN** the current branch is the source branch of an open merge request
- **THEN** the content view shows that merge request
- **WHEN** the current branch has no open merge request from it
- **THEN** the sidebar stays focused

### Requirement: The content view shows the merge request

Enter or `l` on a merge request SHALL load that request in the content view and focus it. `o` SHALL open the selected merge request's `web_url` in the browser through `bsi.system.open_url`. When the content view is focused, `o` SHALL open the merge request shown there. An empty `web_url` SHALL NOT be opened. The content SHALL show the author, source and target branches, when the merge request was opened and last updated, the reviewers, the description, the comments, and the latest pipelines. Each pipeline SHALL show whether it came from a branch or a merge request, its ref, its short sha, and when it was created. A merged-results pipeline SHALL be labeled merged results, and a merge-train pipeline SHALL be labeled merge train. Duration, the user who ran it, coverage, and a pipeline name SHALL be shown when GitLab sends them. A reviewer who approved SHALL be marked approved. The description SHALL be shown under a summary section and rendered from markdown: headings, lists, quotes, fenced code, and links as text. An empty description SHALL say that there is none. Comments SHALL count notes that are not system notes and unresolved resolvable discussions, and SHALL show each non-system note on the first page as an indented sub-item of the comments section, with its author, time, and markdown body highlighted. A full page of discussions SHALL say that it is the first page. The content SHALL open on the description. `j` and `k` SHALL move the pipeline selection. `h` SHALL step back from the log to the jobs, from the jobs to the pipelines, and from the pipelines to the sidebar.

#### Scenario: Open the merge request in the browser

- **WHEN** the user presses `o` on a selected merge request
- **THEN** that merge request's `web_url` opens in the browser
- **AND** the modal stays open

#### Scenario: Read the merge request page

- **WHEN** the user presses Enter on a merge request
- **THEN** the content view shows the opened and updated times, the reviewers, and the description
- **AND** the content view shows each comment and that merge request's pipelines
- **AND** a branch pipeline is labeled branch and a merge request pipeline is labeled merge request
- **AND** the modal stays open

### Requirement: Comments can be posted and read

`c` SHALL open a comment buffer for the merge request in the content view, or for the selected merge request when the sidebar is focused. `<C-s>` SHALL post that text as a note through `bsi.git.gitlab`. An empty comment SHALL NOT be posted. Esc or `q` SHALL cancel the comment and return to the merge request. After a successful post, the content view SHALL show that note and place the cursor on it. `n` SHALL focus one comment at a time. `j` and `k` SHALL scroll that comment when it is longer than the window, and SHALL move to the next or previous comment when the comment fits or the edge of it is reached. `e` SHALL edit that same comment when its author is the current user from `GET /user`, and `<C-s>` SHALL send the text with `PUT`. An empty edit SHALL NOT be sent. A comment by someone else SHALL NOT be edited. `h` SHALL return to the merge request page. The client MUST NOT write the token into the buffer.

#### Scenario: Post a comment

- **WHEN** the user writes a comment and posts it
- **THEN** the note is sent to GitLab
- **AND** the content view shows that comment

#### Scenario: Post a comment from the comment file

- **WHEN** the user opens `!<iid>/comment.md`, writes a comment, and writes the buffer
- **THEN** the note is sent to GitLab
- **AND** an empty comment is not sent

#### Scenario: Read comments

- **WHEN** the user presses `n` on an open merge request
- **THEN** the content view shows that one comment
- **AND** `j` and `k` read a long comment and then move to the next or previous comment
- **AND** `h` returns to the merge request page

#### Scenario: Edit your own comment

- **WHEN** the user presses `e` on a comment they wrote
- **THEN** that comment's text can be edited
- **AND** writing it updates the note
- **AND** a comment by someone else is left unchanged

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

### Requirement: The sidebar has project tabs

The sidebar SHALL show the tabs merge requests, issues, pipelines, and branches. `Tab` and `Shift-Tab` SHALL switch tabs while the list is focused. Merge requests SHALL stay the first tab and SHALL keep the current keys. Issues SHALL list open issues from `bsi.git.gitlab`. Enter SHALL show the description. Pipelines SHALL list the project's pipelines, and Enter SHALL show that pipeline's jobs and then a job log with the same trace rendering as a merge request. Branches SHALL list local branches from `bsi.git.branch`. `/` SHALL filter the loaded rows. `g` SHALL jump to an iid or branch name already loaded. `o` SHALL open an issue or merge request `web_url`.

#### Scenario: Switch to issues

- **WHEN** the user presses `Tab` on the merge request list
- **THEN** the sidebar lists open issues for this project
- **AND** Enter shows the selected issue's description

#### Scenario: Review a local branch

- **WHEN** the user presses `d` on a branch
- **THEN** BsiDiffViewPanel shows that branch tip on the left and its merge-base on the right
- **AND** `d` in that diff does not change the file

### Requirement: d reviews the merge request in BsiDiffViewPanel

`d` in the sidebar SHALL review the selected merge request. `d` in the content view SHALL review the merge request opened there. The modal SHALL close first. The shas SHALL come from `bsi.git.range`. The diff SHALL be the merge-base of the merge request head and the target branch. BsiDiffViewPanel SHALL show the merge request blob on the left and the merge-base blob on the right. `d` in that diff SHALL leave the worktree unchanged. `<leader>eg` and `<leader>egb` SHALL keep their own comparisons.

#### Scenario: Review the pushed merge request

- **WHEN** the user presses `d` on a merge request
- **THEN** the modal closes
- **AND** the diff shows the merge request blob on the left and the merge-base blob on the right
- **AND** a dirty worktree copy of that file is not the left pane
- **AND** `d` in the diff does not change the file

#### Scenario: q returns to the merge request

- **WHEN** the user presses `q` in that review
- **THEN** the diff closes
- **AND** the modal opens on that merge request

### Requirement: s keeps a local summary until Update is applied

`s` SHALL prepare a local copy of the description for the selected merge request, or for the opened one when the content view is focused. When `bsi.config.glabui_summary_cmd` is set, the diff from `bsi.git.range` between the merge-base and the merge request head SHALL be that command's stdin, and the command's stdout SHALL be the local copy. When the diff is longer than `bsi.config.glabui_summary_chars`, the stdin SHALL be shortened to that many characters. Source patches that fit SHALL be kept. Lockfiles, vendored trees, minified files, and patches that do not fit SHALL be listed as omitted. A diff that already fits SHALL be sent unchanged. When no command is set, the local copy SHALL be the current description. An existing local copy for that merge request SHALL be shown again and the command SHALL NOT run, unless the last run failed. `S` SHALL run the command again and replace that local copy. The modal SHALL stay open and SHALL show `!<iid>/summary.md` and `!<iid>/comment.md` as file rows, without the local copy's text. `k` from the merge request page SHALL focus the summary file. `k` from the first pipeline SHALL focus the comment file. `j` and `k` SHALL move between those files, and `h` SHALL return to the merge request page. A failed command SHALL show its error on the summary row. `l` or Enter SHALL open the selected file. `e` SHALL open the summary file, or the comment file when that row is selected. The comment file SHALL open as an empty markdown buffer. `<C-s>` or `:w` on it SHALL post the text as a note. An empty comment SHALL NOT be posted. Opening the summary file SHALL NOT run the command again. `<leader>gS` SHALL open the latest of those buffers. GitLab SHALL stay unchanged until that copy is updated. `<C-s>` or `:w` on the local copy SHALL open a transaction review of the description change and SHALL NOT send it. `<C-s>` or `:w` on that review SHALL send the reviewed text with `PUT` through `bsi.git.gitlab`. A review with no difference SHALL NOT be sent. If the local copy changes after the review is opened, `<C-s>` SHALL refresh the review and SHALL NOT send. `q` on the review SHALL return to the local copy. `s` during a comment draft SHALL leave that draft in place. The token MUST NOT be written into either buffer.

#### Scenario: Review the summary, then update the merge request

- **WHEN** the user presses `s` and a summary command is set
- **THEN** the command receives the merge request diff
- **AND** the summary section shows `!<iid>/summary.md` without that text
- **AND** the modal stays open
- **AND** GitLab is unchanged
- **WHEN** the user presses `e`
- **THEN** the local copy opens as a markdown buffer
- **WHEN** the user presses `<C-s>`
- **THEN** a transaction review shows the description change
- **AND** GitLab is unchanged
- **WHEN** the user presses `<C-s>` or `:w` on that review
- **THEN** the reviewed description is sent to GitLab

#### Scenario: A diff longer than the model limit is shortened

- **WHEN** the merge request diff is longer than `bsi.config.glabui_summary_chars`
- **THEN** the command receives at most that many characters
- **AND** a source patch that fits is still in the diff
- **AND** a path that does not fit is marked omitted

#### Scenario: No difference is not sent

- **WHEN** the local copy matches the current description
- **AND** the user updates it
- **THEN** the review says there are no changes
- **AND** GitLab is unchanged
