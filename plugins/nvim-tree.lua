return {
    "nvim-tree/nvim-tree.lua",
    tag = "nvim-tree-v1.19.0",
    config = function()
        vim.g.loaded_netrw = 1
        vim.g.loaded_netrwPlugin = 1

        vim.keymap.set("n", "<leader>e" ,":NvimTreeToggle<CR>")

        require("nvim-tree").setup({
            renderer = {
                icons = {
                    glyphs = {
                        folder = {
                            arrow_closed = "→",
                            arrow_open = "↓"
                        },
                    },
                },
            },
            actions = {
                open_file = {
                    window_picker = {
                        enable = false,
                    },
                },
            },
        })
    end
}
