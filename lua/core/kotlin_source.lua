local M = {}

local methods = {
    ['textDocument/definition'] = true,
    ['textDocument/declaration'] = true,
    ['textDocument/typeDefinition'] = true,
    ['textDocument/implementation'] = true,
}

local modifiers_before_name = {
    '%f[%w]fun%s+',
    '%f[%w]fun%s+[^%(=]-[%.%s]',
    '%f[%w]va[lr]%s+',
    '%f[%w]va[lr]%s+[^%(=:]-%.',
    '%f[%w]class%s+',
    '%f[%w]interface%s+',
    '%f[%w]object%s+',
    '%f[%w]typealias%s+',
}

function M.parse_uri(uri)
    local package_name, file = uri:match('^jdt://contents/[^/]+/([^/]*)/([^/?]+%.kt)%?')
    if not file then
        return nil
    end
    local class = vim.uri_decode(uri):match('%(([^%(]+)%.class$')
    return { package = package_name, file = file, class = class and class:match('[^$]+$') }
end

local function declaration_at(line, name)
    local pattern = vim.pesc(name) .. '%f[^%w_]'
    for _, prefix in ipairs(modifiers_before_name) do
        local _, stop = line:find(prefix .. pattern)
        if stop then
            return stop - #name
        end
    end
    local _, stop = line:find('^%s*' .. pattern .. '%s*[%(,;{]')
    if stop and line:match('^%s*%u') then
        return line:find(name, 1, true) - 1
    end
end

local function names_for(symbol)
    local names = { symbol }
    local property = symbol:match('^[gs]et(%u.*)$')
    if property then
        table.insert(names, property:sub(1, 1):lower() .. property:sub(2))
    end
    local boolean = symbol:match('^set(%u.*)$')
    if boolean then
        table.insert(names, 'is' .. boolean)
    end
    return names
end

function M.locate(lines, symbols)
    for _, symbol in ipairs(symbols) do
        for _, name in ipairs(names_for(symbol)) do
            for index, line in ipairs(lines) do
                local column = declaration_at(line, name)
                if column then
                    return index - 1, column, #name
                end
            end
        end
    end
    return 0, 0, 0
end

function M.find_file(root, target)
    local relative = target.package:gsub('%.', '/') .. '/' .. target.file
    local direct = vim.fn.glob(vim.fs.joinpath(vim.fn.escape(root, '[]*?{}\\ '), 'src/*/*', relative), true, true)
    if direct[1] then
        return direct[1]
    end
    local matches = vim.fs.find(target.file, { path = vim.fs.joinpath(root, 'src'), type = 'file', limit = math.huge })
    for _, path in ipairs(matches) do
        for line in io.lines(path) do
            if vim.trim(line:gsub(';', '')) == 'package ' .. target.package then
                return path
            end
        end
    end
end

local function word_at(bufnr, position)
    local line = vim.api.nvim_buf_get_lines(bufnr, position.line, position.line + 1, false)[1] or ''
    local column = position.character + 1
    local start = 1
    while true do
        local first, last = line:find('[%w_]+', start)
        if not first or first > column then
            return nil
        end
        if last + 1 >= column then
            return line:sub(first, last)
        end
        start = last + 1
    end
end

function M.resolve(root, location, word)
    local target = M.parse_uri(location.targetUri or location.uri or '')
    local path = target and M.find_file(root, target)
    if not path then
        return location
    end
    local symbols = {}
    for _, symbol in pairs({ word or false, target.class or false }) do
        if symbol then
            table.insert(symbols, symbol)
        end
    end
    local lines = {}
    for line in io.lines(path) do
        table.insert(lines, line)
    end
    local row, column, length = M.locate(lines, symbols)
    return {
        uri = vim.uri_from_fname(path),
        range = {
            start = { line = row, character = column },
            ['end'] = { line = row, character = column + length },
        },
    }
end

function M.attach(client)
    local request = client.request
    client.request = function(self, method, params, handler, bufnr)
        if not methods[method] or not handler then
            return request(self, method, params, handler, bufnr)
        end
        local word
        if method ~= 'textDocument/typeDefinition' then
            word = word_at(vim.uri_to_bufnr(params.textDocument.uri), params.position)
        end
        return request(self, method, params, function(err, result, ctx, config)
            if type(result) == 'table' then
                local locations = vim.islist(result) and result or { result }
                result = vim.tbl_map(function(location)
                    return M.resolve(client.config.root_dir, location, word)
                end, locations)
            end
            return handler(err, result, ctx, config)
        end, bufnr)
    end
end

return M
