-- nvim-lint: golangci-lint via `go tool` (go.mod pin), matching `make lint`.
-- gopls still owns LSP diagnostics; this layer adds .golangci.yml rules (e.g. depguard).
local lint = require("lint")

local golangcilint = lint.linters.golangcilint
golangcilint.cmd = "go"

-- Keep nvim-lint's v1/v2 JSON args and parser; only wrap the binary as `go tool golangci-lint`.
-- Do not replace args with `--output.json` — that flag is invalid on v2 (`--output.json.path=stdout`).
local args = golangcilint.args
if type(args) ~= "table" then
  golangcilint.args = {
    "tool",
    "golangci-lint",
    "run",
    "--output.json.path=stdout",
    "--show-stats=false",
    "--issues-exit-code=0",
  }
elseif args[1] ~= "tool" then
  table.insert(args, 1, "tool")
  table.insert(args, 2, "golangci-lint")
end

local luacheck = lint.linters.luacheck

local function lua54_bin()
  for _, name in ipairs({ "lua", "lua5.4" }) do
    if vim.fn.executable(name) == 1 then
      local version = vim.fn.system({ name, "-v" })
      if vim.v.shell_error == 0 and version:find("5%.4", 1, false) then
        return vim.fn.exepath(name)
      end
    end
  end
end

local lua54 = lua54_bin()

local luacheck_root = vim.fn.stdpath("data") .. "/mason/packages/luacheck"
local luacheck_entry = luacheck_root .. "/lib/luarocks/rocks-5.4/luacheck/1.1.0-1/bin/luacheck"
local lua_lint = lua54 ~= nil and vim.fn.filereadable(luacheck_entry) == 1

if lua_lint then
  local share = luacheck_root .. "/share/lua/5.4"
  local lib = luacheck_root .. "/lib/lua/5.4"
  luacheck.cmd = lua54
  luacheck.args = {
    "-e",
    string.format(
      "package.path=%q..package.path;package.cpath=%q..package.cpath",
      share .. "/?.lua;" .. share .. "/?/init.lua;",
      lib .. "/?.so;"
    ),
    luacheck_entry,
    "--formatter",
    "plain",
    "--codes",
    "--ranges",
    "-",
  }
end

lint.linters_by_ft = {
  go = { "golangcilint" },
  lua = lua_lint and { "luacheck" } or {},
}

vim.api.nvim_create_autocmd("BufWritePost", {
  group = vim.api.nvim_create_augroup("nvim-lint", { clear = true }),
  callback = function(args)
    local ft = vim.bo[args.buf].filetype
    if ft == "go" then
      local cwd = vim.fs.root(args.buf, { "go.mod", "go.work" }) or vim.fn.getcwd()
      lint.try_lint(nil, { cwd = cwd })
    elseif ft == "lua" then
      local cwd = vim.fs.root(args.buf, { ".luacheckrc", ".git" }) or vim.fn.getcwd()
      lint.try_lint(nil, { cwd = cwd })
    end
  end,
})
