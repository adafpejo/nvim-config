# git/gitlab Specification

## Purpose

Keep GitLab and git-range work in `bsi.git`. glabui only draws the modal and asks those modules for data.

## Requirements

### Requirement: Remote identity stays in bsi.git.remote

`bsi.git.remote` SHALL remain the parser for a remote URL. It owns `parse`, `convert_remote_to_https`, `convert_origin_to_project_name`, and `classify`. A GitLab project id SHALL be `utils.url_encode` of the path from the https form of the remote. A remote SHALL be treated as GitLab only when `classify` returns `"gitlab"`. No other module SHALL re-parse the remote or encode the project path itself.

#### Scenario: SSH subgroup remote

- **WHEN** the origin is `git@gitlab.example.com:group/sub/repo.git`
- **THEN** the host is `gitlab.example.com`
- **AND** the project path is `group/sub/repo`
- **AND** the API project id contains `group%2Fsub%2Frepo`

#### Scenario: Not a GitLab remote

- **WHEN** the origin host does not classify as GitLab
- **THEN** there is no GitLab project

### Requirement: The GitLab HTTP client is bsi.git.gitlab

`bsi.git.gitlab` SHALL own the token, the `GET /api/v4` request, and the parsers for open merge requests, one merge request, approvals, pipelines, pipeline jobs, job traces, and discussion summaries. A merge request SHALL include `created_at`, `updated_at`, `description`, and `reviewers`. Approvals SHALL come from `/projects/<id>/merge_requests/<iid>/approvals`. `parse_approvals` SHALL return the approved usernames and the required and remaining counts. A pipeline SHALL include its ref, source, created time, and a kind: branch for a push, merge request for a merge request pipeline, merged results for a merge ref, and merge train for a train ref. Duration, user, coverage, and name SHALL be kept when the payload includes them. Jobs for a pipeline SHALL come from `/projects/<id>/pipelines/<pipeline_id>/jobs`. A job row SHALL have an id, name, stage, and status. A job trace SHALL come from `/projects/<id>/jobs/<job_id>/trace`. `trace_lines` SHALL strip ANSI sequences, join a GitLab timestamp continuation, and shorten `YYYY-MM-DDTHH:MM:SS.ffffffZ` to `MM-DD HH:MM:SS`. It SHALL drop the stream prefix and mark stderr. A carriage return SHALL keep the visible end of the line. `section_start` and `section_end` SHALL become a header and the lines inside that block, without the raw markers. A line that starts with `$ ` SHALL be a command. Later lines in that same section SHALL be its output until the next command or section header. Each line SHALL carry its short time, text, stream, kind, role, section, depth, and block. It SHALL drop the token and keep the last 400 lines. A note SHALL be posted with `POST /projects/<id>/merge_requests/<iid>/notes` and a JSON body. `parse_note` SHALL return the author, the body, and the created time. A description SHALL be updated with `PUT` to `/projects/<id>/merge_requests/<iid>` and a JSON body whose `description` is the new text. `parse_mr` SHALL parse that response. `request` SHALL accept that POST body on stdin. A discussion summary SHALL keep up to five newest note snippets and SHALL also return every non-system note as `items`, oldest first, with id, author, time, body, resolvable, and resolved. A note SHALL be updated with `PUT /projects/<id>/merge_requests/<iid>/notes/<note_id>` and a JSON body. The current user SHALL come from `GET /user`. The token SHALL be the first set value among `GITLAB_API_TOKEN`, `GITLAB_TOKEN`, `GLAB_TOKEN`, and `GITLAB_PRIVATE_TOKEN`, otherwise `glab config get token --host`. The token MUST NOT be placed in a buffer. `discover` SHALL resolve the repo root and `origin`, then the remote module, then the current branch name, then the token. A detached `HEAD` SHALL leave the branch empty. `bsi.fastgit` SHALL load branch pipelines through this client. It SHALL keep `GITLAB_HOST` and SHALL still require `GITLAB_API_TOKEN` for that popup. Open issues SHALL come from `GET /projects/<id>/issues?state=opened&per_page=50`. `parse_issues` SHALL return iid, title, author, description, web_url, and updated_at. One issue SHALL be read and updated at `/projects/<id>/issues/<iid>`. `parse_issue` SHALL return those same fields for a single issue. A merge request SHALL keep its labels, assignee ids, reviewer ids, and milestone. Project labels, members, active milestones, and branch names SHALL come from `bsi.git.gitlab`. Project pipelines SHALL come from `GET /projects/<id>/pipelines?per_page=20` and SHALL use `parse_pipelines`. A merge request SHALL include `diff_refs` with `base_sha`, `start_sha`, and `head_sha` when GitLab sends them. A discussion item SHALL include `position` with `old_path`, `new_path`, `old_line`, and `new_line` when the note has a text position. `discussion_path` SHALL be `POST /projects/<id>/merge_requests/<iid>/discussions`. `discussion_body` SHALL encode the comment and that position, and SHALL return nothing for an empty comment or a position without a line.

