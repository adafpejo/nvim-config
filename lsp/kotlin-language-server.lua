local root_files = {
  'settings.gradle',
  'settings.gradle.kts',
  'build.xml',
  'pom.xml',
  'build.gradle',
  'build.gradle.kts',
}

---@type vim.lsp.Config
return {
  filetypes = { 'kotlin' },
  root_markers = root_files,
  cmd = { vim.fn.stdpath('data') .. '/mason/bin/kotlin-language-server' },
  cmd_env = {
    JAVA_HOME = vim.fn.expand('~/.local/share/mise/installs/java/temurin-21.0.10+7.0.LTS'),
  },
  before_init = function(params, config)
    local root = config.root_dir or vim.fn.getcwd()
    local storage = vim.fn.stdpath('cache') .. '/kotlin-language-server/' .. vim.fn.sha256(root):sub(1, 12)
    vim.fn.mkdir(storage, 'p')
    params.initializationOptions = { storagePath = storage }
  end,
}
