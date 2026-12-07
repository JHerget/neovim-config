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
      vim.api.nvim_create_user_command("XcodeGen", function(args)
        local cwd = vim.fn.getcwd()
        local path = cwd .. "/project.json"
        if args.args == "" then
          if vim.fn.filereadable(path) ~= 1 then
            vim.notify("XcodeGen: project.json not found. Run :XcodeGen init first.", vim.log.levels.ERROR)
            return
          end
          if vim.fn.executable("xcodegen") ~= 1 then
            vim.notify("XcodeGen: xcodegen is not installed. Run: brew install xcodegen", vim.log.levels.ERROR)
            return
          end
          vim.system({ "xcodegen", "generate", "--spec", path }, { cwd = cwd, text = true }, function(result)
            vim.schedule(function()
              if result.code ~= 0 then
                vim.notify("XcodeGen: generation failed\n" .. (result.stderr or "") .. (result.stdout or ""), vim.log.levels.ERROR)
                return
              end
              if vim.fn.getcwd() ~= cwd then
                vim.notify("XcodeGen: project generated in " .. cwd .. ". Run :XcodebuildSetup from that directory.", vim.log.levels.WARN)
                return
              end
              vim.cmd("XcodebuildSetup")
            end)
          end)
          return
        elseif args.args ~= "init" then
          vim.notify("Usage: :XcodeGen [init]", vim.log.levels.ERROR)
          return
        end

        local function prompt(label, default, validate, callback)
          vim.ui.input({ prompt = label, default = default }, function(value)
            if value == nil then
              return
            end
            value = vim.trim(value)
            if not validate(value) then
              vim.notify("XcodeGen: invalid " .. label, vim.log.levels.WARN)
              return
            end
            callback(value)
          end)
        end

        local function write_spec(spec)
          local ok, err = pcall(function()
            if vim.fn.executable("jq") ~= 1 then
              error("jq is required to format project.json. Run: brew install jq")
            end
            local formatted = vim.system({ "jq", "--indent", "2", "." }, {
              stdin = vim.json.encode(spec),
              text = true,
            }):wait()
            if formatted.code ~= 0 then
              error("could not format project.json: " .. (formatted.stderr or ""))
            end
            local lines = vim.split(vim.trim(formatted.stdout), "\n", { plain = true })
            if vim.fn.writefile(lines, path) ~= 0 then
              error("could not write " .. path)
            end
          end)
          if not ok then
            vim.notify("XcodeGen: " .. tostring(err), vim.log.levels.ERROR)
            return
          end
          vim.schedule(function()
            vim.cmd("redraw")
            vim.notify("\nCreated " .. path .. ". Run :XcodeGen to generate the project and configure xcodebuild.nvim.")
          end)
        end

        prompt("App name: ", "MyApp", function(value)
          return value:match("^%a[%w _%-]*$") ~= nil
        end, function(name)
          local bundle_default = "com.example." .. name:gsub("[^%w%-]", "")
          prompt("Bundle identifier: ", bundle_default, function(value)
            if not value:find("%.") or value:find("%.%.") or value:match("^%.") or value:match("%.$") then
              return false
            end
            return value:match("^[%w%.%-]+$") ~= nil
          end, function(bundle_id)
            prompt("Minimum iOS version (e.g. 17.0): ", "17.0", function(value)
              return value:match("^%d+%.%d+$") ~= nil or value:match("^%d+%.%d+%.%d+$") ~= nil
            end, function(version)
              local spec = {
                name = name,
                options = { deploymentTarget = { iOS = version } },
                targets = {
                  [name] = {
                    type = "application",
                    platform = "iOS",
                    sources = { { path = ".", excludes = { "DerivedData", "build" } } },
                    settings = {
                      base = {
                        PRODUCT_BUNDLE_IDENTIFIER = bundle_id,
                        GENERATE_INFOPLIST_FILE = "YES",
                        INFOPLIST_KEY_UIApplicationSceneManifest_Generation = "YES",
                        INFOPLIST_KEY_UILaunchScreen_Generation = "YES",
                        TARGETED_DEVICE_FAMILY = "1,2",
                      },
                    },
                  },
                },
              }
              if (vim.uv or vim.loop).fs_lstat(path) then
                vim.ui.select({ "Cancel", "Overwrite" }, { prompt = "Replace " .. path .. "?" }, function(choice)
                  if choice == "Overwrite" then
                    write_spec(spec)
                  end
                end)
              else
                write_spec(spec)
              end
            end)
          end)
        end)
      end, {
        nargs = "?",
        complete = function(lead)
          return vim.startswith("init", lead) and { "init" } or {}
        end,
        desc = "Generate and configure an iOS project, or use init to create project.json",
      })

      -- Allow project commands from any buffer, including project.json and explorers.
      -- Expand only when the entire command line is the lowercase shortcut.
      vim.cmd([[cnoreabbrev <expr> build getcmdtype() ==# ':' && getcmdline() ==# 'build' ? 'XcodebuildBuild' : 'build']])
      vim.cmd([[cnoreabbrev <expr> run getcmdtype() ==# ':' && getcmdline() ==# 'run' ? 'XcodebuildBuildRun' : 'run']])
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
      require("neovim-config.swiftui_preview").setup({
        refresh_on_save = true,
        debounce = 500,
        initialize_timeout = 15000,
        render_timeout = 180000,
      })
      vim.keymap.set("n", "<leader>xp", function()
        require("neovim-config.swiftui_preview").render_at_cursor()
      end, { desc = "Render native SwiftUI preview at cursor" })
      vim.keymap.set("n", "<leader>xP", function()
        require("neovim-config.swiftui_preview").render_all()
      end, { desc = "Render all native SwiftUI previews" })
      vim.keymap.set("n", "<leader>xv", "<cmd>SwiftUIPreviewToggleLayout<CR>", { desc = "Toggle SwiftUI inline/right pane layout" })
      vim.keymap.set("n", "<leader>xc", "<cmd>SwiftUIPreviewClear<CR>", { desc = "Clear native SwiftUI previews" })
      vim.keymap.set("n", "<leader>xh", "<cmd>SwiftUIPreviewHealth<CR>", { desc = "Check native SwiftUI preview health" })
    end,
  },
}
