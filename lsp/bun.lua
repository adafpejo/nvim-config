local blink = require("blink.cmp")
local lsp_root = require("core.lsp_root")

return {
    cmd = function(dispatchers, config)
        local bin = lsp_root.bun_tsc(config and config.root_dir)
        if not bin then
            return nil
        end
        return vim.lsp.rpc.start({ bin, "--lsp", "--stdio" }, dispatchers)
    end,
    filetypes = {
        "javascript",
        "javascriptreact",
        "javascript.jsx",
        "typescript",
        "typescriptreact",
        "typescript.tsx",
    },
    root_dir = lsp_root.bun_root_dir,
    settings = {
        ["js/ts"] = {
            inlayHints = {
                parameterNames = {
                    enabled = "all",
                    suppressWhenArgumentMatchesName = true,
                },
                parameterTypes = { enabled = true },
                variableTypes = { enabled = true },
                propertyDeclarationTypes = { enabled = true },
                functionLikeReturnTypes = { enabled = true },
                enumMemberValues = { enabled = true },
            },
        },
    },
    capabilities = vim.tbl_deep_extend(
        "force",
        {},
        vim.lsp.protocol.make_client_capabilities(),
        blink.get_lsp_capabilities()
    ),
}
