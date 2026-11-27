local async = require("bsi.utils.async")
local logger= require("bsi.logger")

local M = {}

-- Function to get current buffer file path
function M.get_buffer_file_path()
    local filepath = vim.api.nvim_buf_get_name(0)
    if filepath == "" then
        return nil, "No file associated with current buffer"
    end
    return filepath, nil
end

-- Function to get current buffer content
function M.get_buffer_content()
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local content = table.concat(lines, "\n")
    return content
end

--- highlight text sentence inside current buffer
--- @param word string
function M.highlight(word)
    -- Clear previous highlights if any
    vim.cmd("match none")
    -- Search for the word and highlight it
    vim.cmd("match Search /" .. vim.fn.escape(word, "/") .. "/")
end

function M.move_cursor_down()
    local current_pos = vim.api.nvim_win_get_cursor(0)
    local new_line = current_pos[1] + 1
    vim.api.nvim_win_set_cursor(0, { new_line, current_pos[2] })
end


function M.move_cursor_up()
    local current_pos = vim.api.nvim_win_get_cursor(0)
    local new_line = math.max(current_pos[1] - 1, 1)
    vim.api.nvim_win_set_cursor(0, { new_line, current_pos[2] })
end

--- Checks if a given path is an existing directory.
--- @param dir string The path to check.
--- @return boolean True if the path exists and is a directory, false otherwise.
function M.dir_exists(dir)
  local stat = vim.uv.fs_stat(dir)
  if stat ~= nil and stat.type == "directory" then
    return true
  end
  return false
end

-- Get current file path
function M.get_file_path()
    return vim.fn.expand('%')
end

-- Get cursor line nunmber
function M.get_cursor_line_number()
    return vim.api.nvim_win_get_cursor(0)[1]
end

--- Get word under cursor
--- @return string
function M.get_cursor_word()
    return vim.fn.expand("<cword>")
end

function M.clear_hightlights()
    vim.cmd("match none")
end

function M.concat_to_single_str(lines)
    return table.concat(lines, '\n')
end

--- Saves a given string to the system clipboard.
--- @param lines string: The text to copy.
--- TODO: review schedule_wrap
M.save_to_clipboard = vim.schedule_wrap(function(lines)
    vim.fn.setreg("+", lines)
end)

