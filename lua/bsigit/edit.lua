local M = {}

local MR = {
  { key = "title", label = "Title" },
  { key = "status", label = "Status" },
  { key = "target", label = "Target Branch" },
  { key = "assignees", label = "Assignees" },
  { key = "reviewers", label = "Reviewers" },
  { key = "milestone", label = "Milestone" },
  { key = "labels", label = "Labels" },
  { key = "description", label = "Description" },
}

local ISSUE = {
  { key = "title", label = "Title" },
  { key = "assignees", label = "Assignees" },
  { key = "milestone", label = "Milestone" },
  { key = "labels", label = "Labels" },
  { key = "description", label = "Description" },
}

local REMOTE = {
  target = "branches",
  assignees = "members",
  reviewers = "members",
  milestone = "milestones",
  labels = "labels",
}

local function copy_list(list)
  local out = {}
  for i, value in ipairs(list or {}) do
    out[i] = value
  end
  return out
end

local function strip_draft(title)
  local text = title or ""
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  text = text:gsub("^Draft:%s*", "")
  text = text:gsub("^WIP:%s*", "")
  return text:gsub("^%s+", ""):gsub("%s+$", "")
end

function M.schema(kind)
  if kind == "issue" then
    return ISSUE
  end
  return MR
end

function M.from_item(kind, item)
  item = item or {}
  local title = item.title or ""
  local status = "Ready"
  if item.draft or title:match("^Draft:") or title:match("^WIP:") then
    status = "Draft"
    title = strip_draft(title)
  end
  return {
    kind = kind == "issue" and "issue" or "mr",
    iid = item.iid,
    at = 1,
    title = title,
    status = status,
    target = item.target_branch or "",
    assignees = copy_list(item.assignees),
    assignee_ids = copy_list(item.assignee_ids),
    reviewers = copy_list(item.reviewers),
    reviewer_ids = copy_list(item.reviewer_ids),
    milestone = item.milestone or "",
    milestone_id = item.milestone_id,
    labels = copy_list(item.labels),
    description = item.description or "",
  }
end

function M.current(form)
  local schema = M.schema(form and form.kind)
  local at = form and form.at or 1
  if at < 1 then
    at = 1
  end
  if at > #schema then
    at = #schema
  end
  return schema[at]
end

function M.move(form, delta)
  local schema = M.schema(form.kind)
  local at = (form.at or 1) + delta
  if at < 1 then
    at = 1
  end
  if at > #schema then
    at = #schema
  end
  form.at = at
end

