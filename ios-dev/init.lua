local M = {}
local uv = vim.uv or vim.loop

function M.generate(on_success)
  local cwd = vim.fn.getcwd()
  local path = cwd .. "/project.json"
  if vim.fn.filereadable(path) ~= 1 then
    vim.notify("XcodeGen: project.json not found. Run :XcodeGen init first.", vim.log.levels.ERROR)
    return
  end
  if vim.fn.executable("xcodegen") ~= 1 then
    vim.notify("XcodeGen: xcodegen is not installed. Run: brew install xcodegen", vim.log.levels.ERROR)
    return
  end

  vim.system({ "xcodegen", "generate", "--spec", path }, { cwd = cwd, text = true }, vim.schedule_wrap(function(result)
    if result.code ~= 0 then
      vim.notify("XcodeGen: generation failed\n" .. (result.stderr or "") .. (result.stdout or ""), vim.log.levels.ERROR)
    elseif vim.fn.getcwd() ~= cwd then
      vim.notify("XcodeGen: project generated in " .. cwd .. ". Working directory changed; follow-up action skipped.", vim.log.levels.WARN)
    elseif on_success then
      on_success()
    else
      vim.notify("XcodeGen: project generated in " .. cwd)
    end
  end))
end

local function project_spec(name, bundle_id, version)
  return {
    name = name,
    options = { deploymentTarget = { iOS = version } },
    schemes = {
      [name] = {
        build = { targets = { [name] = "all" } },
        run = { config = "Debug" },
      },
    },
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
end

local function format_spec(spec)
  if vim.fn.executable("jq") ~= 1 then
    error("jq is required to format project.json. Run: brew install jq", 0)
  end
  local result = vim.system({ "jq", "--indent", "2", "." }, { stdin = vim.json.encode(spec), text = true }):wait()
  if result.code ~= 0 then
    error("could not format project.json: " .. (result.stderr or ""), 0)
  end
  return vim.split(vim.trim(result.stdout), "\n", { plain = true })
end

-- Stage files on the project filesystem so each replacement is atomic.
local function write_files(cwd, files)
  local stage = assert(uv.fs_mkdtemp(cwd .. "/.xcodegen-XXXXXX"))
  local installed = {}
  local ok, err = pcall(function()
    for _, file in ipairs(files) do
      local staged = stage .. "/" .. file.name
      assert(vim.fn.writefile(file.lines, staged) == 0, "could not write " .. staged)
      if file.exists then
        assert(uv.fs_link(file.path, staged .. ".original"))
      end
    end
    for _, file in ipairs(files) do
      local staged = stage .. "/" .. file.name
      if file.exists then
        assert(uv.fs_rename(staged, file.path))
      else
        assert(uv.fs_link(staged, file.path))
      end
      table.insert(installed, file)
    end
  end)

  if not ok then
    for _, file in ipairs(installed) do
      local restored, reason
      if file.exists then
        restored, reason = uv.fs_rename(stage .. "/" .. file.name .. ".original", file.path)
      else
        restored, reason = uv.fs_unlink(file.path)
      end
      if not restored then
        error(("could not roll back %s (%s). Staged files are in %s"):format(file.path, reason, stage), 0)
      end
    end
  end
  vim.fn.delete(stage, "rf")
  if not ok then error(err, 0) end
end

local function create_project(cwd, name, bundle_id, version)
  local files = { { name = "project.json" } }
  local existing = {}
  for _, file in ipairs(files) do
    file.path = cwd .. "/" .. file.name
    local stat = uv.fs_lstat(file.path)
    if stat then
      if stat.type ~= "file" and stat.type ~= "link" then
        vim.notify("XcodeGen: cannot replace " .. file.path .. " (" .. stat.type .. ")", vim.log.levels.ERROR)
        return
      end
      file.exists = true
      table.insert(existing, file.name)
    end
  end

  local function save()
    local ok, err = pcall(function()
      files[1].lines = format_spec(project_spec(name, bundle_id, version))
      write_files(cwd, files)
    end)
    if not ok then
      vim.notify("XcodeGen: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    vim.schedule(function()
      vim.cmd("redraw")
      vim.notify("Created " .. files[1].path .. ". Run :XcodeGen to generate the Xcode project.")
    end)
  end

  if #existing == 0 then
    save()
  else
    vim.ui.select({ "Cancel", "Overwrite" }, { prompt = "Replace " .. table.concat(existing, " and ") .. "?" }, function(choice)
      if choice == "Overwrite" then save() end
    end)
  end
end

local function prompt(label, default, validate, callback)
  vim.ui.input({ prompt = label, default = default }, function(value)
    if value == nil then return end
    value = vim.trim(value)
    if validate(value) then
      callback(value)
    else
      vim.notify("XcodeGen: invalid " .. label, vim.log.levels.WARN)
    end
  end)
end

local function valid_app_name(value)
  return value:match("^%a[%w _%-]*$")
end

local function valid_bundle_id(value)
  return value:match("^[%w%-][%w%.%-]*%.[%w%-]+$") and not value:find("%.%.")
end

local function valid_version(value)
  return value:match("^%d+%.%d+$") or value:match("^%d+%.%d+%.%d+$")
end

local function initialize(cwd)
  prompt("App name: ", "MyApp", valid_app_name, function(name)
    local default_id = "com.example." .. name:gsub("[^%w%-]", "")
    prompt("Bundle identifier: ", default_id, valid_bundle_id, function(bundle_id)
      prompt("Minimum iOS version (e.g. 17.0): ", "17.0", valid_version, function(version)
        create_project(cwd, name, bundle_id, version)
      end)
    end)
  end)
end

function M.setup()
  vim.api.nvim_create_user_command("XcodeGen", function(args)
    if args.args == "" then
      M.generate()
    elseif args.args == "init" then
      initialize(vim.fn.getcwd())
    else
      vim.notify("Usage: :XcodeGen [init]", vim.log.levels.ERROR)
    end
  end, {
    nargs = "?",
    complete = function(lead)
      return vim.startswith("init", lead) and { "init" } or {}
    end,
    desc = "Generate an iOS project, or use init to create project.json",
  })
end

return M
