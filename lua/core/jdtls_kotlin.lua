local M = { ready = {} }

local running = {}
local pending = {}
local failed = {}
local entries_key = 'org.eclipse.jdt.ls.core.classpathEntries'
local kotlin_plugin = 'org.jetbrains.kotlin:kotlin-maven-plugin'

local function read_file(path)
    local fd = io.open(path, 'r')
    if not fd then
        return nil
    end
    local text = fd:read('*a')
    fd:close()
    return text
end

local function write_file(path, text)
    local fd = assert(io.open(path, 'w'))
    fd:write(text)
    fd:close()
end

function M.uses_kotlin(pom)
    return pom ~= nil and pom:find('<artifactId>kotlin%-maven%-plugin</artifactId>') ~= nil
end

function M.java_release(pom)
    for block in (pom or ''):gmatch('<plugin>(.-)</plugin>') do
        if block:find('<artifactId>maven%-compiler%-plugin</artifactId>') then
            return block:match('<release>%s*(%d+)%s*</release>')
        end
    end
end

function M.patch_classpath(text, cache_root, dirs, release)
    local lines = {}
    for line in text:gmatch('[^\n]+') do
        local ours = line:find('kind="lib"', 1, true) and line:find('path="' .. cache_root, 1, true)
        if not ours then
            local entry = line
            if release and line:find('org.eclipse.jdt.launching.JRE_CONTAINER', 1, true) then
                entry = line:gsub('JavaSE%-[%d%.]+', 'JavaSE-' .. release)
            end
            if line:find('</classpath>', 1, true) then
                for _, dir in ipairs(dirs) do
                    table.insert(lines, ('\t<classpathentry kind="lib" path="%s"/>'):format(dir))
                end
            end
            table.insert(lines, entry)
        end
    end
    return table.concat(lines, '\n') .. '\n'
end

function M.patch_prefs(text, release)
    for _, key in ipairs({ 'codegen.targetPlatform', 'compliance', 'source' }) do
        local name = 'org.eclipse.jdt.core.compiler.' .. key
        text = text:gsub(vim.pesc(name) .. '=[^\n]*', name .. '=' .. release)
    end
    return text
end

function M.fingerprint(root, pom)
    local parts = { pom }
    for path, kind in vim.fs.dir(vim.fs.joinpath(root, 'src'), { depth = math.huge }) do
        if kind == 'file' and path:sub(-3) == '.kt' then
            local stat = assert(vim.uv.fs_stat(vim.fs.joinpath(root, 'src', path)))
            table.insert(parts, ('%s:%d:%d:%d'):format(path, stat.size, stat.mtime.sec, stat.mtime.nsec))
        end
    end
    table.sort(parts)
    return vim.fn.sha256(table.concat(parts, '\n')):sub(1, 12)
end

function M.mirror_dir(root)
    local cache = os.getenv('XDG_CACHE_HOME') or (vim.uv.os_homedir() .. '/.cache')
    return vim.fs.joinpath(cache, 'jdtls', 'kotlin', vim.fs.basename(root) .. '-' .. vim.fn.sha256(root):sub(1, 12))
end

local function prepare_mirror(root, pom)
    local mirror = M.mirror_dir(root)
    vim.fn.mkdir(mirror, 'p')
    for _, name in ipairs({ 'src', '.mvn' }) do
        local source = vim.fs.joinpath(root, name)
        local link = vim.fs.joinpath(mirror, name)
        if vim.uv.fs_stat(source) and not vim.uv.fs_lstat(link) then
            assert(vim.uv.fs_symlink(source, link))
        end
    end
    write_file(vim.fs.joinpath(mirror, 'pom.xml'), pom)
    vim.fs.rm(vim.fs.joinpath(mirror, 'target'), { recursive = true, force = true })
    return mirror
end

local function runtime_for(client, release)
    local runtimes = vim.tbl_get(client.config.settings, 'java', 'configuration', 'runtimes') or {}
    for _, runtime in ipairs(runtimes) do
        if runtime.name == 'JavaSE-' .. release and vim.uv.fs_stat(runtime.path) then
            return runtime.path
        end
    end
end

local function execute(client, command, arguments, done)
    client:request('workspace/executeCommand', { command = command, arguments = arguments }, done)
end

local function refresh_buffers(client)
    for bufnr in pairs(client.attached_buffers) do
        execute(client, 'java.project.refreshDiagnostics', { vim.uri_from_bufnr(bufnr), 'thisFile', false }, function(err)
            if err then
                vim.notify('jdtls: ' .. err.message, vim.log.levels.WARN)
            end
        end)
    end
end

local function refresh_when_loaded(client, root, snapshot, attempts)
    if client:is_stopped() then
        return
    end
    local arguments = { vim.uri_from_fname(root), { entries_key } }
    execute(client, 'java.project.getSettings', arguments, function(err, settings)
        local loaded = not err and vim.iter(settings[entries_key] or {}):any(function(entry)
            return entry.path == snapshot .. '/classes'
        end)
        if loaded then
            client:request('java/buildWorkspace', false, function()
                refresh_buffers(client)
                vim.notify('jdtls: Kotlin classes loaded', vim.log.levels.INFO)
            end)
        elseif attempts > 1 then
            vim.defer_fn(function()
                refresh_when_loaded(client, root, snapshot, attempts - 1)
            end, 500)
        else
            vim.notify('jdtls: Kotlin classes were not picked up, run :LspRestart', vim.log.levels.WARN)
        end
    end)
