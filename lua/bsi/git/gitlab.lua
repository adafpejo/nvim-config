local remote = require("bsi.git.remote")
local utils = require("bsi.utils")

local M = {}

local RUNNING = {
  running = true,
  pending = true,
  created = true,
  preparing = true,
  waiting_for_resource = true,
  scheduled = true,
}

function M.project_id(path)
  return utils.url_encode(path or "")
end

function M.project_from_remote(url)
  if remote.classify(url) ~= "gitlab" then
    return nil
  end
  local parsed = remote.parse(url)
  if not parsed or not parsed.host or parsed.host == "" then
    return nil
  end
  local https = remote.convert_remote_to_https(url)
  local path = remote.convert_origin_to_project_name(https)
  if not path or path == "" then
    return nil
  end
  return {
    host = parsed.host,
    path = path,
  }
end

function M.mr_list_path(project)
  return "/projects/"
    .. M.project_id(project)
    .. "/merge_requests?state=opened&scope=all&order_by=updated_at&sort=desc&per_page=50"
end

function M.mr_path(project, iid)
  return "/projects/" .. M.project_id(project) .. "/merge_requests/" .. tostring(iid)
end

function M.approvals_path(project, iid)
  return M.mr_path(project, iid) .. "/approvals"
end

function M.pipelines_path(project, iid)
  return M.mr_path(project, iid) .. "/pipelines?per_page=8"
end

function M.discussions_path(project, iid)
  return M.mr_path(project, iid) .. "/discussions?per_page=100"
end

function M.notes_path(project, iid)
  return M.mr_path(project, iid) .. "/notes"
end

function M.note_path(project, iid, note_id)
  return M.notes_path(project, iid) .. "/" .. tostring(note_id)
end

function M.user_path()
  return "/user"
end

function M.issues_path(project)
  return "/projects/" .. M.project_id(project) .. "/issues?state=opened&per_page=50"
end

function M.issue_path(project, iid)
  return "/projects/" .. M.project_id(project) .. "/issues/" .. tostring(iid)
end

function M.labels_path(project)
  return "/projects/" .. M.project_id(project) .. "/labels?per_page=100"
end

function M.members_path(project)
  return "/projects/" .. M.project_id(project) .. "/members/all?per_page=100"
end

function M.milestones_path(project)
  return "/projects/" .. M.project_id(project) .. "/milestones?state=active&per_page=100"
end

function M.branches_path(project)
  return "/projects/" .. M.project_id(project) .. "/repository/branches?per_page=100"
end

function M.project_pipelines_path(project)
  return "/projects/" .. M.project_id(project) .. "/pipelines?per_page=20"
end

function M.discussion_path(project, iid)
  return M.mr_path(project, iid) .. "/discussions"
end

function M.token_from_env()
  local token = os.getenv("GITLAB_API_TOKEN")
    or os.getenv("GITLAB_TOKEN")
    or os.getenv("GLAB_TOKEN")
    or os.getenv("GITLAB_PRIVATE_TOKEN")
    or ""
  token = token:gsub("^%s+", ""):gsub("%s+$", "")
  if token == "" then
    return nil
  end
  return token
end

function M.token_from_glab(host, cb)
  vim.system({ "glab", "config", "get", "token", "--host", host }, { text = true }, function(obj)
    vim.schedule(function()
      if not obj or obj.code ~= 0 then
        cb(nil)
        return
      end
      local token = (obj.stdout or ""):gsub("%s+", "")
      if token == "" then
        cb(nil)
        return
      end
      cb(token)
    end)
  end)
end

function M.resolve_token(host, cb)
  local env = M.token_from_env()
  if env then
    vim.schedule(function()
      cb(env)
    end)
    return
  end
  M.token_from_glab(host, cb)
end

local function scrub(text, token)
  if not text or text == "" then
    return text
  end
  if token and token ~= "" and text:find(token, 1, true) then
    return "GitLab request failed"
  end
  return text
end

