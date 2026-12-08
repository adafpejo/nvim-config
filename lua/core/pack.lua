local gh = function(x) return 'https://github.com/' .. x end
local languages = require("languages")

-- vim.pack has no build= hook. Compile sniprun locally on install/update
-- (macOS cannot use the Linux prebuilt binary; cargo is required).
vim.api.nvim_create_autocmd("PackChanged", {
    callback = function(ev)
        local data = ev.data or {}
        local spec = data.spec or {}
        if spec.name ~= "sniprun" then
            return
        end
        if data.kind ~= "install" and data.kind ~= "update" then
            return
        end
        local env = vim.fn.environ()
        local mise_shims = vim.fn.expand("~/.local/share/mise/shims")
        local cargo_bin = vim.fn.expand("~/.cargo/bin")
        if vim.fn.isdirectory(cargo_bin) == 1 then
            env.PATH = cargo_bin .. ":" .. (env.PATH or "")
        end
        if vim.fn.isdirectory(mise_shims) == 1 then
            env.PATH = mise_shims .. ":" .. (env.PATH or "")
        end
        local result = vim.system({ "sh", "install.sh", "1" }, {
            cwd = data.path,
            env = env,
        }):wait()
        if result.code ~= 0 then
            vim.notify("sniprun build failed:\n" .. (result.stderr or result.stdout or ""), vim.log.levels.ERROR)
        end
    end,
})

vim.pack.add({
    gh("nvim-lua/plenary.nvim"),          -- lua functions that many plugins use
    gh("christoomey/vim-tmux-navigator"), -- tmux & split window navigation
    gh("MunifTanjim/nui.nvim"),
    gh("L3MON4D3/LuaSnip"),

    -- mason
    gh("williamboman/mason.nvim"),

    -- nvim-treesetter
    gh("nvim-treesitter/nvim-treesitter"),
    gh("nvim-treesitter/nvim-treesitter-textobjects"),
    gh("nvim-mini/mini.nvim"),

    -- dap
    gh("mfussenegger/nvim-dap"),
    gh("leoluz/nvim-dap-go"),
    gh("rcarriga/nvim-dap-ui"),
    gh("theHamsta/nvim-dap-virtual-text"),

    -- git
    gh("sindrets/diffview.nvim"),

    -- named TUI floats (hide window, keep job)
    gh("akinsho/toggleterm.nvim"),

    -- ui
    gh("rcarriga/nvim-notify"),
    gh("nvim-lualine/lualine.nvim"),
    gh("MunifTanjim/nui.nvim"),
    gh("folke/zen-mode.nvim"),
    gh("3rd/image.nvim"),

    -- lualine
    gh("nvim-lualine/lualine.nvim"),

    -- telescope
    gh("nvim-telescope/telescope.nvim"),
    gh("nvim-telescope/telescope-live-grep-args.nvim"),
    { src = gh("nvim-telescope/telescope-fzf-native.nvim"), build = 'make' },

    -- nvim-tree
    gh("nvim-tree/nvim-tree.lua"),
    gh("nvim-tree/nvim-web-devicons"),

    -- blink
    { src = gh("saghen/blink.cmp"), version = "v1" },
    gh("rafamadriz/friendly-snippets"),
    gh("echasnovski/mini.snippets"),

    -- colorshema
    gh("folke/tokyonight.nvim"),

    -- replace-all
    gh("MagicDuck/grug-far.nvim"),

    gh("tpope/vim-surround"),
    gh("tpope/vim-commentary"),
    gh("christoomey/vim-tmux-navigator"),
    gh("lewis6991/gitsigns.nvim"),

    -- harpoon
    gh("ThePrimeagen/harpoon"),

    -- xcode
    gh("wojciech-kulik/xcodebuild.nvim"),

    -- test
    gh("nvim-neotest/neotest"),
    gh("nvim-neotest/nvim-nio"),
    gh("antoinemadec/FixCursorHold.nvim"),

    gh("vim-test/vim-test"),
    gh("nvim-neotest/neotest-jest"),
    gh("marilari88/neotest-vitest"),
    gh("HiPhish/neotest-busted"),
    gh("thenbe/neotest-playwright"),
    gh("nvim-neotest/neotest-python"),

    -- adapters
    { src = gh("nvim-neotest/neotest-go"), version = "05535cb2cfe3ce5c960f65784896d40109572f89" }, -- https://github.com/nvim-neotest/neotest-go/issues/57
    gh("andythigpen/nvim-coverage"),
    gh("stevearc/conform.nvim"),
    gh("mfussenegger/nvim-lint"),

    -- claude code
    gh("greggh/claude-code.nvim"),

})

vim.pack.add({
    gh("MeanderingProgrammer/render-markdown.nvim"),
    gh("michaelb/sniprun"),
}, { load = function() end })

-- Java plugins. Toggle in lua/languages.local.lua.
if languages.java then
    vim.pack.add({
        gh("mfussenegger/nvim-jdtls"),
        gh("rcasia/neotest-java"),
    })