#### Scenario: List payload

- **WHEN** a merge request list body is parsed
- **THEN** each row has iid, title, author, branches, draft, and the head pipeline status
- **AND** a merge request includes created_at, updated_at, description, and reviewers
- **AND** approvals list the users who approved
- **AND** a push pipeline is a branch pipeline and a merge request event is a merge request pipeline
- **AND** running and pending head pipelines count as in flight
- **AND** system notes are omitted from the discussion summary
- **AND** discussion items are the non-system notes in time order
- **AND** a note on a diff line keeps its path and line
- **AND** a merge request keeps `diff_refs` when GitLab sends the three shas

#### Scenario: Open issues and project pipelines

- **WHEN** an issue list body is parsed
- **THEN** each row has iid, title, author, description, web_url, and updated_at
- **AND** the issue path is the project's open issues
- **AND** one issue parses the same fields
- **AND** the project pipeline path asks for the latest pipelines

#### Scenario: Read a job trace

- **WHEN** a job trace is parsed
- **THEN** each timestamp is `MM-DD HH:MM:SS`
- **AND** a section is a header plus the lines inside it
- **AND** a `$ ` line is a command and the following lines in that section are its output
- **AND** a carriage return keeps the visible end of the line
- **AND** the token is removed
- **AND** only the last 400 lines are kept

### Requirement: A merge request review is a git range

`bsi.git.range` SHALL diff two commits with `branch.parse_name_status` and `branch.parse_numstat`. `diff_text` SHALL return the unified diff between two commits and SHALL NOT open a window. `resolve_mr` SHALL fetch `refs/merge-requests/<iid>/head`, fall back to the source branch, fetch the target branch, and return the merge-base and the head sha. It SHALL NOT open a window. `bsi.git.branch` SHALL keep the worktree comparison. `Tree.open_mr_review` SHALL show that commit range in BsiDiffViewPanel and SHALL NOT call GitLab.

#### Scenario: Two commits

- **WHEN** a range is fetched between a base commit and a later commit
- **AND** the worktree copy of a file differs from the later commit
- **THEN** the file list comes from the two commits
- **AND** the left blob is the later commit
- **AND** the right blob is the base commit

### Requirement: glabui is only the modal

`lua/glabui` SHALL draw the sidebar, the content view, keys, and highlights. It SHALL call `bsi.git.gitlab` for the list, the detail, pipeline jobs, and the description update, and `bsi.git.range` plus `Tree.open_mr_review` for `d`. The summary diff SHALL come from `bsi.git.range`. It MUST NOT parse a remote, encode a project path, run `curl`, or fetch git refs itself.

#### Scenario: Open and review

- **WHEN** glabui opens
- **THEN** the sidebar lists open merge requests from `bsi.git.gitlab`
- **AND** `d` closes the modal and reviews the range from `bsi.git.range`
