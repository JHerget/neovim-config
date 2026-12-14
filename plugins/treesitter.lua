local langs = {
     "bash",
     "c_sharp",
     "css",
     "csv",
     "dockerfile",
     "go",
     "html",
     "http",
     "javascript",
     "json",
     "kotlin",
     "lua",
     "php",
     "python",
     "regex",
     "sql",
     "swift",
     "typescript",
     "vim",
     "yaml"
 }

return {
     "nvim-treesitter/nvim-treesitter",
     branch = "main",
     lazy = false,
     build = ":TSUpdate",
     config = function()
         local treesitter = require("nvim-treesitter")

         treesitter.setup({
             install_dir = vim.fn.stdpath("data") .. "/site",
         })
         treesitter.install(langs)

        vim.api.nvim_create_autocmd("FileType", {
          -- Some parser names differ from their corresponding filetype.
          pattern = vim.list_extend(vim.deepcopy(langs), { "cs", "sh" }),
          callback = function(args)
            local max_filesize = 100 * 1024 -- 100 KB
            local ok, stats = pcall(vim.uv.fs_stat, vim.api.nvim_buf_get_name(args.buf))
            if ok and stats and stats.size > max_filesize then
              return
            end

            pcall(vim.treesitter.start, args.buf)
          end,
        })
     end
 }