--- Yank buffer lines as a markdown snippet with filename + line range header.
--- Format:
---   main.go 1:10
---   ```
---   code
---   ```
--- @param line1? integer start line (1-indexed); defaults to current line
--- @param line2? integer end line (1-indexed); defaults to line1
--- @return string snippet that was copied
function M.yank_selection_snippet(line1, line2)
    local start_line = line1 or vim.fn.line(".")
    local end_line = line2 or start_line
    if start_line > end_line then
        start_line, end_line = end_line, start_line
    end

    local filename = vim.fn.expand("%:t")
    if filename == "" then
        filename = "[No Name]"
    end

    local lines = vim.api.nvim_buf_get_lines(0, start_line - 1, end_line, false)
    local code = table.concat(lines, "\n")
    local header = string.format("%s %d:%d", filename, start_line, end_line)
    local snippet = string.format("%s\n```\n%s\n```", header, code)

    -- Set both system clipboard and unnamed register immediately (not deferred)
    vim.fn.setreg("+", snippet)
    vim.fn.setreg('"', snippet)

    vim.notify(string.format("Yanked %s (%d lines)", header, #lines), vim.log.levels.INFO)
    return snippet
end

function M.stop_lsp_byname(name)
    -- Check if yamlls is attached to the buffer
    local clients = vim.lsp.get_active_clients({ bufnr = 0 })
    for _, client in ipairs(clients) do
        if client.name == name then
            vim.lsp.stop_client(client.id)
            return
        end
    end
end

function M.assert_empty_string(var, error_msg)
    if not var or var == "" then
        logger:error(error_msg)
        error(error_msg)
    end
end

--- Trim whitespaces
--- @param s string
--- @return string
function M.trim(s)
    return (s:gsub("^%s*(.-)%s*$", "%1"))
end

--- System async
--- @param cmd string
--- @return string concat result
function M.system_async(cmd)
    local co = async.co.running()
    async.assert_co(co, 'system_async')

    local result = { output = "", error = "", exit_code = nil }

    -- Start the job asynchronously
    vim.fn.jobstart(cmd, {
        on_stdout = function(_, data)
            if data then
                if data[#data] == "" then table.remove(data, #data) end
                result.output = table.concat(data, "\n")
            end
        end,
        on_stderr = function(_, data)
            if data then
                if data[#data] == "" then table.remove(data, #data) end
                result.error = table.concat(data, "\n")
            end
        end,
        on_exit = function(_, code)
            result.exit_code = code
            async.resume(co, result)
        end,
    })

    return async.co.yield()
end

-- Function to execute a system command with a timeout
function M.system_with_timeout(cmd, timeout)
    local co = async.co.running()
    async.assert_co(co, 'system_with_timeout')

    local result = { output = "", error = "", exit_code = nil }
    local timer = vim.loop.new_timer()
    local timer_closed = false
    local function close_timer()
        if timer_closed then
            return
        end
        timer_closed = true
        timer:stop()
        timer:close()
    end

    -- Start the job asynchronously
    local job_id = vim.fn.jobstart(cmd, {
        on_stdout = function(_, data)
            if data then
                if data[#data] == "" then table.remove(data, #data) end
                result.output = table.concat(data, "\n")
            end
        end,
        on_stderr = function(_, data)
            if data then
                if data[#data] == "" then table.remove(data, #data) end
                result.error = table.concat(data, "\n")
            end
        end,
        on_exit = function(_, code)
            result.exit_code = code
            close_timer()
            async.resume(co, result)
        end,
    })

    timer:start(timeout, 0, function()
        close_timer()
        if result.exit_code == nil then
            vim.schedule(function()
                vim.fn.jobstop(job_id)
                result.error = "Command timed out"
                result.exit_code = -1
                async.co.resume(co, result)
            end)
        end
    end)

    return async.co.yield()
end

--- Return current visual selection of V or v
--- multiline concatend by `\n`
--- @return string
function M.get_visual_selection()
    local _, srow, scol = unpack(vim.fn.getpos('v'))
    local _, erow, ecol = unpack(vim.fn.getpos('.'))

    -- visual line mode
    if vim.fn.mode() == 'V' then
        if srow > erow then
            return M.concat_to_single_str(vim.api.nvim_buf_get_lines(0, erow - 1, srow, true))
        else
            return M.concat_to_single_str(vim.api.nvim_buf_get_lines(0, srow - 1, erow, true))
        end
    end

    -- regular visual mode
    if vim.fn.mode() == 'v' then
        if srow < erow or (srow == erow and scol <= ecol) then
            return M.concat_to_single_str(vim.api.nvim_buf_get_text(0, srow - 1, scol - 1, erow - 1, ecol, {}))
        else
            return M.concat_to_single_str(vim.api.nvim_buf_get_text(0, erow - 1, ecol - 1, srow - 1, scol, {}))
        end
    end

    -- visual block mode
    if vim.fn.mode() == '\22' then
        local lines = {}
        if srow > erow then
            srow, erow = erow, srow
        end
        if scol > ecol then
            scol, ecol = ecol, scol
        end
        for i = srow, erow do
            table.insert(
                lines,
                vim.api.nvim_buf_get_text(0, i - 1, math.min(scol - 1, ecol), i - 1, math.max(scol - 1, ecol), {})[1]
            )
        end

        return M.concat_to_single_str(lines)
    end
end

function M.emulate_A()
    vim.api.nvim_command("normal! A")
end

function M.send_message(text)
    vim.api.nvim_echo({ { text, "None" } }, true, {})
end

return M
