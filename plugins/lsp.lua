local function set_lsp_keymaps(bufnr)
    local function bufmap(mode, lhs, rhs, desc)
        vim.keymap.set(mode, lhs, rhs, { buffer = bufnr, desc = "LSP: " .. desc })
    end

    -- Go-to & Peek
    bufmap("n", "gd", vim.lsp.buf.definition, "Go to definition")
    bufmap("n", "gD", vim.lsp.buf.declaration, "Go to declaration")
    bufmap("n", "gi", vim.lsp.buf.implementation, "Go to implementation")
    bufmap("n", "gr", vim.lsp.buf.references, "List references")

    -- Hover & Signature Help
    bufmap("n", "K", vim.lsp.buf.hover, "Hover documentation")
    bufmap("i", "<C-h>", vim.lsp.buf.signature_help, "Signature help")

    -- Code Actions & Rename
    bufmap("n", "<leader>ca", vim.lsp.buf.code_action, "Code action")
    bufmap("n", "<leader>rn", vim.lsp.buf.rename, "Rename symbol")

    -- Workspace Folder Management
    bufmap("n", "<leader>wa", vim.lsp.buf.add_workspace_folder, "Add workspace folder")
    bufmap("n", "<leader>wr", vim.lsp.buf.remove_workspace_folder, "Remove workspace folder")
    bufmap("n", "<leader>wl", function()
        print(vim.inspect(vim.lsp.buf.list_workspace_folders()))
    end, "List workspace folders")
end

return {
    "neovim/nvim-lspconfig",
    dependencies = {
        "mason-org/mason.nvim",
        "mason-org/mason-lspconfig.nvim",
        "hrsh7th/cmp-nvim-lsp",
    },
    config = function()
        vim.lsp.config("*", {
            capabilities = require("cmp_nvim_lsp").default_capabilities(),
        })

        vim.api.nvim_create_autocmd("LspAttach", {
            group = vim.api.nvim_create_augroup("NvimConfigLspAttach", { clear = true }),
            callback = function(event)
                set_lsp_keymaps(event.buf)
            end,
        })

        vim.lsp.config("sourcekit", {
            cmd = { "xcrun", "sourcekit-lsp" },
            -- Match the Xcode toolchain used to build iOS projects.
            cmd_env = { DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer" },
            filetypes = { "swift", "objc", "objcpp" },
        })

        vim.lsp.config("gopls", {
            settings = {
                gopls = {
                    semanticTokens = true,
                },
            },
        })

        require("mason").setup({
            registries = {
                "github:mason-org/mason-registry",
                "github:Crashdummyy/mason-registry",
            },
        })

        require("mason-lspconfig").setup({
            automatic_enable = { exclude = { "kotlin_lsp" } },
            ensure_installed = {
                "dockerls",
                "jsonls",
                "grammarly",
                "bashls",
                "sqlls",
                "terraformls",
                "eslint",
                "ts_ls",
                "pyright",
                "html",
                "cssls",
                "intelephense",
                "yamlls",
                "lua_ls",
                "gopls",
            },
        })

        vim.lsp.enable("sourcekit")

        vim.diagnostic.config({
            update_in_insert = true,
            virtual_text = true,
            float = {
                focusable = false,
                style = "minimal",
                border = "rounded",
                source = "always",
                header = "",
                prefix = "",
            },
        })
    end,
}
