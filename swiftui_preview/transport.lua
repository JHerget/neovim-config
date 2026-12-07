-- A small, capability-limited MCP stdio client. All callbacks run on the main loop.
local uv = vim.uv
local Client = {}
Client.__index = Client

function Client.new(opts)
  return setmetatable({ opts = opts or {}, pending = {}, waiters = {}, next_id = 0, stderr = "" }, Client)
end

local function close(handle)
  if handle and not handle:is_closing() then handle:close() end
end

function Client:_write(message)
  if not self.stdin or self.stdin:is_closing() then return false end
  local ok = pcall(self.stdin.write, self.stdin, vim.json.encode(message) .. "\n", function(err)
    if err then vim.schedule(function() self:stop("MCP write failed: " .. err) end) end
  end)
  return ok
end

function Client:notify(method, params)
  return self:_write({ jsonrpc = "2.0", method = method, params = params })
end

function Client:request(method, params, timeout, callback)
  self.next_id = self.next_id + 1
  local id = self.next_id
  local timer = uv.new_timer()
  self.pending[id] = { callback = callback, timer = timer }
  timer:start(timeout, 0, vim.schedule_wrap(function()
    if not self.pending[id] then return end
    self:notify("notifications/cancelled", { requestId = id, reason = "Timed out" })
    -- Reconnect before accepting more work: a server may ignore cancellation.
    self:stop("MCP " .. method .. " timed out")
  end))
  if not self:_write({ jsonrpc = "2.0", id = id, method = method, params = params }) then
    self:stop("MCP process is not connected")
  end
  return id
end

function Client:_message(message)
  if message.method then
    if message.id ~= nil then
      if message.method == "ping" then
        self:_write({ jsonrpc = "2.0", id = message.id, result = vim.empty_dict() })
      else
        self:_write({ jsonrpc = "2.0", id = message.id,
          error = { code = -32601, message = "Client capability not supported" } })
      end
    end
    if message.method == "notifications/tools/list_changed" then self.tools = nil end
    return
  end
  local pending = self.pending[message.id]
  if not pending then return end
  self.pending[message.id] = nil
  close(pending.timer)
  if message.error then
    pending.callback(nil, message.error.message or vim.inspect(message.error))
  else
    pending.callback(message.result)
  end
end

function Client:_feed(chunk)
  self.buffer = (self.buffer or "") .. chunk
  if #self.buffer > 32 * 1024 * 1024 then self:stop("MCP message exceeds 32 MiB"); return end
  while true do
    local last = self.buffer:find("\n", 1, true)
    if not last then return end
    local line = self.buffer:sub(1, last - 1)
    self.buffer = self.buffer:sub(last + 1)
    if line:match("%S") then
      local ok, message = pcall(vim.json.decode, line)
      if not ok or type(message) ~= "table" or message.jsonrpc ~= "2.0" then
        self:stop("Invalid JSON-RPC from MCP bridge"); return
      end
      self:_message(message)
    end
  end
end

function Client:stop(reason)
  self.ready, self.starting, self.tools, self.buffer = false, false, nil, ""
  local handle = self.process
  self.process = nil
  for _, pipe in ipairs({ self.stdin, self.stdout, self.errpipe }) do close(pipe) end
  self.stdin, self.stdout, self.errpipe = nil, nil, nil
  if handle and not handle:is_closing() then
    pcall(handle.kill, handle, "sigterm")
    -- Reap even an unresponsive bridge; never stop the shared Xcode service.
    vim.defer_fn(function()
      if not handle:is_closing() then pcall(handle.kill, handle, "sigkill") end
    end, 1000)
  end
  local pending, waiters = self.pending, self.waiters
  self.pending, self.waiters = {}, {}
  for _, item in pairs(pending) do
    close(item.timer)
    item.callback(nil, reason or "MCP connection closed")
  end
  for _, callback in ipairs(waiters) do callback(nil, reason or "MCP connection closed") end
end

function Client:connect(callback)
  if self.ready then callback(self); return end
  table.insert(self.waiters, callback)
  if self.starting then return end
  self.starting, self.stderr, self.buffer = true, "", ""
  self.stdin, self.stdout, self.errpipe = uv.new_pipe(false), uv.new_pipe(false), uv.new_pipe(false)
  local command = self.opts.command or { "xcrun", "mcpbridge" }
  local handle, spawn_error
  handle, spawn_error = uv.spawn(command[1], {
    args = vim.list_slice(command, 2), stdio = { self.stdin, self.stdout, self.errpipe },
  }, function(code, signal)
    close(handle)
    vim.schedule(function()
      if self.process == handle then
        self:stop(("MCP bridge exited (%s/%s). %s"):format(code, signal, self.stderr))
      end
    end)
  end)
  if not handle then self:stop("Cannot launch MCP bridge: " .. tostring(spawn_error)); return end
  self.process = handle
  self.stdout:read_start(function(err, data)
    vim.schedule(function()
      if self.process ~= handle then return end
      if err then self:stop("MCP read failed: " .. err)
      elseif data then self:_feed(data)
      else self:stop("MCP bridge closed stdout. " .. self.stderr) end
    end)
  end)
  self.errpipe:read_start(function(_, data)
    if data then self.stderr = (self.stderr .. data):sub(-8192) end
  end)
  self:request("initialize", {
    protocolVersion = "2025-11-25", capabilities = vim.empty_dict(),
    clientInfo = { name = "neovim-swiftui-preview", version = "0.1.0" },
  }, self.opts.initialize_timeout or 15000, function(result, err)
    if err then self:stop(err); return end
    local supported = { ["2024-11-05"] = true, ["2025-03-26"] = true,
      ["2025-06-18"] = true, ["2025-11-25"] = true }
    if not result or not supported[result.protocolVersion] or not (result.capabilities or {}).tools then
      self:stop("Xcode MCP returned an unsupported protocol or no tools capability"); return
    end
    self.protocol_version = result.protocolVersion
    self:notify("notifications/initialized")
    self.ready, self.starting = true, false
    local waiters = self.waiters
    self.waiters = {}
    for _, waiter in ipairs(waiters) do waiter(self) end
  end)
end

function Client:list_tools(callback)
  if self.tools then callback(self.tools); return end
  local tools = {}
  local function page(cursor)
    self:request("tools/list", cursor and { cursor = cursor } or vim.empty_dict(),
      self.opts.initialize_timeout or 15000, function(result, err)
        if err then callback(nil, err); return end
        if not result or type(result.tools) ~= "table" then callback(nil, "Invalid tools/list result"); return end
        for _, tool in ipairs(result.tools) do tools[tool.name] = tool end
        if result.nextCursor then page(result.nextCursor)
        else self.tools = tools; callback(tools) end
      end)
  end
  page()
end

function Client:call(name, arguments, callback)
  return self:request("tools/call", { name = name, arguments = arguments },
    self.opts.render_timeout or 180000, callback)
end

return Client
