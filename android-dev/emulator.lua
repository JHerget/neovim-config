local M = {}
local installing = {}

local function sdk_tool(directory, name)
  for _, sdk in ipairs({
    vim.env.ANDROID_HOME or "",
    vim.env.ANDROID_SDK_ROOT or "",
    vim.fs.joinpath(vim.fn.expand("~"), "Library", "Android", "sdk"),
  }) do
    if sdk ~= "" then
      local path = vim.fs.joinpath(sdk, directory, name)
      if vim.fn.executable(path) == 1 then return path, sdk end
    end
  end
  local path = vim.fn.exepath(name)
  return path ~= "" and path or nil
end

local function query(command, callback, timeout, env)
  local ok, err = pcall(vim.system, command, { text = true, timeout = timeout or 5000, env = env }, vim.schedule_wrap(callback))
  if not ok then callback({ code = 1, stderr = tostring(err) }) end
end

local function output(result)
  return vim.trim((result.stderr or "") .. "\n" .. (result.stdout or ""))
end

function M.adb()
  return sdk_tool("platform-tools", "adb")
end

function M.list(callback)
  local emulator = sdk_tool("emulator", "emulator")
  if not emulator then return callback({}) end
  query({ emulator, "-list-avds" }, function(result)
    if result.code ~= 0 then return callback(nil, "Could not list Android emulators\n" .. output(result)) end
    local names = vim.split(vim.trim(result.stdout or ""), "\n", { plain = true, trimempty = true })
    table.sort(names)
    callback(names, nil, emulator)
  end)
end

local function profile_command(argument, timeout, callback, env)
  local cli = vim.fn.exepath("android")
  if cli == "" then return callback(nil, "Install the Android CLI to create virtual devices") end

  local _, sdk = sdk_tool("emulator", "emulator")
  local command = { cli, "--no-metrics" }
  if sdk then command[#command + 1] = "--sdk=" .. sdk end
  vim.list_extend(command, { "emulator", "create", argument })
  query(command, function(result)
    if result.code ~= 0 then return callback(nil, output(result)) end
    callback(result.stdout or "")
  end, timeout, env)
end

local function avd_environment()
  local directory = vim.env.ANDROID_AVD_HOME
  if not directory or directory == "" then return end
  directory = vim.fs.normalize(vim.fs.abspath(directory))
  if vim.fs.basename(directory) == "avd" then return { ANDROID_USER_HOME = vim.fs.dirname(directory) } end

  -- Android CLI creates devices in ANDROID_USER_HOME/avd.
  local user_home = vim.env.ANDROID_USER_HOME or vim.fn.expand("~/.android")
  local cli_directory = vim.uv.fs_realpath(vim.fs.joinpath(user_home, "avd"))
  if cli_directory and cli_directory == vim.uv.fs_realpath(directory) then return end
  return nil, "Android CLI needs ANDROID_USER_HOME/avd to point to " .. directory
end

function M.profiles(callback)
  profile_command("--list-profiles", 30000, function(stdout, err)
    if err then return callback(nil, "Could not list emulator profiles\n" .. err) end
    local profiles = {}
    for _, line in ipairs(vim.split(stdout, "\n", { plain = true })) do
      local name = vim.trim(line)
      if name:match("^[%w_][%w_%-]*$") then profiles[#profiles + 1] = name end
    end
    if #profiles == 0 then return callback(nil, "Android CLI returned no emulator profiles") end
    table.sort(profiles)
    callback(profiles)
  end)
end

function M.create(name, callback)
  if installing[name] then
    table.insert(installing[name], callback)
    return
  end
  installing[name] = { callback }
  local function finish(executable, err)
    local callbacks = installing[name]
    installing[name] = nil
    for _, on_finished in ipairs(callbacks) do on_finished(executable, err) end
  end

  M.list(function(names, err, executable)
    if err then return finish(nil, err) end
    if vim.tbl_contains(names, name) then return finish(executable) end
    local env, env_err = avd_environment()
    if env_err then return finish(nil, env_err) end

    profile_command(name, 20 * 60 * 1000, function(_, create_err)
      if create_err then return finish(nil, "Could not install " .. name .. "\n" .. create_err) end
      M.list(function(updated, list_err, installed_executable)
        if list_err then return finish(nil, list_err) end
        if not vim.tbl_contains(updated, name) then
          return finish(nil, "Android CLI finished, but " .. name .. " did not appear in the emulator list")
        end
        finish(installed_executable)
      end)
    end, env)
  end)
end

local function find_running(adb, name, callback)
  query({ adb, "devices" }, function(result)
    if result.code ~= 0 then return callback(nil, "Could not list ADB devices\n" .. output(result)) end
    local devices = {}
    for serial, state in (result.stdout or ""):gmatch("(emulator%-%d+)[ \t]+([^%s]+)") do
      devices[#devices + 1] = { serial = serial, ready = state == "device" }
    end

    local function check(index)
      local device = devices[index]
      if not device then return callback() end
      query({ adb, "-s", device.serial, "emu", "avd", "name" }, function(info)
        if info.code == 0 and vim.trim((info.stdout or ""):match("^[^\n]*")) == name then
          callback(device)
        else
          check(index + 1)
        end
      end)
    end
    check(1)
  end)
end

function M.boot(adb, emulator, name, callback)
  local deadline = vim.uv.hrtime() + 180 * 1e9
  local launch_error
  local function wait_for_boot()
    if vim.uv.hrtime() >= deadline then return callback(nil, "Timed out waiting for " .. name .. " to boot") end
    find_running(adb, name, function(device, err)
      if err then return callback(nil, err) end
      if not device and launch_error then return callback(nil, launch_error) end
      if not device or not device.ready then return vim.defer_fn(wait_for_boot, 1000) end

      query({ adb, "-s", device.serial, "shell", "getprop", "sys.boot_completed" }, function(result)
        if result.code == 0 and vim.trim(result.stdout or "") == "1" then
          callback(device.serial)
        else
          vim.defer_fn(wait_for_boot, 1000)
        end
      end)
    end)
  end

  find_running(adb, name, function(device, err)
    if err then return callback(nil, err) end
    if not device then
      local stderr = {}
      local job = vim.fn.jobstart({ emulator, "-avd", name }, {
        detach = true,
        on_stderr = function(_, lines)
          for _, line in ipairs(lines) do
            if line ~= "" then stderr[#stderr + 1] = line end
          end
          if #stderr > 10 then stderr = vim.list_slice(stderr, #stderr - 9) end
        end,
        on_exit = function(_, code)
          launch_error = ("Emulator %s exited with status %d\n%s"):format(name, code, table.concat(stderr, "\n"))
        end,
      })
      if job <= 0 then return callback(nil, "Could not start emulator " .. name) end
    end
    wait_for_boot()
  end)
end

return M