end

-- setup
require("plugin.mason")
require("plugin.blink")
require("plugin.gitsigns")
require("plugin.lualine")
require("plugin.treesitter")
require("plugin.conform")
require("plugin.lint")

local lazy = require("core.lazy")

lazy.on_prefix("telescope", function()
    require("plugin.telescope")
end)
lazy.on_exact("diffview", function()
    require("plugin.diffview")
end)
lazy.on_prefix("nvim-tree", function()
    require("plugin.nvim-tree")
end)
lazy.on_prefix("neotest", function()
    require("plugin.test")
end)
lazy.on_prefix("coverage", function()
    require("plugin.test")
end)
lazy.on_prefix("grug-far", function()
    if vim.g.bsi_grug_ready then
        return
    end
    vim.g.bsi_grug_ready = true
    require("grug-far").setup({})
end)

local function load_sniprun()
    if vim.g.bsi_sniprun_ready then
        return
    end
    vim.g.bsi_sniprun_ready = true
    lazy.packadd("sniprun")
    require("plugin.sniprun")
end

lazy.on_prefix("sniprun", load_sniprun)
lazy.on_cmd({ "SnipRun", "SnipInfo", "SnipClose", "SnipReset", "SnipReplMemoryClean" }, load_sniprun)

local function snip_key(plug)
    return function()
        load_sniprun()
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(plug, true, false, true), "m", false)
    end
end

vim.keymap.set({ "n", "v" }, "<leader>rr", snip_key("<Plug>SnipRun"), { silent = true, desc = "SnipRun" })
vim.keymap.set("n", "<leader>rR", snip_key("<Plug>SnipRunOperator"), { silent = true, desc = "SnipRun operator" })
vim.keymap.set("n", "<leader>rc", snip_key("<Plug>SnipClose"), { silent = true, desc = "SnipRun close" })
vim.keymap.set("n", "<leader>rx", snip_key("<Plug>SnipReset"), { silent = true, desc = "SnipRun reset" })

local image_patterns = { "*.png", "*.jpg", "*.jpeg", "*.gif", "*.webp", "*.avif" }

local function load_image()
    if vim.g.bsi_image_ready then
        return
    end
    vim.g.bsi_image_ready = true
    require("plugin.image")
end

vim.api.nvim_create_autocmd({ "BufWinEnter", "WinNew", "TabEnter" }, {
    pattern = image_patterns,
    callback = function(event)
        local already = vim.g.bsi_image_ready
        load_image()
        if already then
            return
        end
        local path = vim.api.nvim_buf_get_name(event.buf)
        if path == "" then
            return
        end
        require("image").hijack_buffer(path, vim.api.nvim_get_current_win(), event.buf)
    end,
})

local function load_markdown()
    if vim.g.bsi_markdown_ready then
        return
    end
    vim.g.bsi_markdown_ready = true
    load_image()
    require("plugin.render-markdown")
    lazy.packadd("render-markdown.nvim")
end

vim.api.nvim_create_autocmd("FileType", {
    pattern = { "markdown", "markdown.mdx" },
    callback = function()
        load_markdown()
    end,
})

local function load_toggleterm()
    require("plugin.toggleterm")
end

lazy.on_cmd({ "LazyGit", "LG", "K9S", "LazyDocker" }, load_toggleterm)

local function load_claude()
    if vim.g.bsi_claude_ready then
        return
    end
    vim.g.bsi_claude_ready = true
    require("claude-code").setup({
        window = {
            position = "float",
            float = {
                width = "90%",
                height = "90%",
                row = "center",
                col = "center",
                relative = "editor",
                border = "double",
            },
        },
    })
end

lazy.on_cmd({ "ClaudeCode", "ClaudeCodeVersion" }, load_claude)

local function load_xcode()
    if vim.g.bsi_xcode_ready then
        return
    end
    vim.g.bsi_xcode_ready = true
    require("xcodebuild").setup({})
    if vim.v.vim_did_enter == 1 then
        pcall(function()
            require("xcodebuild.project.appdata").load_last_report()
        end)
    end
end

lazy.on_cmd("Xcodebuild*", load_xcode)
vim.api.nvim_create_autocmd("FileType", {
    pattern = { "swift", "objc", "objcpp" },
    callback = function()
        load_xcode()
    end,
})
vim.api.nvim_create_autocmd("VimEnter", {
    callback = function()
        local projects = vim.fn.glob("*.xcodeproj", false, true)
        local spaces = vim.fn.glob("*.xcworkspace", false, true)
        if projects[1] or spaces[1] then
            load_xcode()
        end
    end,
})

lazy.on_cmd({
    "Coverage",
    "CoverageLoad",
    "CoverageLoadLcov",
    "CoverageShow",
    "CoverageHide",
    "CoverageToggle",
    "CoverageClear",
    "CoverageSummary",
}, function()
    require("plugin.test")
end)
