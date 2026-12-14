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
      require("neovim-config.ios-dev").setup()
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
      local ios_dev = require("neovim-config.ios-dev")
      local android_dev = require("neovim-config.android-dev")
      vim.keymap.set("n", "<leader>xr", function()
        android_dev.dispatch("run", function()
          ios_dev.generate(function() vim.cmd("XcodebuildBuildRun") end)
        end)
      end, { desc = "Build and run for the current platform" })
      vim.keymap.set("n", "<leader>xb", function()
        android_dev.dispatch("build", function()
          ios_dev.generate(function() vim.cmd("XcodebuildBuild") end)
        end)
      end, { desc = "Build for the current platform" })
      vim.keymap.set("n", "<leader>xs", function()
        android_dev.dispatch("setup", function() vim.cmd("XcodebuildSetup") end)
      end, { desc = "Select a simulator or emulator" })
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
