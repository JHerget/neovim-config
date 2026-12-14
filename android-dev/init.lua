local M = {}
local uv = vim.uv
local pending_selections = {}

local function select(title, options, callback, entry_maker)
  local actions = require("telescope.actions")
  local state = require("telescope.actions.state")
  require("telescope.pickers").new(require("telescope.themes").get_dropdown({}), {
    prompt_title = title,
    finder = require("telescope.finders").new_table({ results = options, entry_maker = entry_maker }),
    sorter = require("telescope.config").values.generic_sorter({}),
    attach_mappings = function(buffer)
      actions.select_default:replace(function()
        local entry = state.get_selected_entry()
        actions.close(buffer)
        if entry then callback(entry.value) end
      end)
      return true
    end,
  }):find()
end

local function select_emulator(root, for_run, callback)
  local emulator = require("neovim-config.android-dev.emulator")
  local state_dir = vim.fs.joinpath(vim.fn.stdpath("state"), "android-dev")
  local state_file = vim.fs.joinpath(state_dir, vim.fn.sha256(root))
  local function choose(name, executable, save)
    local adb = for_run and emulator.adb()
    if for_run and not adb then
      return vim.notify("Android: adb was not found. Install Android SDK platform-tools.", vim.log.levels.ERROR)
    end
    if save then
      local ok = pcall(function()
        vim.fn.mkdir(state_dir, "p")
        assert(vim.fn.writefile({ name }, state_file) == 0)
      end)
      if not ok then vim.notify("Android: could not save the emulator selection", vim.log.levels.WARN) end
    end
    callback({ name = name, adb = adb, emulator = executable })
  end

  emulator.list(function(names, err, executable)
    if err then return vim.notify("Android: " .. err, vim.log.levels.ERROR) end
    if for_run and vim.fn.filereadable(state_file) == 1 then
      local saved = vim.fn.readfile(state_file, "", 1)[1]
      if vim.tbl_contains(names, saved) then return choose(saved, executable) end
    end

    emulator.profiles(function(profiles, profile_err)
      if profile_err then
        vim.notify("Android: " .. profile_err, #names > 0 and vim.log.levels.WARN or vim.log.levels.ERROR)
        if #names == 0 then return end
      end
      local options = {}
      for _, name in ipairs(names) do
        options[#options + 1] = { name = name, installed = true }
      end
      for _, name in ipairs(profiles or {}) do
        if not vim.tbl_contains(names, name) then options[#options + 1] = { name = name } end
      end

      select("Select Android Emulator", options, function(option)
        local selection = {}
        pending_selections[root] = selection
        local function on_selected(installed, install_err)
          if pending_selections[root] ~= selection then return end
          pending_selections[root] = nil
          if install_err then return vim.notify("Android: " .. install_err, vim.log.levels.ERROR) end
          choose(option.name, installed, true)
        end
        if option.installed then return on_selected(executable) end
        vim.notify("Android: installing " .. option.name)
        emulator.create(option.name, on_selected)
      end, function(option)
        local label = option.name .. (option.installed and " (installed)" or " (install)")
        return { value = option, display = label, ordinal = label }
      end)
    end)
  end)
end

local function android_root(start)
  local candidates = vim.fs.find("docker-compose.yaml", { path = start, upward = true, type = "file", limit = math.huge })
  for _, compose in ipairs(candidates) do
    local root = vim.fs.dirname(compose)
    if uv.fs_stat(vim.fs.joinpath(root, "Android", "settings.gradle.kts")) then
      return uv.fs_realpath(root) or root
    end
  end
end

local function has_ios_project(root)
  if uv.fs_stat(vim.fs.joinpath(root, "project.json")) then return true end
  for name, kind in vim.fs.dir(root) do
    if kind == "directory" and (name:match("%.xcodeproj$") or name:match("%.xcworkspace$")) then return true end
  end
  return false
end

local function android_action(action, root)
  if action == "setup" then
    select_emulator(root, false, function(device) vim.notify("Android: selected " .. device.name) end)
  elseif action == "build" then
    require("neovim-config.android-dev.build").start(root)
  elseif action == "run" then
    select_emulator(root, true, function(device)
      require("neovim-config.android-dev.build").start(root, device)
    end)
  end
end

function M.dispatch(action, ios_action)
  local file = vim.bo.buftype == "" and vim.api.nvim_buf_get_name(0) or ""
  local cwd = vim.fn.getcwd()
  local directory = file ~= "" and vim.fs.dirname(file) or cwd
  local root = android_root(directory) or (directory ~= cwd and android_root(cwd))
  if not root then return ios_action() end

  local function android()
    android_action(action, root)
  end
  if not has_ios_project(root) then return android() end

  local path = file ~= "" and file or cwd
  path = uv.fs_realpath(path) or vim.fs.joinpath(uv.fs_realpath(directory) or directory, vim.fs.basename(path))
  local relative = vim.fs.relpath(root, path)
  if relative == "Android" or (relative and vim.startswith(relative, "Android/"))
    or vim.tbl_contains({ "Dockerfile", "docker-compose.yaml", ".dockerignore" }, relative) then
    return android()
  end
  if vim.bo.filetype == "swift" or (relative and (relative:match("%.swift$") or relative:match("^Swift/")))
    or vim.tbl_contains({ "project.json", "buildServer.json" }, relative) then
    return ios_action()
  end

  select("Select Project Platform", { "iOS", "Android" }, function(platform)
    if platform == "Android" then android() else ios_action() end
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("AndroidGen", function(args)
    if args.args == "init" then
      require("neovim-config.android-dev.scaffold").init(vim.fn.getcwd())
    else
      vim.notify("Usage: :AndroidGen init", vim.log.levels.ERROR)
    end
  end, {
    nargs = "?",
    complete = function(lead) return vim.startswith("init", lead) and { "init" } or {} end,
    desc = "Create a Docker-based Android Gradle project",
  })
end

return M
