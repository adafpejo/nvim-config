-- Named TUI float sessions: one visible slot, hide ≠ kill.
local M = {}

M.tools = {}
M.last = nil

--- Injectable factory so tests can stub Terminal without loading toggleterm.
function M.new_terminal(opts)
    local Terminal = require("toggleterm.terminal").Terminal
    return Terminal:new(opts)
end

function M.reset()
    M.tools = {}
    M.last = nil
end

local tool_keys = {
    lazygit = { "<leader>gg", "<leader>lg" },
    lazydocker = { "<leader>dd" },
    k9s = { "<leader>tk" },
    grok = { "<leader>xg" },
    omp = { "<leader>cc" },
}

--- Keep the float focused and in terminal mode so k9s/lazygit/grok receive keys.
function M.focus(term)
    if M._suspend_focus or not term then
        return
    end
    local buf = term.bufnr
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        return
    end
    if vim.bo[buf].buftype ~= "terminal" then
        return
    end
    local win = term.window
    if win and vim.api.nvim_win_is_valid(win) and vim.api.nvim_get_current_win() ~= win then
        vim.api.nvim_set_current_win(win)
    end
    vim.cmd("startinsert!")
end

local function on_open(term)
    local buf = term.bufnr
    if not buf or not vim.api.nvim_buf_is_valid(buf) then
        vim.schedule(function()
            M.focus(term)
        end)
        return
    end

    local function hide()
        local name = term.bsi_name
        if name and M.tools[name] == term then
            M.toggle(name)
            return
        end
        if term:is_open() then
            M._suspend_focus = true
            term:close()
            vim.schedule(function()
                M._suspend_focus = false
            end)
        end
    end

    for _, lhs in ipairs({ "<C-\\>", "<C-,>" }) do
        vim.keymap.set("t", lhs, hide, {
            buffer = buf,
            silent = true,
            nowait = true,
            desc = "Hide TUI",
        })
    end

    local name = term.bsi_name
    for _, lhs in ipairs(name and tool_keys[name] or {}) do
        vim.keymap.set("t", lhs, hide, {
            buffer = buf,
            silent = true,
            nowait = true,
            desc = "Hide TUI",
        })
    end

    -- vim-tmux-navigator uses <C-h/j/k/l> in terminal mode and leaves insert.
    -- Neovim also waits on Esc as a keycode prefix (and may leave terminal mode).
    -- TUIs need those keys immediately; send them to the job instead.
    for _, lhs in ipairs({ "<Esc>", "<C-h>", "<C-j>", "<C-k>", "<C-l>" }) do
        vim.keymap.set("t", lhs, lhs, { buffer = buf, nowait = true, noremap = true })
    end

    local group = vim.api.nvim_create_augroup("bsi_tui_focus_" .. buf, { clear = true })
    vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter", "TermEnter" }, {
        group = group,
        buffer = buf,
        callback = function()
            M.focus(term)
        end,
    })
    vim.api.nvim_create_autocmd("ModeChanged", {
        group = group,
        pattern = "*:nt",
        callback = function()
            if vim.api.nvim_get_current_buf() == buf then
                M.focus(term)
            end
        end,
    })

    vim.schedule(function()
        M.focus(term)
    end)
end

function M.define(name, cmd, extra)
    extra = extra or {}
    local opts = vim.tbl_extend("force", {
        cmd = cmd,
        hidden = true,
        direction = "float",
        close_on_exit = false,
        on_open = on_open,
    }, extra)
    local term = M.new_terminal(opts)
    term.bsi_name = name
    M.tools[name] = term
end

function M.hide_others(except)
    for name, t in pairs(M.tools) do
        if name ~= except and t:is_open() then
            t:close()
        end
    end
end

function M.toggle(name)
    if not M._booted then
        M._booted = true
        require("plugin.toggleterm")
    end
    local t = M.tools[name]
    if not t then
        return
    end
    if t:is_open() then
        M._suspend_focus = true
        t:close()
        vim.schedule(function()
            M._suspend_focus = false
        end)
        return
    end
    M.hide_others(name)
    M.last = name
    t:toggle()
    M.focus(t)
end

function M.toggle_last()
    M.toggle(M.last or "shell")
end

function M.pick()
    local names = vim.tbl_keys(M.tools)
    table.sort(names)
    vim.ui.select(names, { prompt = "CLI tool:" }, function(choice)
        if choice then
            M.toggle(choice)
        end
    end)
end

function M.setup()
    M.reset()
    M.define("lazygit", "lazygit", { close_on_exit = true })
    M.define("k9s", "k9s")
    M.define("grok", "grok")
    M.define("omp", "omp")
    M.define("lazydocker", "lazydocker")
    M.define("shell", vim.o.shell)

    local function cmd(name, tool)
        pcall(vim.api.nvim_del_user_command, name)
        vim.api.nvim_create_user_command(name, function()
            M.toggle(tool)
        end, {})
    end
    cmd("LazyGit", "lazygit")
    cmd("LG", "lazygit")
    cmd("K9S", "k9s")
    cmd("LazyDocker", "lazydocker")
end

return M