function M.request(session, path, cb, opts)
  local host = session and session.host or ""
  local token = session and session.token or ""
  if host == "" or token == "" then
    vim.schedule(function()
      cb(nil, "No GitLab token")
    end)
    return
  end
  local accept = "application/json"
  local method = "GET"
  local payload = nil
  if type(opts) == "table" then
    if opts.accept and opts.accept ~= "" then
      accept = opts.accept
    end
    if type(opts.method) == "string" and opts.method ~= "" then
      method = opts.method
    end
    if type(opts.body) == "string" then
      payload = opts.body
    end
  end
  local url = "https://" .. host .. "/api/v4" .. path
  local cmd = {
    "curl",
    "-sS",
    "--max-time",
    "20",
    "-H",
    "Accept: " .. accept,
    "-H",
    "PRIVATE-TOKEN: " .. token,
  }
  if method ~= "GET" then
    cmd[#cmd + 1] = "-X"
    cmd[#cmd + 1] = method
  end
  if payload then
    cmd[#cmd + 1] = "-H"
    cmd[#cmd + 1] = "Content-Type: application/json"
    cmd[#cmd + 1] = "--data-binary"
    cmd[#cmd + 1] = "@-"
  end
  cmd[#cmd + 1] = "-w"
  cmd[#cmd + 1] = "\n__GLABUI__:%{http_code}"
  cmd[#cmd + 1] = url
  local sys_opts = { text = true, timeout = 25000 }
  if payload then
    sys_opts.stdin = payload
  end
  vim.system(cmd, sys_opts, function(obj)
    vim.schedule(function()
      local raw = obj and obj.stdout or ""
      local code_s = raw:match("\n__GLABUI__:(%d%d%d)%s*$")
      local body = raw:gsub("\n__GLABUI__:%d%d%d%s*$", "")
      local code = tonumber(code_s)
      if not code then
        cb(nil, scrub("GitLab request failed", token))
        return
      end
      if code < 200 or code >= 300 then
        cb(nil, "GitLab HTTP " .. tostring(code))
        return
      end
      cb(body)
    end)
  end)
end

local function short_sha(sha)
  sha = sha and tostring(sha) or ""
  if #sha > 8 then
    return sha:sub(1, 8)
  end
  return sha
end

local function text_field(value)
  if type(value) ~= "string" then
    return ""
  end
  return value
end

local function person_ids(list)
  local ids = {}
  if type(list) ~= "table" then
    return ids
  end
  for _, person in ipairs(list) do
    local id = type(person) == "table" and tonumber(person.id) or nil
    if id then
      ids[#ids + 1] = id
    end
  end
  return ids
end

local function label_names(list)
  local names = {}
  if type(list) ~= "table" then
    return names
  end
  for _, label in ipairs(list) do
    local name = ""
    if type(label) == "string" then
      name = label
    elseif type(label) == "table" then
      name = text_field(label.name)
      if name == "" then
        name = text_field(label.title)
      end
    end
    if name ~= "" then
      names[#names + 1] = name
    end
  end
  return names
end

local function people(list)
  local names = {}
  if type(list) ~= "table" then
    return names
  end
  for _, person in ipairs(list) do
    local name = ""
    if type(person) == "string" then
      name = person
    elseif type(person) == "table" then
      name = text_field(person.username)
      if name == "" then
        name = text_field(person.name)
      end
    end
    if name ~= "" then
      names[#names + 1] = name
    end
  end
  return names
end

local function line_no(value)
  local n = tonumber(value)
  if n and n > 0 then
    return n
  end
  return nil
end

local function diff_refs(refs)
  if type(refs) ~= "table" then
    return nil
  end
  local base = text_field(refs.base_sha)
  local start_sha = text_field(refs.start_sha)
  local head = text_field(refs.head_sha)
  if base == "" or start_sha == "" or head == "" then
    return nil
  end
  return {
    base_sha = base,
    start_sha = start_sha,
    head_sha = head,
  }
end

local function note_position(pos)
  if type(pos) ~= "table" then
    return nil
  end
  local old_path = text_field(pos.old_path)
  local new_path = text_field(pos.new_path)
  local old_line = line_no(pos.old_line)
  local new_line = line_no(pos.new_line)
  if old_path == "" and new_path == "" then
    return nil
  end
  if not old_line and not new_line then
    return nil
  end
  return {
    old_path = old_path,
    new_path = new_path,
    old_line = old_line,
    new_line = new_line,
  }
end

local function one_mr(item)
  if type(item) ~= "table" or item.iid == nil then
    return nil
  end
  local pipe = item.head_pipeline
  local pipeline = nil
  if type(pipe) == "table" then
    pipeline = {
      id = pipe.id,
      status = pipe.status or "",
      sha = short_sha(pipe.sha),
    }
  end
  local author = ""
  if type(item.author) == "table" then
    author = text_field(item.author.username)
    if author == "" then
      author = text_field(item.author.name)
    end
  end
  return {
    iid = item.iid,
    title = text_field(item.title),
    description = text_field(item.description),
    author = author,
    reviewers = people(item.reviewers),
    created_at = text_field(item.created_at),
    updated_at = text_field(item.updated_at),
    source_branch = text_field(item.source_branch),
    target_branch = text_field(item.target_branch),
    draft = item.draft == true or item.work_in_progress == true,
    web_url = text_field(item.web_url),
    pipeline = pipeline,
    diff_refs = diff_refs(item.diff_refs),
    labels = label_names(item.labels),
    assignees = people(item.assignees),
    assignee_ids = person_ids(item.assignees),
    reviewer_ids = person_ids(item.reviewers),
    milestone = type(item.milestone) == "table" and text_field(item.milestone.title) or "",
    milestone_id = type(item.milestone) == "table" and tonumber(item.milestone.id) or nil,
  }
end

local function decode_json(body)
  local ok, data = pcall(vim.json.decode, body or "")
  if not ok or type(data) ~= "table" then
    return nil, "Bad GitLab response"
  end
  return data
end

local function api_message(data)
  if type(data) ~= "table" or data.message == nil or data[1] ~= nil then
    return nil
  end
  local msg = data.message
  if type(msg) == "table" then
    msg = msg.error or msg[1] or "GitLab error"
  end
  msg = tostring(msg)
  if msg == "" then
    return "GitLab error"
  end
  if #msg > 160 then
    msg = msg:sub(1, 157) .. "..."
  end
  return msg
end

function M.parse_mrs(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  if data.iid ~= nil then
    return nil, "Bad GitLab response"
  end
  local mrs = {}
  for _, item in ipairs(data) do
    local mr = one_mr(item)
    if mr then
      mrs[#mrs + 1] = mr
    end
  end
  return mrs
end

function M.parse_approvals(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  local approved = {}
  local seen = {}
  if type(data.approved_by) == "table" then
    for _, item in ipairs(data.approved_by) do
      local user = item
      if type(item) == "table" and type(item.user) == "table" then
        user = item.user
      end
      local name = ""
      if type(user) == "table" then
        name = text_field(user.username)
        if name == "" then
          name = text_field(user.name)
        end
      end
      if name ~= "" and not seen[name] then
        seen[name] = true
        approved[#approved + 1] = name
      end
    end
  end
  return {
    required = tonumber(data.approvals_required),
    left = tonumber(data.approvals_left),
    approved = approved,
  }
end

function M.parse_note(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  if type(data) ~= "table" then
    return nil, "Bad GitLab response"
  end
  local text = text_field(data.body)
  if text == "" then
    return nil, "Bad GitLab response"
  end
  local author = ""
  if type(data.author) == "table" then
    author = text_field(data.author.username)
    if author == "" then
      author = text_field(data.author.name)
    end
  end
  return {
    id = data.id,
    author = author,
    text = text,
    at = text_field(data.created_at),
  }
end

function M.parse_user(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  local name = text_field(data.username)
  if name == "" then
    name = text_field(data.name)
  end
  if name == "" then
    return nil, "Bad GitLab response"
  end
  return name
end

function M.parse_mr(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  local mr = one_mr(data)
  if not mr then
    return nil, "Bad GitLab response"
  end
  return mr
end

function M.parse_issues(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  if data.iid ~= nil and data[1] == nil then
    return nil, "Bad GitLab response"
  end
  local issues = {}
  for _, item in ipairs(data) do
    if type(item) == "table" and item.iid ~= nil then
      local author = ""
      if type(item.author) == "table" then
        author = text_field(item.author.username)
        if author == "" then
          author = text_field(item.author.name)
        end
      end
      issues[#issues + 1] = {
        iid = item.iid,
        title = text_field(item.title),
        author = author,
        description = text_field(item.description),
        web_url = text_field(item.web_url),
        updated_at = text_field(item.updated_at),
      }
    end
  end
  return issues
end

function M.parse_issue(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  if data.iid == nil then
    return nil, "Bad GitLab response"
  end
  local author = ""
  if type(data.author) == "table" then
    author = text_field(data.author.username)
    if author == "" then
      author = text_field(data.author.name)
    end
  end
  return {
    iid = data.iid,
    title = text_field(data.title),
    author = author,
    description = text_field(data.description),
    web_url = text_field(data.web_url),
    updated_at = text_field(data.updated_at),
    labels = label_names(data.labels),
    assignees = people(data.assignees),
    assignee_ids = person_ids(data.assignees),
    milestone = type(data.milestone) == "table" and text_field(data.milestone.title) or "",
    milestone_id = type(data.milestone) == "table" and tonumber(data.milestone.id) or nil,
  }
end

local function list_body(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  if data[1] == nil and next(data) ~= nil and data.iid == nil and data.name == nil and data.username == nil then
    return nil, "Bad GitLab response"
  end
  return data
end

function M.parse_labels(body)
  local data, err = list_body(body)
  if not data then
    return nil, err
  end
  local labels = {}
  for _, item in ipairs(data) do
    local name = type(item) == "table" and text_field(item.name) or ""
    if name ~= "" then
      labels[#labels + 1] = { name = name }
    end
  end
  return labels
end

function M.parse_members(body)
  local data, err = list_body(body)
  if not data then
    return nil, err
  end
  local members = {}
  for _, item in ipairs(data) do
    local id = type(item) == "table" and tonumber(item.id) or nil
    local username = type(item) == "table" and text_field(item.username) or ""
    if id and username ~= "" then
      members[#members + 1] = { id = id, username = username }
    end
  end
  return members
end

function M.parse_milestones(body)
  local data, err = list_body(body)
  if not data then
    return nil, err
  end
  local milestones = {}
  for _, item in ipairs(data) do
    local id = type(item) == "table" and tonumber(item.id) or nil
    local title = type(item) == "table" and text_field(item.title) or ""
    if id and title ~= "" then
      milestones[#milestones + 1] = { id = id, title = title }
    end
  end
  return milestones
end

function M.parse_branch_names(body)
  local data, err = list_body(body)
  if not data then
    return nil, err
  end
  local names = {}
  for _, item in ipairs(data) do
    local name = type(item) == "table" and text_field(item.name) or ""
    if name ~= "" then
      names[#names + 1] = name
    end
  end
  return names
end

function M.discussion_body(text, position)
  if type(text) ~= "string" or text:gsub("%s", "") == "" then
    return nil
  end
  if type(position) ~= "table" then
    return nil
  end
  local base = text_field(position.base_sha)
  local start_sha = text_field(position.start_sha)
  local head = text_field(position.head_sha)
  if base == "" or start_sha == "" or head == "" then
    return nil
  end
  local old_path = text_field(position.old_path)
  local new_path = text_field(position.new_path)
  if old_path == "" then
    old_path = new_path
  end
  if new_path == "" then
    new_path = old_path
  end
  if old_path == "" then
    return nil
  end
  local pos = {
    position_type = "text",
    base_sha = base,
    start_sha = start_sha,
    head_sha = head,
    old_path = old_path,
    new_path = new_path,
  }
  local old_line = line_no(position.old_line)
  local new_line = line_no(position.new_line)
  if old_line then
    pos.old_line = old_line
  end
  if new_line then
    pos.new_line = new_line
  end
  if not old_line and not new_line then
    return nil
  end
  return vim.json.encode({
    body = text,
    position = pos,
  })
end

function M.parse_discussion(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  local note = data
  if type(data.notes) == "table" then
    note = data.notes[1]
  end
  if type(note) ~= "table" then
    return nil, "Bad GitLab response"
  end
  return M.parse_note(vim.json.encode(note))
end

function M.job_trace_path(project, job_id)
  return "/projects/" .. M.project_id(project) .. "/jobs/" .. tostring(job_id) .. "/trace"
end

local function strip_ansi(text)
  text = text:gsub("\27%[[0-9;:]*[A-Za-z]", "")
  text = text:gsub("\27%].-\7", "")
  text = text:gsub("\27.", "")
  return text
end

local function redact(text, token)
  if not text or text == "" or not token or token == "" then
    return text or ""
  end
  if not text:find(token, 1, true) then
    return text
  end
  local parts = {}
  local i = 1
  while true do
    local from, to = text:find(token, i, true)
    if not from then
      parts[#parts + 1] = text:sub(i)
      break
    end
    parts[#parts + 1] = text:sub(i, from - 1)
    parts[#parts + 1] = "****"
    i = to + 1
  end
  return table.concat(parts)
end

local function short_stamp(datetime)
  local month, day, hour, minute, second = datetime:match("^%d%d%d%d%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)")
  if not month then
    return ""
  end
  return month .. "-" .. day .. " " .. hour .. ":" .. minute .. ":" .. second
end

local function timestamp_header(line)
  if #line < 32 then
    return nil
  end
  local dt = line:sub(1, 27)
  if not dt:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d%.%d%d%d%d%d%dZ$") then
    return nil
  end
  if line:sub(28, 28) ~= " " then
    return nil
  end
  if not line:sub(29, 30):match("^%x%x$") then
    return nil
  end
  local stream = line:sub(31, 31)
  if stream ~= "E" and stream ~= "O" then
    return nil
  end
  local flag = line:sub(32, 32)
  if flag ~= "+" and flag ~= " " then
    return nil
  end
  return {
    time = short_stamp(dt),
    stream = stream,
    append = flag == "+",
    payload = line:sub(33),
  }
end

local function split_lines(text)
  local lines = {}
  local i = 1
  while i <= #text do
    local nl = text:find("\n", i, true)
    if not nl then
      lines[#lines + 1] = text:sub(i)
      break
    end
    lines[#lines + 1] = text:sub(i, nl - 1)
    i = nl + 1
  end
  return lines
end

local function logical_lines(raw)
  local first
  for _, line in ipairs(raw) do
    if line ~= "" then
      first = line
      break
    end
  end
  local timed = first and timestamp_header(first) ~= nil
  local out = {}
  local cur
  local function push()
    if cur then
      out[#out + 1] = cur
      cur = nil
    end
  end
  for _, line in ipairs(raw) do
    local header = timed and timestamp_header(line) or nil
    if header and header.append and cur then
      cur.payload = cur.payload .. header.payload
      if header.time ~= "" then
        cur.time = header.time
      end
      if header.stream ~= "" then
        cur.stream = header.stream
      end
    else
      push()
      if header then
        cur = {
          time = header.time,
          stream = header.stream,
          payload = header.payload,
        }
      else
        cur = { time = "", stream = "", payload = line }
      end
    end
  end
  push()
  return out
end

local function section_at(payload, i)
  if payload:sub(i, i + 7) ~= "section_" then
    return nil
  end
  if i > 1 and payload:sub(i - 1, i - 1):match("[%w_]") then
    return nil
  end
  local rest = payload:sub(i)
  local _, name, tail = rest:match("^section_start:(%d+):([%w_.%-]+)()")
  if name and tail then
    return "start", name, i + tail - 1
  end
  _, name, tail = rest:match("^section_end:(%d+):([%w_.%-]+)()")
  if name and tail then
    return "end", name, i + tail - 1
  end
end

local function section_label(name, header)
  if header and header:match("%S") then
    return header
  end
  return (name or ""):gsub("[_.%-]+", " ")
end

local function parse_entries(entries)
  local acc = {}
  local stack = {}
  local next_block = 0

  local function current()
    return stack[#stack]
  end

  for _, entry in ipairs(entries) do
    local payload = entry.payload or ""
    local buf = ""
    local i = 1

    local function emit(kind, text, sec)
      if kind ~= "header" and text == "" then
        return
      end
      local depth = 0
      local block = 0
      local section = ""
      if sec then
        depth = sec.depth
        block = sec.block
        section = sec.name or ""
      end
      acc[#acc + 1] = {
        text = text,
        time = entry.time or "",
        stream = entry.stream or "",
        kind = kind,
        section = section,
        depth = depth,
        block = block,
      }
    end

    local function finish(closing)
      local sec = current()
      if sec and sec.fresh then
        if buf ~= "" or not closing then
          emit("header", section_label(sec.name, buf), sec)
        end
        sec.fresh = false
        buf = ""
        return
      end
      if buf ~= "" then
        emit("line", buf, sec)
      end
      buf = ""
    end

    local function close_named(name)
      for n = #stack, 1, -1 do
        if stack[n].name == name then
          for k = #stack, n, -1 do
            stack[k] = nil
          end
          return
        end
      end
    end

    while i <= #payload do
      local action, name, nxt = section_at(payload, i)
      if action and nxt and nxt > i then
        if action == "start" then
          finish(false)
          local parent = current()
          local block = parent and parent.block or (next_block + 1)
          if not parent then
            next_block = block
          end
          local depth = parent and (parent.depth + 1) or 1
          stack[#stack + 1] = {
            name = name,
            depth = depth,
            block = block,
            fresh = true,
          }
        else
          finish(true)
          close_named(name)
        end
        i = nxt
      elseif payload:sub(i, i) == "\r" then
        buf = ""
        i = i + 1
      else
        local stop = #payload + 1
        local cr = payload:find("\r", i, true)
        if cr and cr < stop then
          stop = cr
        end
        local marker_at = payload:find("section_", i, true)
        if marker_at and marker_at < stop and section_at(payload, marker_at) then
          stop = marker_at
        end
        if stop <= i then
          buf = buf .. payload:sub(i, i)
          i = i + 1
        else
          buf = buf .. payload:sub(i, stop - 1)
          i = stop
        end
      end
    end
    finish(false)
  end
  return acc
end

local function is_shell_command(text)
  return type(text) == "string" and (text:match("^%s*%$%s") ~= nil or text:match("^%s*%$$") ~= nil)
end

local function mark_commands(lines)
  local open = false
  local section = ""
  local depth = 0
  for _, line in ipairs(lines) do
    if is_shell_command(line.text) then
      line.role = "command"
      open = true
      section = line.section or ""
      depth = line.depth or 0
    elseif line.kind == "header" then
      open = false
      line.role = ""
    elseif open and (line.section or "") == section and (line.depth or 0) >= depth then
      line.role = "output"
    else
      open = false
      line.role = ""
    end
  end
end

function M.trace_lines(body, token)
  local text = strip_ansi(body or "")
  text = text:gsub("%z", "")
  text = redact(text, token)
  text = text:gsub("\r\n", "\n")
  local lines = parse_entries(logical_lines(split_lines(text)))
  mark_commands(lines)
  local limit = 400
  local truncated = false
  if #lines > limit then
    local keep = {}
    for n = #lines - limit + 1, #lines do
      keep[#keep + 1] = lines[n]
    end
    lines = keep
    truncated = true
  end
  return {
    lines = lines,
    truncated = truncated,
  }
end

function M.jobs_path(project, pipeline_id)
  return "/projects/"
    .. M.project_id(project)
    .. "/pipelines/"
    .. tostring(pipeline_id)
    .. "/jobs?per_page=100"
end

function M.parse_jobs(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  if data.id ~= nil and data[1] == nil then
    return nil, "Bad GitLab response"
  end
  local jobs = {}
  for _, item in ipairs(data) do
    if type(item) == "table" and item.id ~= nil then
      local duration = item.duration
      if type(duration) ~= "number" then
        duration = nil
      end
      jobs[#jobs + 1] = {
        id = item.id,
        name = item.name or "",
        stage = item.stage or "",
        status = item.status or "",
        duration = duration,
        failure_reason = item.failure_reason or "",
      }
    end
  end
  table.sort(jobs, function(a, b)
    return (a.id or 0) < (b.id or 0)
  end)
  jobs.truncated = #data >= 100
  return jobs
end

local function pipeline_kind(source, ref)
  source = text_field(source)
  ref = text_field(ref)
  if ref:match("^refs/merge%-requests/%d+/train$") then
    return "merge train"
  end
  if ref:match("^refs/merge%-requests/%d+/merge$") then
    return "merged results"
  end
  if source == "merge_request_event" or ref:match("^refs/merge%-requests/%d+/head$") then
    return "merge request"
  end
  if source == "push" then
    return "branch"
  end
  if source == "web" then
    return "web"
  end
  if source == "schedule" then
    return "schedule"
  end
  if source == "trigger" then
    return "trigger"
  end
  if source == "api" then
    return "api"
  end
  if source == "parent_pipeline" then
    return "parent"
  end
  if source == "pipeline" then
    return "child"
  end
  if source == "" then
    return ""
  end
  return (source:gsub("_", " "))
end

local function pipeline_user(user)
  if type(user) == "string" then
    return user
  end
  if type(user) ~= "table" then
    return ""
  end
  local name = text_field(user.username)
  if name == "" then
    name = text_field(user.name)
  end
  return name
end

local function pipeline_coverage(value)
  if type(value) == "number" then
    return tostring(value)
  end
  return text_field(value)
end

function M.parse_pipelines(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  if data.id ~= nil and data[1] == nil then
    return nil, "Bad GitLab response"
  end
  local lines = {}
  for _, item in ipairs(data) do
    if type(item) == "table" then
      local ref = text_field(item.ref)
      local source = text_field(item.source)
      local took = item.duration
      if type(took) ~= "number" then
        took = nil
      end
      lines[#lines + 1] = {
        id = item.id,
        status = text_field(item.status),
        sha = short_sha(type(item.sha) == "string" and item.sha or ""),
        ref = ref,
        source = source,
        kind = pipeline_kind(source, ref),
        created_at = text_field(item.created_at),
        updated_at = text_field(item.updated_at),
        duration = took,
        user = pipeline_user(item.user),
        coverage = pipeline_coverage(item.coverage),
        name = text_field(item.name),
      }
    end
  end
  return lines
end

local function shorten(text, limit)
  text = (text or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if vim.fn.strchars(text) <= limit then
    return text
  end
  return vim.fn.strcharpart(text, 0, limit - 3) .. "..."
end

function M.summarize_discussions(body)
  local data, err = decode_json(body)
  if not data then
    return nil, err
  end
  local message = api_message(data)
  if message then
    return nil, message
  end
  local notes = 0
  local unresolved = 0
  local snippets = {}
  local items = {}
  for _, disc in ipairs(data) do
    if type(disc) == "table" then
      local has_resolvable = false
      local has_unresolved = false
      for _, note in ipairs(disc.notes or {}) do
        if type(note) == "table" and not note.system then
          notes = notes + 1
          if note.resolvable then
            has_resolvable = true
            if not note.resolved then
              has_unresolved = true
            end
          end
          local author = ""
          if type(note.author) == "table" then
            author = text_field(note.author.username)
            if author == "" then
              author = text_field(note.author.name)
            end
          end
          local at = text_field(note.created_at)
          local body = text_field(note.body)
          local text = shorten(body, 80)
          if text ~= "" then
            snippets[#snippets + 1] = {
              author = author,
              text = text,
              at = at,
            }
          end
          if body ~= "" then
            local row = {
              id = note.id,
              author = author,
              text = body,
              at = at,
              resolvable = note.resolvable == true,
              resolved = note.resolved == true,
            }
            local pos = note_position(note.position)
            if pos then
              row.position = pos
            end
            items[#items + 1] = row
          end
        end
      end
      if has_resolvable and has_unresolved then
        unresolved = unresolved + 1
      end
    end
  end
  table.sort(snippets, function(a, b)
    return (a.at or "") > (b.at or "")
  end)
  table.sort(items, function(a, b)
    return (a.at or "") < (b.at or "")
  end)
  local keep = {}
  local limit = math.min(5, #snippets)
  for i = 1, limit do
    keep[i] = {
      author = snippets[i].author,
      text = snippets[i].text,
    }
  end
  return {
    notes = notes,
    unresolved = unresolved,
    snippets = keep,
    items = items,
    truncated = #data >= 100,
  }
end

function M.ref_pipelines_path(project, ref)
  return "/projects/" .. M.project_id(project) .. "/pipelines?per_page=10&ref=" .. M.project_id(ref)
end

local function git_text(args, cb)
  vim.system(args, { text = true }, function(obj)
    vim.schedule(function()
      if not obj or obj.code ~= 0 then
        cb(nil)
        return
      end
      local text = (obj.stdout or ""):gsub("%s+$", "")
      if text == "" then
        cb(nil)
        return
      end
      cb(text)
    end)
  end)
end

function M.discover(cb)
  git_text({ "git", "rev-parse", "--show-toplevel" }, function(root)
    if not root then
      cb(nil, "Not a git repository")
      return
    end
    git_text({ "git", "-C", root, "remote", "get-url", "origin" }, function(url)
      if not url then
        cb(nil, "No origin remote")
        return
      end
      local project = M.project_from_remote(url)
      if not project then
        cb(nil, "Not a GitLab project")
        return
      end
      git_text({ "git", "-C", root, "rev-parse", "--abbrev-ref", "HEAD" }, function(branch)
        if branch == "" or branch == "HEAD" then
          branch = nil
        end
        M.resolve_token(project.host, function(token)
          if not token or token == "" then
            cb(nil, "No GitLab token")
            return
          end
          cb({
            root = root,
            host = project.host,
            project = project.path,
            token = token,
            branch = branch,
          })
        end)
      end)
    end)
  end)
end

function M.running_count(mrs)
  local n = 0
  for _, mr in ipairs(mrs or {}) do
    local status = mr.pipeline and mr.pipeline.status or ""
    if RUNNING[status] then
      n = n + 1
    end
  end
  return n
end

return M
