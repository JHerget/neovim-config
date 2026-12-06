return {
  {
    "folke/snacks.nvim",
    lazy = false,
    priority = 1000,
    opts = {
      image = { enabled = true },
    },
  },
  {
    "keith/swift.vim",
    ft = "swift",
  },
  {
    "wojciech-kulik/xcodebuild.nvim",
    dependencies = {
      "nvim-telescope/telescope.nvim",
      "MunifTanjim/nui.nvim",
      "nvim-tree/nvim-tree.lua",
      "stevearc/oil.nvim",
      "nvim-treesitter/nvim-treesitter",
    },
    config = function()
      require("xcodebuild").setup({})
      require("jherget.swift_preview").setup({
        refresh_on_save = true,
        debounce = 500,
        initialize_timeout = 15000,
        render_timeout = 180000,
      })
      vim.keymap.set("n", "<leader>xp", function()
        require("jherget.swift_preview").render_at_cursor()
      end, { desc = "Render native SwiftUI preview at cursor" })
      vim.keymap.set("n", "<leader>xP", function()
        require("jherget.swift_preview").render_all()
      end, { desc = "Render all native SwiftUI previews" })
      vim.keymap.set("n", "<leader>xv", "<cmd>SwiftPreviewToggleLayout<CR>", { desc = "Toggle SwiftUI inline/right pane layout" })
      vim.keymap.set("n", "<leader>xc", "<cmd>SwiftPreviewClear<CR>", { desc = "Clear native SwiftUI previews" })
      vim.keymap.set("n", "<leader>xh", "<cmd>SwiftPreviewHealth<CR>", { desc = "Check native SwiftUI preview health" })
      vim.keymap.set("n", "<leader>xr", "<cmd>SwiftPreviewToggleAutoReload<CR>", { desc = "Toggle vertical SwiftUI preview refresh on save" })
    end,
  },
}
