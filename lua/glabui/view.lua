local M = {}

local GLYPH = {
  success = "✓",
  failed = "✗",
  running = "●",
  pending = "○",
  created = "○",
  preparing = "○",
  waiting_for_resource = "○",
  scheduled = "○",
  canceled = "·",
  skipped = "·",
  manual = "·",
}

local RUN_HL = {
  running = true,
  pending = true,
  created = true,
  preparing = true,
  waiting_for_resource = true,
  scheduled = true,
}

function M.glyph(status)
  return GLYPH[status or ""] or "·"
end

function M.glyph_group(status)
  if status == "success" then
    return "GlabUIOk"
  end
  if status == "failed" then
    return "GlabUIFail"
  end
  if RUN_HL[status or ""] then
    return "GlabUIRun"
  end
  return "GlabUIDim"
end

local TABS = { "mrs", "issues", "pipes", "branches" }
local TAB_LABEL = {
  mrs = "mrs",
  issues = "issues",
  pipes = "pipelines",
  branches = "branches",
}

function M.tab(state)
  local name = state and state.tab or "mrs"
  for _, item in ipairs(TABS) do
    if item == name then
      return name
    end
  end
  return "mrs"
end

local function row_blob(tab, row)
  if tab == "pipes" then
    return tostring(row.id or "") .. " " .. (row.ref or "") .. " " .. (row.status or "") .. " " .. (row.sha or "")
  end
  if tab == "branches" then
    return (row.name or "") .. " " .. (row.sha or "")
  end
  return tostring(row.iid or "") .. " " .. (row.title or "") .. " " .. (row.author or "")
end