local function people_text(names)
  local parts = {}
  for _, name in ipairs(names or {}) do
    if name ~= "" then
      parts[#parts + 1] = "@" .. name
    end
  end
  return table.concat(parts, ", ")
end

function M.display(form, key)
  if key == "title" then
    return form.title or ""
  end
  if key == "status" then
    return form.status or "Ready"
  end
  if key == "target" then
    return form.target or ""
  end
  if key == "assignees" then
    return people_text(form.assignees)
  end
  if key == "reviewers" then
    return people_text(form.reviewers)
  end
  if key == "milestone" then
    return form.milestone or ""
  end
  if key == "labels" then
    return table.concat(form.labels or {}, ", ")
  end
  if key == "description" then
    return (form.description or ""):gsub("\n", " ")
  end
  return ""
end

local function clip(value)
  value = value or ""
  if value == "" then
    return "—"
  end
  if #value > 48 then
    return value:sub(1, 45) .. "..."
  end
  return value
end

function M.render(form)
  local schema = M.schema(form.kind)
  local at = form.at or 1
  if at < 1 then
    at = 1
  end
  if at > #schema then
    at = #schema
  end
  form.at = at
  local head = (form.kind == "issue" and "#" or "!") .. tostring(form.iid or "")
  local lines = {
    head,
    "j/k field    enter change    <C-s> save    q close",
    "",
  }
  local cursor = 4
  for i, field in ipairs(schema) do
    local mark = i == at and ">" or " "
    lines[#lines + 1] = string.format("%s %-16s %s", mark, field.label, clip(M.display(form, field.key)))
    if i == at then
      cursor = #lines
    end
  end
  return table.concat(lines, "\n"), cursor
end

function M.set_title(form, text)
  if text == nil then
    return false
  end
  local title = strip_draft(text)
  if title == "" then
    return false, "Title is empty"
  end
  form.title = title
  return true
end

function M.payload(form)
  local title = strip_draft(form.title)
  if title == "" then
    return nil, "Title is empty"
  end
  if form.kind == "mr" and form.status == "Draft" then
    title = "Draft: " .. title
  end
  local body = {
    title = title,
    description = form.description or "",
    assignee_ids = copy_list(form.assignee_ids),
    labels = table.concat(form.labels or {}, ","),
    milestone_id = form.milestone_id or 0,
  }
  if form.kind == "mr" then
    if form.target and form.target ~= "" then
      body.target_branch = form.target
    end
    body.reviewer_ids = copy_list(form.reviewer_ids)
  end
  return body
end

function M.remote(field)
  return field and REMOTE[field.key] or nil
end

function M.status_choices()
  return {
    { key = "Ready", label = "Ready" },
    { key = "Draft", label = "Draft" },
  }
end

local function add_choice(choices, seen, key, label)
  if key == nil or seen[key] then
    return
  end
  seen[key] = true
  choices[#choices + 1] = { key = key, label = label or tostring(key) }
end

function M.choices(field, rows, form)
  rows = rows or {}
  local choices = {}
  local seen = {}
  if field.key == "labels" then
    for _, name in ipairs(form.labels or {}) do
      add_choice(choices, seen, name, name)
    end
    for _, row in ipairs(rows) do
      local name = type(row) == "table" and row.name or row
      if type(name) == "string" and name ~= "" and not seen[name] then
        seen[name] = true
        choices[#choices + 1] = { key = name, label = name }
      end
    end
    return choices
  end
  if field.key == "assignees" or field.key == "reviewers" then
    local ids = field.key == "assignees" and form.assignee_ids or form.reviewer_ids
    local names = field.key == "assignees" and form.assignees or form.reviewers
    for i, id in ipairs(ids or {}) do
      add_choice(choices, seen, id, names[i])
    end
    for _, row in ipairs(rows) do
      if type(row) == "table" and row.id and not seen[row.id] then
        seen[row.id] = true
        choices[#choices + 1] = { key = row.id, label = row.username or tostring(row.id) }
      end
    end
    return choices
  end
  if field.key == "milestone" then
    choices[1] = { key = 0, label = "—" }
    seen[0] = true
    if form.milestone_id and form.milestone_id ~= 0 then
      add_choice(choices, seen, form.milestone_id, form.milestone)
    end
    for _, row in ipairs(rows) do
      if type(row) == "table" and row.id and not seen[row.id] then
        seen[row.id] = true
        choices[#choices + 1] = { key = row.id, label = row.title or tostring(row.id) }
      end
    end
    return choices
  end
  if field.key == "target" then
    if form.target and form.target ~= "" then
      add_choice(choices, seen, form.target, form.target)
    end
    for _, name in ipairs(rows) do
      if type(name) == "string" and name ~= "" and not seen[name] then
        seen[name] = true
        choices[#choices + 1] = { key = name, label = name }
      end
    end
    return choices
  end
  return M.status_choices()
end

local function selected_set(form, field)
  local picked = {}
  if field.key == "labels" then
    for _, name in ipairs(form.labels or {}) do
      picked[name] = true
    end
  elseif field.key == "assignees" then
    for _, id in ipairs(form.assignee_ids or {}) do
      picked[id] = true
    end
  elseif field.key == "reviewers" then
    for _, id in ipairs(form.reviewer_ids or {}) do
      picked[id] = true
    end
  elseif field.key == "milestone" then
    picked[form.milestone_id or 0] = true
  elseif field.key == "target" then
    if form.target and form.target ~= "" then
      picked[form.target] = true
    end
  elseif field.key == "status" then
    picked[form.status or "Ready"] = true
  end
  return picked
end

function M.visible(pick)
  local query = (pick.query or ""):lower()
  if query == "" then
    return pick.choices
  end
  local shown = {}
  for _, choice in ipairs(pick.choices or {}) do
    if (choice.label or ""):lower():find(query, 1, true) then
      shown[#shown + 1] = choice
    end
  end
  return shown
end

function M.pick_state(form, field, choices)
  local picked = selected_set(form, field)
  local at = 1
  for i, choice in ipairs(choices) do
    if picked[choice.key] then
      at = i
      break
    end
  end
  return {
    field = field,
    choices = choices,
    query = "",
    at = at,
    picked = picked,
    multi = field.key == "labels" or field.key == "assignees" or field.key == "reviewers",
  }
end

function M.move_pick(pick, delta)
  local shown = M.visible(pick)
  if #shown == 0 then
    pick.at = 1
    return
  end
  local at = (pick.at or 1) + delta
  if at < 1 then
    at = 1
  end
  if at > #shown then
    at = #shown
  end
  pick.at = at
end

function M.toggle_pick(pick)
  if not pick.multi then
    return
  end
  local choice = M.visible(pick)[pick.at or 1]
  if not choice then
    return
  end
  pick.picked[choice.key] = not pick.picked[choice.key] or nil
end

function M.render_pick(pick)
  local shown = M.visible(pick)
  local at = pick.at or 1
  if #shown == 0 then
    at = 1
  elseif at > #shown then
    at = #shown
  end
  pick.at = at
  local lines = {
    pick.field.label,
    "j/k move    space toggle    enter apply    q back",
    "",
  }
  if pick.query and pick.query ~= "" then
    lines[#lines + 1] = "/" .. pick.query
  end
  if #shown == 0 then
    lines[#lines + 1] = "  none"
  end
  local cursor = #lines
  for i, choice in ipairs(shown) do
    local mark = i == at and ">" or " "
    local box = pick.picked[choice.key] and "[x]" or "[ ]"
    lines[#lines + 1] = string.format("%s %s %s", mark, box, choice.label)
    if i == at then
      cursor = #lines
    end
  end
  return table.concat(lines, "\n"), cursor
end

local function chosen_labels(pick)
  local names = {}
  for _, choice in ipairs(pick.choices) do
    if pick.picked[choice.key] then
      names[#names + 1] = choice.label
    end
  end
  return names
end

local function chosen_people(pick)
  local ids = {}
  local names = {}
  for _, choice in ipairs(pick.choices) do
    if pick.picked[choice.key] then
      ids[#ids + 1] = choice.key
      names[#names + 1] = choice.label
    end
  end
  return ids, names
end

function M.apply_pick(form, pick)
  local shown = M.visible(pick)
  local choice = shown[pick.at or 1]
  if not pick.multi then
    if not choice then
      return false
    end
    if pick.field.key == "status" then
      form.status = choice.key
    elseif pick.field.key == "target" then
      form.target = choice.key
    elseif pick.field.key == "milestone" then
      if choice.key == 0 then
        form.milestone = ""
        form.milestone_id = nil
      else
        form.milestone = choice.label
        form.milestone_id = choice.key
      end
    end
    return true
  end
  if pick.field.key == "labels" then
    form.labels = chosen_labels(pick)
  elseif pick.field.key == "assignees" then
    form.assignee_ids, form.assignees = chosen_people(pick)
  elseif pick.field.key == "reviewers" then
    form.reviewer_ids, form.reviewers = chosen_people(pick)
  end
  return true
end

return M
