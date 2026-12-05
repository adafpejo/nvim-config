local git = require("bsi.git")
local gitlab = require("bsi.git.gitlab")
local M = {}

local function show_pipelines(pipelines)
  local content = { "Pipelines:", "" }
  for _, pipeline in ipairs(pipelines) do
    local line = string.format(
      "Pipeline #%d | Status: %s | Ref: %s | Created At: %s",
      pipeline.id,
      pipeline.status,
      pipeline.ref,
      pipeline.created_at
    )
    content[#content + 1] = line
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, content)
  local width = math.floor(vim.o.columns * 0.7)
  local height = #content + 2
  vim.api.nvim_open_win(buf, true, {
    style = "minimal",
    relative = "editor",
    width = width,
    height = height,
    row = (vim.o.lines - height) / 2,
    col = (vim.o.columns - width) / 2,
    border = "rounded",
  })
end

function M.open_gitlab_pipelines()
  local api_token = os.getenv("GITLAB_API_TOKEN")
  local gitlab_host = os.getenv("GITLAB_HOST")
  local project_name = git.get_gitlab_project_name()
  local branch_name = git.get_current_branch()

  if not api_token then
    vim.notify("GITLAB_API_TOKEN environment variable not set!", vim.log.levels.ERROR)
    return
  end
  if not gitlab_host or gitlab_host == "" then
    vim.notify("GITLAB_HOST environment variable not set!", vim.log.levels.ERROR)
    return
  end
  if not project_name then
    vim.notify("Unable to determine GitLab project from git remote!", vim.log.levels.ERROR)
    return
  end

  gitlab.request({
    host = gitlab_host,
    token = api_token,
  }, gitlab.ref_pipelines_path(project_name, branch_name), function(body, err)
    if not body then
      vim.notify(err or "No pipelines found!", vim.log.levels.ERROR)
      return
    end
    local ok, pipelines = pcall(vim.json.decode, body)
    if not ok or type(pipelines) ~= "table" or #pipelines == 0 then
      vim.notify("No pipelines found!", vim.log.levels.ERROR)
      return
    end
    show_pipelines(pipelines)
  end)
end

return M