function M.rows(state)
  state = state or {}
  local tab = M.tab(state)
  local all
  if tab == "issues" then
    all = state.issues or {}
  elseif tab == "pipes" then
    all = state.pipelines or {}
  elseif tab == "branches" then
    all = state.branches or {}
  else
    all = state.mrs or {}
  end
  local query = state.query
  if type(query) ~= "string" or query == "" then
    return all
  end
  query = query:lower()
  local out = {}
  for _, row in ipairs(all) do
    if row_blob(tab, row):lower():find(query, 1, true) then
      out[#out + 1] = row
    end
  end
  return out
end

local function clip(text, width)
  text = text or ""
  if width < 1 then
    return ""
  end
  if vim.fn.strdisplaywidth(text) <= width then
    return text
  end
  if width == 1 then
    return vim.fn.strcharpart(text, 0, 1)
  end
  local cut = text
  while cut ~= "" and vim.fn.strdisplaywidth(cut) > width - 1 do
    cut = vim.fn.strcharpart(cut, 0, vim.fn.strchars(cut) - 1)
  end
  return cut .. "…"
end

local function duration(seconds)
  if type(seconds) ~= "number" then
    return ""
  end
  local s = math.floor(seconds + 0.5)
  if s < 0 then
    s = 0
  end
  if s < 60 then
    return tostring(s) .. "s"
  end
  local m = math.floor(s / 60)
  s = s % 60
  if m < 60 then
    return string.format("%dm%02ds", m, s)
  end
  local h = math.floor(m / 60)
  m = m % 60
  return string.format("%dh%02dm", h, m)
end

local function pane(width, height)
  local lines = {}
  local highlights = {}
  local function add(text, hls)
    if #lines >= height then
      return false
    end
    local line = clip(text or "", width)
    lines[#lines + 1] = line
    local row = #lines - 1
    for _, hl in ipairs(hls or {}) do
      local col = hl.col or 0
      if col < 0 then
        col = 0
      end
      local end_col = hl.end_col or #line
      if end_col < 0 or end_col > #line then
        end_col = #line
      end
      if col < end_col then
        highlights[#highlights + 1] = {
          line = row,
          col = col,
          end_col = end_col,
          group = hl.group,
        }
      end
    end
    return true
  end
  return {
    add = add,
    lines = lines,
    highlights = highlights,
  }
end

local function finish(block, cursor)
  if #block.lines == 0 then
    block.lines[1] = ""
  end
  if not cursor or cursor < 1 then
    cursor = 1
  end
  if cursor > #block.lines then
    cursor = #block.lines
  end
  return {
    lines = block.lines,
    highlights = block.highlights,
    cursor = cursor,
  }
end

local function short_ref(ref)
  if type(ref) ~= "string" or ref == "" then
    return ""
  end
  local iid, what = ref:match("^refs/merge%-requests/(%d+)/(%w+)$")
  if iid then
    return "!" .. iid .. " " .. what
  end
  return ref
end

local function coverage_label(value)
  if type(value) ~= "string" or value == "" then
    return ""
  end
  if value:find("%", 1, true) then
    return value
  end
  return value .. "%"
end

local function glyph_hl(text, glyph, status)
  local at = text:find(glyph, 1, true)
  if not at then
    return nil
  end
  return {
    col = at - 1,
    end_col = at - 1 + #glyph,
    group = M.glyph_group(status),
  }
end

local function tab_line(tab)
  local parts = {}
  local hls = {}
  local col = 0
  for _, name in ipairs(TABS) do
    local label = TAB_LABEL[name]
    local group = name == tab and "GlabUIHeader" or "GlabUIDim"
    hls[#hls + 1] = { col = col, end_col = col + #label, group = group }
    parts[#parts + 1] = label
    col = col + #label + 2
  end
  return table.concat(parts, "  "), hls
end

local function side_row(tab, row, picked)
  if tab == "issues" then
    local marker = picked and ">" or " "
    return string.format(" %s #%s  %s", marker, tostring(row.iid or "?"), row.title or "")
  end
  if tab == "pipes" then
    local marker = picked and ">" or " "
    local glyph = M.glyph(row.status)
    local ref = row.ref or ""
    if ref == "" then
      ref = "-"
    end
    return string.format(" %s %s #%-6s %s", marker, glyph, tostring(row.id or "?"), ref), glyph, row.status
  end
  if tab == "branches" then
    local marker = picked and ">" or " "
    local head = row.head and "*" or " "
    local sha = row.sha or ""
    if #sha > 8 then
      sha = sha:sub(1, 8)
    end
    return string.format(" %s %s %-16s %s", marker, head, row.name or "", sha)
  end
  local status = row.pipeline and row.pipeline.status or ""
  local glyph = M.glyph(status)
  local iid = "!" .. tostring(row.iid or "?")
  if row.draft then
    iid = iid .. " draft"
  end
  local marker = picked and ">" or " "
  return string.format(" %s %s %-12s %s", marker, glyph, iid, row.title or ""), glyph, status
end

local function build_side(state, width, height)
  local block = pane(width, height)
  local add = block.add
  local focus = state.focus or "side"
  local tab = M.tab(state)
  local rows = M.rows(state)
  local selected = state.selected or 1
  if selected < 1 then
    selected = 1
  end
  if #rows > 0 and selected > #rows then
    selected = #rows
  end

  local host = state.host or ""
  if host == "" then
    host = "…"
  end
  add(host, { { col = 0, end_col = -1, group = "GlabUITitle" } })
  local project = state.project or ""
  if project ~= "" then
    add(project, { { col = 0, end_col = -1, group = "GlabUIHeader" } })
  end
  local labels, tab_hls = tab_line(tab)
  add(labels, tab_hls)
  local full = tab == "mrs" and #(state.mrs or {}) or #rows
  if state.loading and #rows == 0 and not state.error then
    add("loading…", { { col = 0, end_col = -1, group = "GlabUIDim" } })
  elseif state.error and state.error ~= "" and #rows == 0 then
    add(state.error, { { col = 0, end_col = -1, group = "GlabUIFail" } })
  elseif tab == "mrs" then
    add("open " .. tostring(full) .. "    running " .. tostring(state.running or 0))
  else
    add(TAB_LABEL[tab] .. " " .. tostring(#rows))
  end
  if type(state.query) == "string" and state.query ~= "" then
    add("filter " .. state.query, { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  add("")

  local cursor
  local empty = {
    mrs = "no open merge requests",
    issues = "no open issues",
    pipes = "no pipelines",
    branches = "no branches",
  }
  if state.loading and #rows == 0 then
    add("loading…", { { col = 0, end_col = -1, group = "GlabUIDim" } })
  elseif #rows == 0 then
    add(empty[tab] or "none", { { col = 0, end_col = -1, group = "GlabUIDim" } })
  else
    local budget = height - #block.lines - 2
    if budget < 3 then
      budget = 3
    end
    local start_at = 1
    if #rows > budget then
      start_at = selected - math.floor(budget / 2)
      if start_at < 1 then
        start_at = 1
      end
      if start_at + budget - 1 > #rows then
        start_at = #rows - budget + 1
      end
    end
    local last = math.min(#rows, start_at + budget - 1)
    for i = start_at, last do
      local row = rows[i]
      local text, glyph, status = side_row(tab, row, i == selected)
      local hls = {}
      if i == selected and focus ~= "body" then
        hls[#hls + 1] = { col = 0, end_col = -1, group = "GlabUISelect" }
      end
      if tab == "mrs" and row.draft then
        hls[#hls + 1] = { col = 0, end_col = -1, group = "GlabUIDim" }
      elseif glyph then
        local hl = glyph_hl(text, glyph, status)
        if hl then
          hls[#hls + 1] = hl
        end
      end
      if not add(text, hls) then
        break
      end
      if i == selected then
        cursor = #block.lines
      end
    end
    if last < #rows then
      add("… " .. tostring(#rows - last) .. " more", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    end
  end
  if state.error and state.error ~= "" and #rows > 0 and #block.lines < height then
    add("")
    add(state.error, { { col = 0, end_col = -1, group = "GlabUIFail" } })
  end
  if #block.lines < height then
    add("j/k move   o browser   l open", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    add("d review   tab tabs   / filter   g jump   q close", { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  return finish(block, cursor)
end

local function short_time(value)
  if type(value) ~= "string" or value == "" then
    return ""
  end
  local year, month, day, hour, minute = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d)")
  if year then
    return year .. "-" .. month .. "-" .. day .. " " .. hour .. ":" .. minute
  end
  year, month, day = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
  if year then
    return year .. "-" .. month .. "-" .. day
  end
  return value
end

local function inline_md(text)
  text = text:gsub("<[^>]+>", "")
  text = text:gsub("!%[([^%]]*)%]%([^)]+%)", "%1")
  text = text:gsub("%[([^%]]+)%]%(([^)]+)%)", function(label, url)
    if label == url then
      return label
    end
    return label .. " (" .. url .. ")"
  end)
  text = text:gsub("%*%*(.-)%*%*", "%1")
  text = text:gsub("__(.-)__", "%1")
  text = text:gsub("%*(.-)%*", "%1")
  text = text:gsub("`([^`]+)`", "%1")
  return text
end

local function take_width(text, width)
  if width < 1 then
    width = 1
  end
  local count = vim.fn.strchars(text)
  local acc = ""
  local index = 0
  local space_at = nil
  while index < count do
    local char = vim.fn.strcharpart(text, index, 1)
    if vim.fn.strdisplaywidth(acc .. char) > width then
      break
    end
    acc = acc .. char
    index = index + 1
    if char == " " then
      space_at = index
    end
  end
  if index == 0 then
    return vim.fn.strcharpart(text, 0, 1), vim.fn.strcharpart(text, 1)
  end
  if index < count and space_at and space_at > 1 then
    local head = vim.fn.strcharpart(text, 0, space_at):gsub("%s+$", "")
    local tail = vim.fn.strcharpart(text, space_at):gsub("^%s+", "")
    if head ~= "" then
      return head, tail
    end
  end
  return acc, vim.fn.strcharpart(text, index):gsub("^%s+", "")
end

local function wrap_row(text, width, prefix)
  local rows = {}
  local pad = prefix or ""
  local room = width - vim.fn.strdisplaywidth(pad)
  if room < 8 then
    room = 8
  end
  local rest = text or ""
  if rest == "" then
    rows[1] = pad
    return rows
  end
  local first = true
  while rest ~= "" do
    local lead = pad
    if not first then
      lead = string.rep(" ", vim.fn.strdisplaywidth(pad))
    end
    first = false
    if vim.fn.strdisplaywidth(rest) <= room then
      rows[#rows + 1] = lead .. rest
      break
    end
    local head, tail = take_width(rest, room)
    if head == "" then
      break
    end
    rows[#rows + 1] = lead .. head
    if tail == rest then
      break
    end
    rest = tail
  end
  return rows
end

local function render_markdown(src, width)
  local rows = {}
  local function emit(text, group)
    rows[#rows + 1] = { text = text, group = group }
  end
  local function emit_wrapped(text, group, prefix)
    for _, line in ipairs(wrap_row(text, width, prefix)) do
      emit(line, group)
    end
  end
  local function blank()
    if #rows == 0 or rows[#rows].text ~= "" then
      emit("", nil)
    end
  end
  local para = {}
  local function flush()
    if #para == 0 then
      return
    end
    local text = inline_md(table.concat(para, " "))
    text = text:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    para = {}
    if text ~= "" then
      emit_wrapped(text, nil, "")
    end
  end
  local in_code = false
  local i = 1
  local text = src or ""
  while i <= #text + 1 do
    local nl = text:find("\n", i, true)
    local line
    if not nl then
      if i > #text then
        break
      end
      line = text:sub(i)
      i = #text + 2
    else
      line = text:sub(i, nl - 1)
      i = nl + 1
    end
    line = line:gsub("\r$", "")
    if line:match("^%s*```") or line:match("^%s*~~~") then
      flush()
      in_code = not in_code
    elseif in_code then
      emit_wrapped(line, "GlabUIDim", "  ")
    else
      local hashes, heading = line:match("^(#+)%s+(.*)$")
      local quote = line:match("^>%s?(.*)$")
      local bullet = line:match("^%s*[-*+]%s+(.*)$")
      local number, item = line:match("^%s*(%d+)[.)]%s+(.*)$")
      local rule = line:match("^%s*([-*_])%1%1+%s*$")
      if line:match("^%s*$") then
        flush()
        blank()
      elseif hashes then
        flush()
        blank()
        local group = #hashes <= 1 and "GlabUITitle" or "GlabUIHeader"
        emit_wrapped(inline_md(heading), group, "")
      elseif rule then
        flush()
        local n = math.min(math.max(width, 4), 24)
        emit(string.rep("─", n), "GlabUIDim")
      elseif quote then
        flush()
        emit_wrapped(inline_md(quote), "GlabUIDim", "│ ")
      elseif bullet then
        flush()
        emit_wrapped(inline_md(bullet), nil, "• ")
      elseif number then
        flush()
        emit_wrapped(inline_md(item), nil, number .. ". ")
      else
        para[#para + 1] = line
      end
    end
  end
  flush()
  return rows
end

local function add_markdown(add, src, width)
  for _, row in ipairs(render_markdown(src, width)) do
    local hls = nil
    if row.group then
      hls = { { col = 0, end_col = -1, group = row.group } }
    end
    if not add(row.text, hls) then
      return false
    end
  end
  return true
end

local LOG_COLORS = 5

local function add_log_line(add, line)
  if type(line) ~= "table" then
    return add(line)
  end
  local role = line.role or ""
  local text = line.text or ""
  if role == "output" then
    text = "  " .. text
  end
  local time = line.time or ""
  local block = line.block or 0
  if block < 1 and time == "" and role == "" then
    return add(text)
  end
  local depth = line.depth or 0
  local pad = string.rep("  ", math.max(depth - 1, 0))
  local mark = "  "
  if block > 0 then
    mark = line.kind == "header" and "▸ " or "│ "
  end
  local prefix = pad .. mark
  local gap = time ~= "" and "  " or ""
  local shown = prefix .. time .. gap .. text
  local text_col = #prefix + #time + #gap
  local hls = {}
  if block > 0 then
    local n = ((block - 1) % LOG_COLORS) + 1
    local mark_group = line.kind == "header" and ("GlabUILogHead" .. n) or ("GlabUILog" .. n)
    hls[#hls + 1] = { col = #pad, end_col = #prefix, group = mark_group }
    if line.kind == "header" and role ~= "command" then
      hls[#hls + 1] = { col = text_col, end_col = -1, group = mark_group }
    end
  end
  if time ~= "" then
    hls[#hls + 1] = { col = #prefix, end_col = #prefix + #time, group = "GlabUIDim" }
  end
  if role == "command" then
    hls[#hls + 1] = { col = text_col, end_col = -1, group = "GlabUILogCmd" }
  elseif role == "output" and line.stream ~= "E" then
    hls[#hls + 1] = { col = text_col, end_col = -1, group = "GlabUILogOut" }
  end
  if line.stream == "E" and line.kind ~= "header" then
    hls[#hls + 1] = { col = text_col, end_col = -1, group = "GlabUIFail" }
  end
  return add(shown, hls)
end

local function build_issue(state, width, height)
  local block = pane(width, height)
  local add = block.add
  local rows = M.rows(state)
  local at = state.selected or 1
  local issue = rows[at]
  if not issue then
    add("l opens the selected issue", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    return finish(block, 1)
  end
  add(
    "#" .. tostring(issue.iid or "") .. "  " .. (issue.title or ""),
    { { col = 0, end_col = -1, group = "GlabUITitle" } }
  )
  local meta = issue.author or ""
  local updated = short_time(issue.updated_at)
  if updated ~= "" then
    meta = meta == "" and ("updated " .. updated) or (meta .. "  updated " .. updated)
  end
  if meta ~= "" then
    add(meta, { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  add("")
  local description = issue.description or ""
  if description == "" then
    add("No description", { { col = 0, end_col = -1, group = "GlabUIDim" } })
  else
    add_markdown(add, description, width)
  end
  if #block.lines < height then
    add("j/k read   o browser   h list", { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  return finish(block, 1)
end

local function build_branch(state, width, height)
  local block = pane(width, height)
  local add = block.add
  local rows = M.rows(state)
  local row = rows[state.selected or 1]
  if not row then
    add("d reviews the selected branch", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    return finish(block, 1)
  end
  local head = row.head and "  HEAD" or ""
  add((row.name or "") .. head, { { col = 0, end_col = -1, group = "GlabUITitle" } })
  local sha = row.sha or ""
  if sha ~= "" then
    add(sha, { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  if #block.lines < height then
    add("d review   h list", { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  return finish(block, 1)
end

local function build_pipes(state, width, height)
  local block = pane(width, height)
  local add = block.add
  local focus = state.focus or "side"
  local pipe_state = state.pipe
  if pipe_state and pipe_state.section == "log" then
    local log = pipe_state.log or {}
    local name = log.name or ""
    local stage = log.stage or ""
    local head = name
    if stage ~= "" then
      head = stage .. "  " .. head
    end
    if log.status and log.status ~= "" then
      head = M.glyph(log.status) .. "  " .. head
    end
    add(head, { { col = 0, end_col = -1, group = "GlabUITitle" } })
    local label = "log"
    if log.truncated then
      label = label .. "  (last 400 lines)"
    end
    add(label, { { col = 0, end_col = -1, group = "GlabUIHeader" } })
    local cursor = #block.lines
    if log.loading then
      add("  loading…", { { col = 2, end_col = -1, group = "GlabUIDim" } })
    elseif log.error and log.error ~= "" then
      add("  " .. log.error, { { col = 2, end_col = -1, group = "GlabUIFail" } })
    elseif not log.lines or #log.lines == 0 then
      add("  no log", { { col = 2, end_col = -1, group = "GlabUIDim" } })
    else
      for _, line in ipairs(log.lines) do
        if not add_log_line(add, line) then
          break
        end
        cursor = #block.lines
      end
    end
    if #block.lines < height then
      add("j/k scroll   h back", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    end
    return finish(block, cursor)
  end
  if pipe_state and pipe_state.section == "jobs" then
    local pipe = pipe_state.pipe or {}
    add(
      "#" .. tostring(pipe.id or "") .. "  " .. (pipe.ref or ""),
      { { col = 0, end_col = -1, group = "GlabUITitle" } }
    )
    local jobs = pipe_state.jobs or {}
    local job_at = pipe_state.job_at or 1
    if job_at < 1 then
      job_at = 1
    end
    if #jobs > 0 and job_at > #jobs then
      job_at = #jobs
    end
    add("jobs", { { col = 0, end_col = -1, group = "GlabUIHeader" } })
    local cursor = #block.lines
    if pipe_state.jobs_loading then
      add("  loading…", { { col = 2, end_col = -1, group = "GlabUIDim" } })
    elseif pipe_state.jobs_error and pipe_state.jobs_error ~= "" then
      add("  " .. pipe_state.jobs_error, { { col = 2, end_col = -1, group = "GlabUIFail" } })
    elseif #jobs == 0 then
      add("  none", { { col = 2, end_col = -1, group = "GlabUIDim" } })
    else
      for i, job in ipairs(jobs) do
        local glyph = M.glyph(job.status)
        local extra = duration(job.duration)
        if job.status == "failed" and job.failure_reason and job.failure_reason ~= "" then
          extra = job.failure_reason
        end
        local stage = job.stage or ""
        if stage == "" then
          stage = "-"
        end
        local marker = i == job_at and ">" or " "
        local text = string.format("%s %s %s  %s", marker, glyph, stage, job.name or "")
        if extra ~= "" then
          text = text .. "  " .. extra
        end
        local hls = {}
        if i == job_at and focus == "body" then
          hls[#hls + 1] = { col = 0, end_col = -1, group = "GlabUISelect" }
        end
        local hl = glyph_hl(text, glyph, job.status)
        if hl then
          hls[#hls + 1] = hl
        end
        if not add(text, hls) then
          break
        end
        if i == job_at then
          cursor = #block.lines
        end
      end
    end
    if #block.lines < height then
      add("j/k job   enter log   h back", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    end
    return finish(block, cursor)
  end
  local rows = M.rows(state)
  local pipe = rows[state.selected or 1]
  if not pipe then
    add("l opens the selected pipeline", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    return finish(block, 1)
  end
  local glyph = M.glyph(pipe.status)
  add(glyph .. "  #" .. tostring(pipe.id or "") .. "  " .. (pipe.status or ""), {
    { col = 0, end_col = #glyph, group = M.glyph_group(pipe.status) },
  })
  if pipe.ref and pipe.ref ~= "" then
    add(pipe.ref)
  end
  local sha = pipe.sha or ""
  if sha ~= "" then
    add(sha, { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  local when = short_time(pipe.created_at)
  if when ~= "" then
    add(when, { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  if #block.lines < height then
    add("l jobs   h list", { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  return finish(block, 1)
end

local function build_content(state, width, height)
  local tab = M.tab(state)
  if tab == "issues" then
    return build_issue(state, width, height)
  end
  if tab == "branches" then
    return build_branch(state, width, height)
  end
  if tab == "pipes" then
    return build_pipes(state, width, height)
  end
  local block = pane(width, height)
  local add = block.add
  local focus = state.focus or "side"
  local detail = state.detail
  if not detail then
    if state.error and state.error ~= "" and #(state.mrs or {}) == 0 then
      add(state.error, { { col = 0, end_col = -1, group = "GlabUIFail" } })
    end
    add("l opens the selected merge request", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    return finish(block, 1)
  end

  local section = detail.section or "pipes"
  if section == "notes" then
    local comments = detail.comments or {}
    local thread = comments.items
    if type(thread) ~= "table" or #thread == 0 then
      thread = comments.snippets or {}
    end
    local note_at = detail.note_at or 1
    if note_at < 1 then
      note_at = 1
    end
    if #thread > 0 and note_at > #thread then
      note_at = #thread
    end
    local note = thread[note_at] or {}
    local label = "comment"
    if #thread > 0 then
      label = string.format("comment  %d/%d", note_at, #thread)
    end
    add(label, { { col = 0, end_col = -1, group = "GlabUIHeader" } })
    local meta = note.author or ""
    local at = short_time(note.at or note.created_at)
    if at ~= "" then
      meta = meta == "" and at or (meta .. "  " .. at)
    end
    if note.resolvable and not note.resolved then
      meta = meta .. "  unresolved"
    end
    local cursor = 1
    if meta ~= "" then
      add(meta, { { col = 0, end_col = -1, group = "GlabUITitle" } })
      cursor = #block.lines
    end
    add("")
    local body = note.text or ""
    if body == "" then
      body = note.body or ""
    end
    if body == "" then
      add("  none", { { col = 2, end_col = -1, group = "GlabUIDim" } })
    else
      add_markdown(add, body, width)
    end
    if #block.lines < height then
      add("j/k read   e edit   h back   c comment", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    end
    if detail.note_edge == "end" and #block.lines > 0 then
      cursor = #block.lines
    end
    return finish(block, cursor)
  end
  if section == "log" then
    local log = detail.log or {}
    local name = log.name or ""
    local stage = log.stage or ""
    local head = name
    if stage ~= "" then
      head = stage .. "  " .. head
    end
    if log.status and log.status ~= "" then
      head = M.glyph(log.status) .. "  " .. head
    end
    add(head, { { col = 0, end_col = -1, group = "GlabUITitle" } })
    local label = "log"
    if log.truncated then
      label = label .. "  (last 400 lines)"
    end
    add(label, { { col = 0, end_col = -1, group = "GlabUIHeader" } })
    local cursor = #block.lines
    if log.loading then
      add("  loading…", { { col = 2, end_col = -1, group = "GlabUIDim" } })
    elseif log.error and log.error ~= "" then
      add("  " .. log.error, { { col = 2, end_col = -1, group = "GlabUIFail" } })
    elseif not log.lines or #log.lines == 0 then
      add("  no log", { { col = 2, end_col = -1, group = "GlabUIDim" } })
    else
      for _, line in ipairs(log.lines) do
        if not add_log_line(add, line) then
          break
        end
        cursor = #block.lines
      end
    end
    if #block.lines < height then
      add("j/k scroll   h back   s generate   S regenerate   e edit   d review", { { col = 0, end_col = -1, group = "GlabUIDim" } })
    end
    return finish(block, cursor)
  end

  local mr = detail.mr or {}
  local follow = detail.follow or "pipes"
  local head = "!" .. tostring(mr.iid or detail.iid or "") .. "  " .. (mr.title or "")
  if detail.loading and not detail.pipelines and not detail.comments then
    head = head .. "  loading…"
  end
  add(head, { { col = 0, end_col = -1, group = "GlabUITitle" } })
  local title_at = #block.lines
  local who = mr.author or ""
  local source = mr.source_branch or ""
  local target = mr.target_branch or ""
  local merge = source .. " into " .. target
  if who ~= "" then
    merge = who .. " wants to merge " .. merge
  end
  add(merge)
  local opened = short_time(mr.created_at)
  local updated = short_time(mr.updated_at)
  if opened ~= "" then
    add("opened " .. opened, { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  if updated ~= "" then
    add("updated " .. updated, { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  if detail.error and detail.error ~= "" then
    add(detail.error, { { col = 0, end_col = -1, group = "GlabUIFail" } })
  end
  add("")
  add("reviewers", { { col = 0, end_col = -1, group = "GlabUIHeader" } })
  local approved = {}
  for _, name in ipairs(detail.approved or {}) do
    if type(name) == "string" and name ~= "" then
      approved[name] = true
    end
  end
  local reviewers = {}
  local seen = {}
  for _, name in ipairs(mr.reviewers or {}) do
    if type(name) == "string" and name ~= "" and not seen[name] then
      seen[name] = true
      reviewers[#reviewers + 1] = name
    end
  end
  for name in pairs(approved) do
    if not seen[name] then
      seen[name] = true
      reviewers[#reviewers + 1] = name
    end
  end
  table.sort(reviewers)
  if #reviewers == 0 then
    add("  none", { { col = 2, end_col = -1, group = "GlabUIDim" } })
  else
    for _, name in ipairs(reviewers) do
      local text = "@" .. name
      local hls = {}
      if approved[name] then
        text = text .. "  approved"
        local at = text:find("approved", 1, true)
        if at then
          hls[1] = { col = at - 1, end_col = at - 1 + #"approved", group = "GlabUIOk" }
        end
      end
      if not add(text, hls) then
        break
      end
    end
  end
  add("")
  add("summary", { { col = 0, end_col = -1, group = "GlabUIHeader" } })
  local description = mr.description or ""
  if description == "" then
    add("No description", { { col = 0, end_col = -1, group = "GlabUIDim" } })
  else
    add_markdown(add, description, width)
  end
  add("")
  local file_iid = tostring(mr.iid or detail.iid or "")
  local summary_status = ""
  if detail.draft_busy then
    summary_status = "writing…"
  elseif type(detail.draft_error) == "string" and detail.draft_error ~= "" then
    summary_status = detail.draft_error
  end
  local file_at = detail.file_at or 1
  if file_at < 1 then
    file_at = 1
  end
  if file_at > 2 then
    file_at = 2
  end
  local on_files = section == "files" and focus == "body"
  local function file_row(name, status, picked)
    local text = "  " .. name
    if status ~= "" then
      text = text .. "  " .. status
    end
    local hls = { { col = 2, end_col = -1, group = "GlabUIHeader" } }
    if picked then
      table.insert(hls, 1, { col = 0, end_col = -1, group = "GlabUISelect" })
    elseif status ~= "" then
      local at = text:find(status, 1, true)
      if at then
        local group = detail.draft_busy and "GlabUIDim" or "GlabUIFail"
        hls[#hls + 1] = { col = at - 1, end_col = -1, group = group }
      end
    end
    add(text, hls)
    return #block.lines
  end
  local summary_line = file_row("!" .. file_iid .. "/summary.md", summary_status, on_files and file_at == 1)
  local comment_line = file_row("!" .. file_iid .. "/comment.md", "", on_files and file_at == 2)
  add("")
  local comments = detail.comments or {}
  local summary = string.format("comments  %d notes, %d unresolved", comments.notes or 0, comments.unresolved or 0)
  if comments.truncated then
    summary = summary .. "  (first page)"
  end
  add(summary, { { col = 0, end_col = -1, group = "GlabUIHeader" } })
  local thread = comments.items
  if type(thread) ~= "table" or #thread == 0 then
    thread = comments.snippets or {}
  end
  local note_cursor
  local note_at = detail.note_at or 1
  if note_at < 1 then
    note_at = 1
  end
  if #thread > 0 and note_at > #thread then
    note_at = #thread
  end
  local function add_note_line(text, bg, fg)
    local hls = { { col = 0, end_col = -1, group = bg } }
    if fg then
      hls[#hls + 1] = { col = 0, end_col = -1, group = fg }
    end
    return add(text, hls)
  end
  local function add_note_body(src, mark, bg)
    local room = width - vim.fn.strdisplaywidth(mark)
    if room < 8 then
      room = width
      mark = ""
    end
    for _, row in ipairs(render_markdown(src, room)) do
      local text = mark .. (row.text or "")
      local hls = { { col = 0, end_col = -1, group = bg } }
      if row.group then
        hls[#hls + 1] = { col = #mark, end_col = -1, group = row.group }
      end
      if not add(text, hls) then
        return false
      end
    end
    return true
  end
  if #thread == 0 then
    add("  none", { { col = 2, end_col = -1, group = "GlabUIDim" } })
  else
    for i, note in ipairs(thread) do
      local meta = note.author or ""
      local at = short_time(note.at or note.created_at)
      if at ~= "" then
        meta = meta == "" and at or (meta .. "  " .. at)
      end
      if note.resolvable and not note.resolved then
        meta = meta .. "  unresolved"
      end
      local picked = section == "notes" and i == note_at
      local bg = picked and "GlabUISelect" or "GlabUINote"
      local head = "  •"
      if meta ~= "" then
        head = head .. " " .. meta
      end
      if not add_note_line(head, bg, "GlabUIHeader") then
        break
      end
      note_cursor = picked and #block.lines or note_cursor
      local body = note.text or ""
      if body == "" then
        body = note.body or ""
      end
      if body ~= "" and not add_note_body(body, "    ", bg) then
        break
      end
      if not add("") then
        break
      end
    end
  end

  local pipes = detail.pipelines or {}
  local pipe_at = detail.pipe_at or 1
  if pipe_at < 1 then
    pipe_at = 1
  end
  if #pipes > 0 and pipe_at > #pipes then
    pipe_at = #pipes
  end
  add("pipelines", { { col = 0, end_col = -1, group = "GlabUIHeader" } })
  local cursor = title_at
  if section == "files" then
    cursor = file_at == 2 and comment_line or summary_line
  elseif section == "notes" and note_cursor then
    cursor = note_cursor
  end
  if #pipes == 0 then
    add("  none", { { col = 2, end_col = -1, group = "GlabUIDim" } })
  else
    local room = height - #block.lines - 8
    if room < 3 then
      room = math.min(3, #pipes)
    end
    if room > #pipes then
      room = #pipes
    end
    local start_at = 1
    if #pipes > room then
      start_at = pipe_at - math.floor(room / 2)
      if start_at < 1 then
        start_at = 1
      end
      if start_at + room - 1 > #pipes then
        start_at = #pipes - room + 1
      end
    end
    local last = math.min(#pipes, start_at + room - 1)
    for i = start_at, last do
      local pipe = pipes[i]
      local glyph = M.glyph(pipe.status)
      local marker = i == pipe_at and ">" or " "
      local text = string.format(" %s %s  #%s", marker, glyph, tostring(pipe.id or ""))
      if pipe.kind and pipe.kind ~= "" then
        text = text .. "  " .. pipe.kind
      end
      local hls = {}
      if i == pipe_at and focus == "body" and section == "pipes" and follow ~= "page" and follow ~= "draft" then
        hls[#hls + 1] = { col = 0, end_col = -1, group = "GlabUISelect" }
      end
      local hl = glyph_hl(text, glyph, pipe.status)
      if hl then
        hls[#hls + 1] = hl
      end
      if not add(text, hls) then
        break
      end
      if section == "pipes" and follow ~= "page" and follow ~= "draft" and i == pipe_at then
        cursor = #block.lines
      end
      local where = short_ref(pipe.ref)
      local sha = pipe.sha or ""
      if sha ~= "" then
        where = where == "" and sha or (where .. "  " .. sha)
      end
      local dim = { { col = 0, end_col = -1, group = "GlabUIDim" } }
      if where ~= "" and not add("    " .. where, dim) then
        break
      end
      local bits = {}
      local when = short_time(pipe.created_at)
      if when == "" then
        when = short_time(pipe.updated_at)
      end
      if when ~= "" then
        bits[#bits + 1] = when
      end
      local took = duration(pipe.duration)
      if took ~= "" then
        bits[#bits + 1] = took
      end
      if type(pipe.user) == "string" and pipe.user ~= "" then
        bits[#bits + 1] = pipe.user
      end
      local cover = coverage_label(pipe.coverage)
      if cover ~= "" then
        bits[#bits + 1] = cover
      end
      if type(pipe.name) == "string" and pipe.name ~= "" then
        bits[#bits + 1] = pipe.name
      end
      if #bits > 0 and not add("    " .. table.concat(bits, "  "), dim) then
        break
      end
    end
  end
  add("")

  local picked = pipes[pipe_at]
  local jobs_title = "jobs"
  if picked and picked.id ~= nil then
    jobs_title = jobs_title .. "  #" .. tostring(picked.id)
  end
  if detail.jobs and detail.jobs.truncated then
    jobs_title = jobs_title .. "  (first page)"
  end
  add(jobs_title, { { col = 0, end_col = -1, group = "GlabUIHeader" } })
  if detail.jobs_loading then
    add("  loading…", { { col = 2, end_col = -1, group = "GlabUIDim" } })
  elseif detail.jobs_error and detail.jobs_error ~= "" then
    add("  " .. detail.jobs_error, { { col = 2, end_col = -1, group = "GlabUIFail" } })
  else
    local jobs = detail.jobs or {}
    local job_at = detail.job_at or 1
    if job_at < 1 then
      job_at = 1
    end
    if #jobs > 0 and job_at > #jobs then
      job_at = #jobs
    end
    if not detail.jobs or #jobs == 0 then
      add("  none", { { col = 2, end_col = -1, group = "GlabUIDim" } })
    else
      for i, job in ipairs(jobs) do
        local glyph = M.glyph(job.status)
        local extra = ""
        if job.status == "failed" and job.failure_reason and job.failure_reason ~= "" then
          extra = job.failure_reason
        else
          extra = duration(job.duration)
        end
        local stage = job.stage or ""
        if stage == "" then
          stage = "-"
        end
        local marker = " "
        if section == "jobs" and i == job_at then
          marker = ">"
        end
        local text = string.format("%s %s %s  %s", marker, glyph, stage, job.name or "")
        if extra ~= "" then
          text = text .. "  " .. extra
        end
        local hls = {}
        if section == "jobs" and i == job_at and focus == "body" then
          hls[#hls + 1] = { col = 0, end_col = -1, group = "GlabUISelect" }
        end
        local hl = glyph_hl(text, glyph, job.status)
        if hl then
          hls[#hls + 1] = hl
        end
        if not add(text, hls) then
          break
        end
        if section == "jobs" and i == job_at then
          cursor = #block.lines
        end
      end
    end
  end
  if #block.lines < height then
    local hint = "j/k pipeline   k files   l jobs   n notes   c comment   s generate   S regenerate   e edit   h back   d review"
    if section == "files" or section == "summary" then
      hint = "j/k file   l edit   s generate   S regenerate   e edit   h back   d review"
    elseif section == "notes" then
      hint = "j/k note   c comment   s generate   S regenerate   e edit   h back   d review"
    elseif section == "jobs" then
      hint = "j/k job   enter log   s generate   S regenerate   e edit   h back   d review"
    end
    add(hint, { { col = 0, end_col = -1, group = "GlabUIDim" } })
  end
  return finish(block, cursor)
end

function M.build(state, side_w, side_h, body_w, body_h)
  state = state or {}
  side_w = math.max(side_w or 32, 16)
  side_h = math.max(side_h or 24, 8)
  body_w = math.max(body_w or 64, 20)
  body_h = math.max(body_h or 24, 8)
  return {
    side = build_side(state, side_w, side_h),
    content = build_content(state, body_w, body_h),
  }
end

return M
