local Client = require("neovim-config.swiftui_preview.transport")
local M = {}
local Backend = {}
Backend.__index = Backend

local function canonical(path)
  return path and (vim.uv.fs_realpath(path) or vim.fs.normalize(vim.fn.fnamemodify(path, ":p")))
end

function M.settings()
  local ok, config = pcall(require, "xcodebuild.project.config")
  return ok and config.settings or {}
end

function M.context_key()
  local s = M.settings()
  return vim.json.encode({ vim.fn.getcwd(), s.projectFile or "", s.workingDirectory or "",
    s.scheme or "", s.destination or "", s.platform or "", s.os or "", s.deviceName or "" })
end

function M.decode(result)
  if not result then return nil, "Empty MCP tool result" end
  local texts = {}
  for _, item in ipairs(result.content or {}) do
    if item.type == "text" then texts[#texts + 1] = item.text end
  end
  if result.isError then
    for i, value in ipairs(texts) do
      local ok, decoded = pcall(vim.json.decode, value)
      if ok and type(decoded) == "table" and type(decoded.data) == "string" then texts[i] = decoded.data end
    end
    return nil, table.concat(texts, "\n") ~= "" and table.concat(texts, "\n") or "MCP tool failed"
  end
  if type(result.structuredContent) == "table" then return result.structuredContent end
  for _, value in ipairs(texts) do
    local ok, decoded = pcall(vim.json.decode, value)
    if ok and type(decoded) == "table" then return decoded end
  end
  return nil, table.concat(texts, "\n") ~= "" and table.concat(texts, "\n") or "Unrecognized MCP tool result"
end

function M.validate(tools)
  local preview, open = tools.RenderPreview, tools.XcodeOpenWorkspace
  local p = preview and preview.inputSchema and preview.inputSchema.properties or {}
  if not (p.workspaceIdentifier and p.sourceFilePath and p.previewDefinitionIndexInFile)
    or not open or not ((open.inputSchema or {}).properties or {}).path or not tools.XcodeGlob or not tools.XcodeRead then
    return nil, "Headless Xcode MCP workspace and native RenderPreview tools are required"
  end
  local allowed = { workspaceIdentifier = true, sourceFilePath = true, previewDefinitionIndexInFile = true, timeout = true }
  for _, field in ipairs(preview.inputSchema.required or {}) do
    if not allowed[field] then return nil, "Unsupported required RenderPreview field: " .. field end
  end
  local output = (preview.outputSchema or {}).properties or {}
  if output.snapshot and ((output.snapshot.properties or {}).path) then return { path = "snapshot" } end
  if output.previewSnapshotPath then return { path = "previewSnapshotPath" } end
  return nil, "Unsupported RenderPreview snapshot output schema"
end

function M.source_lines(content)
  -- Xcode 27.2 returns an additional escaped representation inside content,
  -- rather than actual line separators. Decode once, preserving Swift escapes.
  if not content:find("\n", 1, true) and content:find("\\t", 1, true) then
    local escapes = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f", ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }
    content = content:gsub('\\([ntrbf"\\/])', function(c) return escapes[c] end)
  end
  local lines = vim.split(content, "\n", { plain = true })
  if lines[#lines] == "" then table.remove(lines) end
  for i, line in ipairs(lines) do lines[i] = line:gsub("^%s*%d+\t", "", 1) end
  return lines
end

function M.new(opts)
  return setmetatable({ client = Client.new(opts), opts = opts, choices = {}, selections = {} }, Backend)
end

function Backend:select(items, options, callback)
  local token = {}
  self.selections[token] = callback
  vim.ui.select(items, options, function(choice)
    if self.selections[token] then
      self.selections[token] = nil
      callback(choice)
    end
  end)
end

function Backend:call(name, args, callback)
  self.client:call(name, args, function(result, err)
    if err then callback(nil, err); return end
    local data, decode_error = M.decode(result)
    callback(data, decode_error)
  end)
end

function Backend:project(file, callback)
  local settings = M.settings()
  if settings.projectFile then
    local base = settings.workingDirectory or vim.fn.getcwd()
    local project = settings.projectFile
    if not vim.startswith(project, "/") then project = vim.fs.joinpath(base, project) end
    callback(canonical(project)); return
  end
  local dir = vim.fs.dirname(file)
  if self.choices[dir] then callback(self.choices[dir]); return end
  local candidates = {}
  local cursor = dir
  while cursor and cursor ~= "/" do
    for name, kind in vim.fs.dir(cursor) do
      if kind == "directory" and (name:match("%.xcodeproj$") or name:match("%.xcworkspace$")) then
        candidates[#candidates + 1] = canonical(vim.fs.joinpath(cursor, name))
      end
    end
    if #candidates > 0 then break end
    cursor = vim.fs.dirname(cursor)
  end
  if #candidates == 0 then callback(nil, "No Xcode project found; run :XcodebuildSetup"); return end
  table.sort(candidates)
  if #candidates == 1 then self.choices[dir] = candidates[1]; callback(candidates[1]); return end
  self:select(candidates, { prompt = "SwiftUI preview workspace:" }, function(choice)
    if choice then self.choices[dir] = choice; callback(choice)
    else callback(nil, "Workspace selection cancelled") end
  end)
end

function Backend:prepare(file, callback)
  self:project(file, function(project, project_error)
    if not project then callback(nil, project_error); return end
    self.client:connect(function(_, err)
      if err then callback(nil, err .. ". Check headless service and client permissions with :SwiftUIPreviewHealth"); return end
      self.client:list_tools(function(tools, list_error)
        if not tools then callback(nil, list_error); return end
        local profile, schema_error = M.validate(tools)
        if not profile then callback(nil, schema_error); return end
        self.profile, self.tools = profile, tools
        self:call("XcodeOpenWorkspace", { path = project }, function(workspace, open_error)
          if not workspace or type(workspace.workspaceIdentifier) ~= "string" then
            callback(nil, open_error or "Xcode did not return a workspace identifier"); return
          end
          local ctx = { project = canonical(workspace.workspacePath or project),
            workspace = workspace.workspaceIdentifier, settings = vim.deepcopy(M.settings()),
            active_destination = workspace.activeRunDestination }
          self.last_workspace = ctx
          local function prepared()
            self:select_run_destination(ctx, callback)
          end
          self:select_scheme(ctx, workspace.activeScheme, function(selected, scheme_error)
            if not selected then callback(nil, scheme_error); return end
            prepared()
          end)
        end)
      end)
    end)
  end)
end

function Backend:select_scheme(ctx, active_scheme, callback)
  local function switch(scheme)
    if not self.tools.XcodeSwitchScheme then
      callback(nil, "Xcode scheme selection is unavailable; select a scheme with :XcodebuildSetup"); return
    end
    self:call("XcodeSwitchScheme", { workspaceIdentifier = ctx.workspace, schemeName = scheme }, function(result, err)
      if not result then callback(nil, err); return end
      ctx.active_destination = result.activeDestinationDisplayTitle or ctx.active_destination
      callback(ctx)
    end)
  end
  if ctx.settings.scheme and ctx.settings.scheme ~= "" then switch(ctx.settings.scheme); return end
  if active_scheme and active_scheme ~= "" then callback(ctx); return end
  if not self.tools.XcodeListSchemes then
    callback(nil, "No active Xcode scheme; select one with :XcodebuildSetup"); return
  end
  self:call("XcodeListSchemes", { workspaceIdentifier = ctx.workspace }, function(result, err)
    if not result then callback(nil, err); return end
    if result.activeSchemeName and result.activeSchemeName ~= "" then callback(ctx); return end
    local schemes = result.schemes or {}
    if #schemes == 0 then
      callback(nil, "No schemes found in " .. ctx.project .. ". Run :XcodeGen, then :XcodebuildSetup to select the project and scheme."); return
    end
    if #schemes == 1 and not result.truncated then
      switch(schemes[1].disambiguatedName or schemes[1].name); return
    end
    self:select(schemes, {
      prompt = "SwiftUI preview scheme:",
      format_item = function(scheme) return scheme.disambiguatedName or scheme.name end,
    }, function(choice)
      if choice then switch(choice.disambiguatedName or choice.name)
      else callback(nil, "Scheme selection cancelled") end
    end)
  end)
end

function Backend:select_run_destination(ctx, callback)
  local s = ctx.settings
  if not s.deviceName or not s.os or not self.tools.XcodeListRunDestinations or not self.tools.XcodeSwitchRunDestination then
    callback(ctx); return
  end
  self:call("XcodeListRunDestinations", { workspaceIdentifier = ctx.workspace }, function(list, err)
    if not list then callback(nil, err); return end
    local matches = {}
    for _, item in ipairs(list.destinations or {}) do
      local title = item.displayTitle or ""
      local name_matches = title == s.deviceName or vim.startswith(title, s.deviceName .. " (")
      if item.isEligible and not item.isGenericDevice and name_matches and item.osVersion == s.os
        and (not s.platform or item.isSimulator == (s.platform:find("Simulator", 1, true) ~= nil)) then
        matches[#matches + 1] = item
      end
    end
    if #matches ~= 1 then callback(ctx); return end
    if matches[1].isActive then ctx.active_destination = matches[1].displayTitle; callback(ctx); return end
    self:call("XcodeSwitchRunDestination", { workspaceIdentifier = ctx.workspace, displayTitle = matches[1].displayTitle }, function(result, switch_error)
      if not result then callback(nil, switch_error); return end
      ctx.active_destination = result.activeDestinationDisplayTitle
      callback(ctx)
    end)
  end)
end

function Backend:source_path(ctx, file, callback)
  ctx.paths = ctx.paths or {}
  if ctx.paths[file] then callback(ctx.paths[file]); return end
  local disk = vim.fn.readfile(file)
  local basename = vim.fs.basename(file):gsub("([*?%[%]])", "[%1]")
  self:call("XcodeGlob", { workspaceIdentifier = ctx.workspace, pattern = "**/" .. basename }, function(found, err)
    if not found then callback(nil, err); return end
    if found.truncated then callback(nil, "Xcode file search was truncated; use a more specific workspace"); return end
    local matches, index = {}, 0
    local function read_next()
      index = index + 1
      local candidate = (found.matches or {})[index]
      if not candidate then
        if #matches == 0 then callback(nil, "No Xcode project file matches the saved Swift buffer: " .. file)
        elseif #matches == 1 then ctx.paths[file] = matches[1]; callback(matches[1])
        else self:select(matches, { prompt = "Matching Xcode source file:" }, function(choice)
          if choice then ctx.paths[file] = choice; callback(choice)
          else callback(nil, "Source selection cancelled") end
        end) end
        return
      end
      self:call("XcodeRead", { workspaceIdentifier = ctx.workspace, filePath = candidate, limit = math.max(600, #disk + 1) }, function(read, read_error)
        if not read then callback(nil, read_error); return end
        if read and read.linesRead == read.totalLines and type(read.content) == "string" then
          local lines = M.source_lines(read.content)
          if #lines == #disk + 1 and lines[#lines] == "" then table.remove(lines) end
          if vim.deep_equal(lines, disk) then matches[#matches + 1] = candidate end
        end
        read_next()
      end)
    end
    read_next()
  end)
end

local function messages(errors)
  local values = {}
  for _, err in ipairs(errors or {}) do values[#values + 1] = type(err) == "table" and (err.message or vim.inspect(err)) or tostring(err) end
  return table.concat(values, "\n")
end

-- Prefer exact identifiers; use model/version only when a single advertised
-- destination matches. Xcode identifiers are opaque, not necessarily sim UUIDs.
function M.destination(available, settings)
  if not settings.destination then return nil end
  for _, item in ipairs(available or {}) do
    if item.identifier == settings.destination then return item end
  end
  local matches = {}
  for _, item in ipairs(available or {}) do
    if item.deviceModelName == settings.deviceName and item.systemVersion == settings.os
      and (not settings.platform or item.platformName == settings.platform
        or item.platformName == settings.platform .. " Simulator") then
      matches[#matches + 1] = item
    end
  end
  return #matches == 1 and matches[1] or nil
end

function Backend:render(ctx, file, block, callback)
  self:source_path(ctx, file, function(source, source_error)
    if not source then callback(nil, source_error); return end
    self:render_source(ctx, source, block, callback)
  end)
end

function Backend:render_source(ctx, source, block, callback)
  local props = self.tools.RenderPreview.inputSchema.properties
  local args = { workspaceIdentifier = ctx.workspace, sourceFilePath = source,
    previewDefinitionIndexInFile = block.index }
  if props.timeout then args.timeout = math.max(1, math.floor(self.opts.render_timeout / 1000) - 5) end
  local function render(preference, retried)
    if preference then args.preferredRenderDestination = { identifier = preference.identifier } end
    self:call("RenderPreview", args, function(result, err)
      if not result then callback(nil, err); return end
      -- Never attach a snapshot to the wrong definition, even after an Xcode refresh.
      if result.sourceLineNumber and result.sourceLineNumber ~= block.row + 1 then
        callback(nil, "Xcode preview source line does not match the selected block; save and retry"); return
      end
      ctx.destinations = (result.supportedOverrides or {}).renderDestinations or result.availableRenderDestinations or ctx.destinations
      local available = ctx.destinations
      local desired = props.preferredRenderDestination and M.destination(available, ctx.settings)
      if desired and not preference and not retried
        and (result.renderedDestination or {}).identifier ~= desired.identifier then
        render(desired, true); return
      end
      local path = self.profile.path == "snapshot" and (result.snapshot or {}).path or result.previewSnapshotPath
      local warning = messages(result.errors)
      if type(path) ~= "string" or path == "" then
        callback(nil, warning ~= "" and warning or "Xcode returned no preview snapshot"); return
      end
      if not vim.startswith(path, "/") then callback(nil, "Xcode returned a non-absolute snapshot path"); return end
      local actual = result.renderedDestination or {}
      if preference and actual.identifier ~= preference.identifier then
        warning = warning .. "\nXcode did not honor the requested preview destination"
      elseif ctx.settings.destination and not desired then
        warning = warning .. "\nSelected destination could not be matched; Xcode chose " .. (actual.deviceModelName or ctx.active_destination or "its default destination")
      end
      callback({ path = path, destination = actual, warnings = vim.trim(warning), raw = result })
    end)
  end
  render(props.preferredRenderDestination and M.destination(ctx.destinations, ctx.settings) or nil)
end

function Backend:stop()
  local selections = self.selections
  self.selections = {}
  self.client:stop()
  for _, callback in pairs(selections) do callback(nil) end
end

return M
