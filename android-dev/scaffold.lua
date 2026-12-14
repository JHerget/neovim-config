local M = {}
local uv = vim.uv
local templates = vim.fs.joinpath(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)), "templates")
local root_files = { "Dockerfile", "docker-compose.yaml", ".dockerignore" }
local keywords = vim.split(table.concat({
  "abstract assert boolean break byte case catch char class const continue default do double else enum extends",
  "false final finally float for fun goto if implements import in instanceof int interface is long native new null",
  "object package private protected public return short static strictfp super switch synchronized this throw throws",
  "transient true try typealias typeof val var void volatile when while",
}, " "), " ")

local function valid_package(value)
  local parts = vim.split(value, ".", { plain = true })
  if #parts < 2 then return false end
  for _, part in ipairs(parts) do
    if not part:match("^[a-zA-Z][a-zA-Z0-9_]*$") or vim.tbl_contains(keywords, part) then return false end
  end
  return true
end

local function conflict(root)
  for _, name in ipairs({ "Android", unpack(root_files) }) do
    if uv.fs_lstat(vim.fs.joinpath(root, name)) then return name .. " already exists in " .. root end
  end
end

local function render(stage, source, target, values)
  local path = vim.fs.joinpath(stage, target)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local lines = vim.fn.readfile(vim.fs.joinpath(templates, source))
  for i, line in ipairs(lines) do
    lines[i] = line:gsub("@([A-Z_]+)@", values)
  end
  assert(vim.fn.writefile(lines, path) == 0, "Could not write " .. path)
end

local function create(root, name, package, min_sdk)
  local label = name:gsub("[\\\"]", "\\%0"):gsub("[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" })
  local values = { APP_LABEL = label, PACKAGE = package, MIN_SDK = tostring(min_sdk), PROJECT_NAME = package:match("[^.]+$") }
  local stage = assert(uv.fs_mkdtemp(vim.fs.joinpath(root, ".android-gen-XXXXXX")))
  local android = vim.fs.joinpath(root, "Android")
  local installed = {}
  local reserved = false
  local ok, err = pcall(function()
    for _, file in ipairs(root_files) do render(stage, file, file, values) end
    for _, file in ipairs({
      "Android/.gitignore",
      "Android/settings.gradle.kts",
      "Android/build.gradle.kts",
      "Android/gradle.properties",
      "Android/app/build.gradle.kts",
      "Android/app/src/main/AndroidManifest.xml",
      "Android/app/src/main/res/values/strings.xml",
    }) do
      render(stage, file, file, values)
    end
    local kotlin = "Android/app/src/main/kotlin/"
    render(stage, kotlin .. "MainActivity.kt", kotlin .. package:gsub("%.", "/") .. "/MainActivity.kt", values)

    -- Reserve the destination and link new root files without overwriting existing files.
    assert(uv.fs_mkdir(android, tonumber("755", 8)))
    reserved = true
    for _, file in ipairs(root_files) do
      local target = vim.fs.joinpath(root, file)
      assert(uv.fs_link(vim.fs.joinpath(stage, file), target))
      installed[#installed + 1] = target
    end
    assert(uv.fs_rename(vim.fs.joinpath(stage, "Android"), android))
  end)
  if not ok then
    for _, path in ipairs(installed) do uv.fs_unlink(path) end
    if reserved then uv.fs_rmdir(android) end
  end
  vim.fn.delete(stage, "rf")
  if not ok then error(err, 0) end
end

local function prompt(label, default, validate, on_valid)
  vim.ui.input({ prompt = label, default = default }, function(value)
    if value == nil then return end
    value = vim.trim(value)
    if validate(value) then
      on_valid(value)
    else
      vim.notify("AndroidGen: invalid " .. label, vim.log.levels.ERROR)
    end
  end)
end

function M.init(root)
  local existing = conflict(root)
  if existing then
    vim.notify("AndroidGen: " .. existing, vim.log.levels.ERROR)
    return
  end
  prompt("App name: ", vim.fs.basename(root), function(value)
    return value ~= "" and not value:find("%c")
  end, function(name)
    local suffix = name:lower():gsub("[^a-z0-9]", "")
    local default_package = "com.example." .. suffix
    if not valid_package(default_package) then default_package = "com.example.app" end
    prompt("Android package name: ", default_package, valid_package, function(package)
      prompt("Minimum Android API (23–37): ", "28", function(value)
        return value:match("^%d+$") and tonumber(value) >= 23 and tonumber(value) <= 37
      end, function(api)
        local ok, err = pcall(create, root, name, package, tonumber(api))
        vim.schedule(function()
          vim.cmd("redraw")
          if ok then
            vim.notify("Android project created in " .. root)
          else
            vim.notify("AndroidGen: " .. tostring(err), vim.log.levels.ERROR)
          end
        end)
      end)
    end)
  end)
end

return M
