local M = {}

local hooks = {}
local exact = {}
local packed = {}

local function top_name(mod)
    return mod:match("^[^.]+")
end

local skip = {
    ["grug-far.utils"] = true,
    ["nvim-tree.commands"] = true,
}

local searchers = package.searchers or package.loaders
table.insert(searchers, 1, function(mod)
    if skip[mod] then
        return nil
    end
    local hook = exact[mod] or hooks[top_name(mod)]
    if not hook or hook.done or hook.loading then
        return nil
    end
    hook.loading = true
    hook.done = true
    local ok, err = pcall(hook.setup)
    hook.loading = false
    if not ok then
        hook.done = false
        vim.notify(tostring(err), vim.log.levels.ERROR)
        return nil
    end
    local loaded = package.loaded[mod]
    if loaded ~= nil then
        return function()
            return loaded
        end
    end
    return nil
end)

local function hook_entry(setup)
    return {
        setup = setup,
        loading = false,
        done = false,
    }
end

function M.on_prefix(prefix, setup)
    hooks[prefix] = hook_entry(setup)
end

function M.on_exact(name, setup)
    exact[name] = hook_entry(setup)
end

function M.packadd(name)
    if packed[name] then
        return
    end
    packed[name] = true
    vim.cmd.packadd(name)
end

function M.on_cmd(patterns, fn)
    vim.api.nvim_create_autocmd("CmdUndefined", {
        pattern = patterns,
        callback = function()
            fn()
        end,
    })
end

return M
