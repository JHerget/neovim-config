local M = {}
local uv = vim.uv
local busy = {}
local container_apk = "/workspace/Android/app/build/outputs/apk/debug/app-debug.apk"

local function run(command, cwd, description, on_success, on_error)
  local ok, err = pcall(vim.system, command, { cwd = cwd, text = true }, vim.schedule_wrap(function(result)
    if result.code == 0 then
      on_success(result.stdout or "")
    else
      local output = vim.trim((result.stdout or "") .. "\n" .. (result.stderr or ""))
      on_error(description .. " (exit " .. result.code .. ")\n" .. output)
    end
  end))
  if not ok then on_error(description .. "\n" .. tostring(err)) end
end

function M.start(root, device)
  if busy[root] then
    vim.notify("Android: a build is already in progress for " .. root, vim.log.levels.WARN)
    return
  end
  if vim.fn.executable("docker") ~= 1 then
    vim.notify("Android: Docker with the Compose plugin is required", vim.log.levels.ERROR)
    return
  end
  busy[root] = true
  local function finish(err)
    busy[root] = nil
    if err then vim.notify("Android: " .. err, vim.log.levels.ERROR) end
  end
  local function compose(args, description, on_success, on_error)
    local command = vim.list_extend({ "docker", "compose", "--file", "docker-compose.yaml" }, args)
    run(command, root, description, on_success, on_error or finish)
  end

  local function export()
    local artifacts = vim.fs.joinpath(root, "artifacts")
    local apk = vim.fs.joinpath(artifacts, "app-debug.apk")
    local ok, err = pcall(vim.fn.mkdir, artifacts, "p")
    if not ok then return finish(tostring(err)) end
    local fd, temporary = uv.fs_mkstemp(vim.fs.joinpath(artifacts, ".app-debug-XXXXXX"))
    if not fd then return finish(temporary) end
    uv.fs_close(fd)

    compose({ "cp", "android:" .. container_apk, temporary }, "Could not export the debug APK", function()
      local moved, move_err = uv.fs_rename(temporary, apk)
      if not moved then
        uv.fs_unlink(temporary)
        return finish(move_err)
      end
      if not device then
        finish()
        vim.notify("Android: built " .. apk)
        return
      end

      vim.notify("Android: waiting for " .. device.name)
      require("neovim-config.android-dev.emulator").boot(device.adb, device.emulator, device.name, function(serial, boot_err)
        if boot_err then return finish(boot_err) end
        run({ device.adb, "-s", serial, "install", "-r", apk }, root, "APK installation failed", function()
          finish()
          vim.notify("Android: installed " .. apk .. " on " .. device.name)
        end, finish)
      end)
    end, function(copy_err)
      uv.fs_unlink(temporary)
      finish(copy_err)
    end)
  end

  vim.notify("Android: building the debug APK in Docker")
  compose({ "up", "-d", "android" }, "Could not start the Docker builder", function()
    compose({ "exec", "-T", "android", "gradle", "--console=plain", "-p", "Android", ":app:assembleDebug" },
      "Gradle build failed", export)
  end)
end

return M