end

local function apply(client, root, snapshot, release)
    local changes = {}
    local function patch(relative, transform)
        local path = vim.fs.joinpath(root, relative)
        local before = read_file(path)
        if not before then
            return
        end
        local after = transform(before)
        if after ~= before then
            write_file(path, after)
            table.insert(changes, { uri = vim.uri_from_fname(path), type = 2 })
        end
    end

    if release then
        patch('.settings/org.eclipse.jdt.core.prefs', function(text)
            return M.patch_prefs(text, release)
        end)
    end
    patch('.classpath', function(text)
        return M.patch_classpath(text, M.mirror_dir(root), {
            snapshot .. '/classes',
            snapshot .. '/test-classes',
        }, release)
    end)
    if #changes > 0 then
        client:notify('workspace/didChangeWatchedFiles', { changes = changes })
        refresh_when_loaded(client, root, snapshot, 60)
    end
end

local function publish(mirror, snapshot)
    for name in vim.fs.dir(mirror) do
        if vim.startswith(name, 'snapshot-') then
            vim.fs.rm(vim.fs.joinpath(mirror, name), { recursive = true, force = true })
        end
    end
    vim.fn.mkdir(mirror .. '/target/classes', 'p')
    vim.fn.mkdir(mirror .. '/target/test-classes', 'p')
    assert(vim.uv.fs_rename(mirror .. '/target', snapshot))
end

local function compile_errors(output)
    local text = vim.trim((output.stdout or '') .. '\n' .. (output.stderr or ''))
    local errors = vim.tbl_filter(function(line)
        return line:find('%[ERROR%].*%.kt') or line:find('%[ERROR%].*%.java')
    end, vim.split(text, '\n'))
    if #errors == 0 then
        return text:sub(-800)
    end
    return table.concat(vim.list_slice(errors, 1, 3), '\n')
end

function M.sync(client, force)
    local root = client.config.root_dir
    if not root then
        return
    end
    if running[root] then
        pending[root] = true
        return
    end
    local pom = read_file(vim.fs.joinpath(root, 'pom.xml'))
    if not M.uses_kotlin(pom) then
        return
    end

    local release = M.java_release(pom)
    local jdk = release and runtime_for(client, release)
    local mirror = M.mirror_dir(root)
    local fingerprint = M.fingerprint(root, pom)
    if failed[root] == fingerprint and not force then
        return
    end
    local snapshot = vim.fs.joinpath(mirror, 'snapshot-' .. fingerprint)
    if vim.uv.fs_stat(snapshot) then
        apply(client, root, snapshot, jdk and release)
        return
    end
    if vim.fn.executable('mvn') ~= 1 then
        vim.notify('jdtls: mvn is required to compile Kotlin classes', vim.log.levels.WARN)
        return
    end

    running[root] = true
    prepare_mirror(root, pom)
    vim.system({
        'mvn', '-q', '-B',
        kotlin_plugin .. ':compile',
        'compiler:compile',
        kotlin_plugin .. ':test-compile',
    }, { cwd = mirror, text = true, env = { JAVA_HOME = jdk } }, vim.schedule_wrap(function(output)
        running[root] = nil
        if pending[root] then
            pending[root] = nil
            if M.fingerprint(root, read_file(vim.fs.joinpath(root, 'pom.xml')) or '') ~= fingerprint then
                if not client:is_stopped() then
                    M.sync(client)
                end
                return
            end
        end
        if output.code ~= 0 then
            failed[root] = fingerprint
            vim.notify('jdtls: Kotlin compile failed\n' .. compile_errors(output), vim.log.levels.ERROR)
            return
        end
        failed[root] = nil
        publish(mirror, snapshot)
        if not client:is_stopped() then
            apply(client, root, snapshot, jdk and release)
        end
    end))
end

local function sync_ready()
    for _, client in ipairs(vim.lsp.get_clients({ name = 'jdtls' })) do
        if M.ready[client.id] then
            M.sync(client)
        end
    end
end

local group = vim.api.nvim_create_augroup('jdtls-kotlin-sync', { clear = true })
vim.api.nvim_create_autocmd('BufWritePost', { group = group, pattern = '*.kt', callback = sync_ready })
vim.api.nvim_create_autocmd('FocusGained', { group = group, callback = sync_ready })

vim.api.nvim_create_user_command('JdtlsKotlinSync', function()
    local clients = vim.lsp.get_clients({ name = 'jdtls' })
    if #clients == 0 then
        vim.notify('jdtls is not running', vim.log.levels.WARN)
    end
    for _, client in ipairs(clients) do
        M.sync(client, true)
    end
end, { desc = 'Recompile Kotlin classes for jdtls' })

return M
