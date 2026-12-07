local M = {}
local instance
local defaults = { refresh_on_save = true, debounce = 500, initialize_timeout = 15000, render_timeout = 180000 }

function M.setup(opts)
  opts = vim.tbl_extend("force", defaults, opts or {})
  for _, name in ipairs({ "debounce", "initialize_timeout", "render_timeout" }) do
    assert(type(opts[name]) == "number" and opts[name] >= (name == "debounce" and 0 or 1), name .. " must be a positive duration in milliseconds")
  end
  assert(type(opts.refresh_on_save) == "boolean", "refresh_on_save must be a boolean")
  if instance then instance:close() end
  instance = require("neovim-config.swiftui_preview.controller").new(opts)
  local group = vim.api.nvim_create_augroup("NvimConfigSwiftUIPreview", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", { group = group, pattern = "*.swift",
    callback = function(args) instance:on_save(args.buf) end })
  vim.api.nvim_create_autocmd("BufWipeout", { group = group, callback = function(args)
    instance:clear(args.buf); instance.states[args.buf] = nil
  end })
  vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = function() instance:close() end })
  for name, callback in pairs({ SwiftUIPreview = M.render_at_cursor, SwiftUIPreviewAll = M.render_all,
    SwiftUIPreviewClear = M.clear, SwiftUIPreviewHealth = M.health,
    SwiftUIPreviewToggleLayout = M.toggle_layout, SwiftUIPreviewToggleAutoReload = M.toggle_auto_reload }) do
    vim.api.nvim_create_user_command(name, callback, { desc = name, force = true })
  end
end

local function get()
  if not instance then M.setup() end
  return instance
end

function M.render_at_cursor() get():render(0, false) end
function M.render_all() get():render(0, true) end
function M.clear() get():clear(0) end
function M.toggle_layout() return get():toggle_layout(0) end

function M.toggle_auto_reload()
  local current = get()
  local enabled = current:toggle_auto_reload()
  current:notify("Vertical preview reload on save " .. (enabled and "enabled" or "disabled"))
  return enabled
end

function M.health()
  local current = get()
  local lines = { "SwiftUI preview", "Developer directory: " .. (vim.env.DEVELOPER_DIR or "xcode-select default") }
  local _, display_error = current.display.check()
  lines[#lines + 1] = display_error or "Preview image dependencies: ready"
  local ok = pcall(vim.treesitter.language.add, "swift")
  lines[#lines + 1] = "Swift parser: " .. (ok and "ready" or "missing")
  local function report()
    vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO, { title = "SwiftUI preview health" })
  end
  vim.system({ "xcrun", "mcp-server", "status", "--format", "json" }, { text = true }, vim.schedule_wrap(function(result)
    if current.closed then return end
    local decoded, status = pcall(vim.json.decode, result.stdout or "")
    if result.code ~= 0 or not decoded then
      lines[#lines + 1] = "Cannot inspect Xcode service: " .. (result.stderr or "")
      lines[#lines + 1] = "Set DEVELOPER_DIR to /Applications/Xcode.app/Contents/Developer"
      report(); return
    end
    lines[#lines + 1] = "Headless service: " .. vim.inspect(status)
    if not (status.permission or {}).enabled then report(); return end
    local xcode = require("neovim-config.swiftui_preview.xcode")
    local settings = xcode.settings()
    lines[#lines + 1] = "Configured project: " .. (settings.projectFile or "discover on first render")
    lines[#lines + 1] = "Configured scheme: " .. (settings.scheme or "Xcode default")
    lines[#lines + 1] = "Configured destination: " .. (settings.deviceName or "Xcode default")
    current.backend.client:connect(function(client, err)
      if not client then lines[#lines + 1] = err; report(); return end
      lines[#lines + 1] = "MCP protocol: " .. client.protocol_version
      client:list_tools(function(tools, tool_error)
        if not tools then lines[#lines + 1] = tool_error; report(); return end
        local profile, schema_error = xcode.validate(tools)
        lines[#lines + 1] = schema_error or ("RenderPreview snapshot schema: " .. profile.path)
        if not tools.XcodeListWorkspaces then report(); return end
        current.backend:call("XcodeListWorkspaces", vim.empty_dict(), function(workspaces, workspace_error)
          lines[#lines + 1] = workspace_error or ("Open workspaces: " .. (workspaces.message or vim.inspect(workspaces)))
          report()
        end)
      end)
    end)
  end))
end

return M
