return {
  "AlexandrosAlexiou/kotlin.nvim",
  ft = { "kotlin" },
  init = function()
    require("neovim-config.android-dev").setup()
  end,
  dependencies = {
    "mason-org/mason.nvim",
    "mason-org/mason-lspconfig.nvim",
    "stevearc/oil.nvim",
    "folke/trouble.nvim",
  },
  opts = {},
}
