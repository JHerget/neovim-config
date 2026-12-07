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
    init = function()
      require("neovim-config.xcodegen").setup()
    end,
    dependencies = {
      "nvim-telescope/telescope.nvim",
      "MunifTanjim/nui.nvim",
      "nvim-tree/nvim-tree.lua",
      "stevearc/oil.nvim",
      "nvim-treesitter/nvim-treesitter",
    },
    config = function()
      require("xcodebuild").setup({})
      local xcodegen = require("neovim-config.xcodegen")
      vim.keymap.set("n", "<leader>xr", function()
        xcodegen.generate(function() vim.cmd("XcodebuildBuildRun") end)
      end, { desc = "Generate Xcode project, build and run" })
      vim.keymap.set("n", "<leader>xb", function()
        xcodegen.generate(function() vim.cmd("XcodebuildBuild") end)
      end, { desc = "Generate Xcode project and build" })
      vim.keymap.set("n", "<leader>xs", "<cmd>XcodebuildSetup<CR>", { desc = "Set up Xcode project and device" })
      local preview = require("neovim-config.swiftui_preview")
      preview.setup({
        refresh_on_save = true,
        debounce = 500,
        initialize_timeout = 15000,
        render_timeout = 180000,
      })
      vim.keymap.set("n", "<leader>xp", preview.render_at_cursor, { desc = "Render native SwiftUI preview at cursor" })
      vim.keymap.set("n", "<leader>xP", preview.render_all, { desc = "Render all native SwiftUI previews" })
      vim.keymap.set("n", "<leader>xv", "<cmd>SwiftUIPreviewToggleLayout<CR>", { desc = "Toggle SwiftUI inline/right pane layout" })
      vim.keymap.set("n", "<leader>xc", "<cmd>SwiftUIPreviewClear<CR>", { desc = "Clear native SwiftUI previews" })
      vim.keymap.set("n", "<leader>xh", "<cmd>SwiftUIPreviewHealth<CR>", { desc = "Check native SwiftUI preview health" })
    end,
  },
}
