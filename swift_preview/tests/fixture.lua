-- Local stdio peer for client tests; never connects to Xcode.
local function send(message)
  local value = vim.json.encode(message) .. "\n"
  io.stdout:write(value:sub(1, 7)); io.stdout:flush()
  vim.uv.sleep(2)
  io.stdout:write(value:sub(8)); io.stdout:flush()
end
local first, exercise
local mode = (arg or {})[1]
local replies = {}
while true do
  local line = io.stdin:read("*l")
  if not line then break end
  local msg = vim.json.decode(line)
  local result
  if msg.method == "initialize" then
    io.stderr:write("fixture diagnostics are not protocol messages\n"); io.stderr:flush()
    if mode == "init-error" then
      send({ jsonrpc = "2.0", id = msg.id, error = { code = -32000, message = "initialization denied" } })
    elseif mode ~= "silent-init" then
      result = { protocolVersion = mode == "bad-version" and "2099-01-01" or "2025-06-18", capabilities = { tools = {} } }
    end
  elseif msg.method == "tools/list" then
    result = msg.params.cursor and { tools = { { name = "second" } } }
      or { tools = { { name = "first" } }, nextCursor = "page2" }
  elseif msg.method == "echo" then
    if not first then first = msg
    else
      send({ jsonrpc = "2.0", id = msg.id, result = msg.params })
      send({ jsonrpc = "2.0", id = first.id, result = first.params })
      first = nil
    end
  elseif msg.method == "exercise" then
    exercise = msg.id
    send({ jsonrpc = "2.0", id = "ping", method = "ping" })
    send({ jsonrpc = "2.0", id = "sampling", method = "sampling/createMessage", params = {} })
  elseif msg.id == "ping" or msg.id == "sampling" then
    replies[msg.id] = msg
    if replies.ping and replies.sampling then
      send({ jsonrpc = "2.0", id = exercise, result = { ping = replies.ping.result ~= nil,
        rejected = replies.sampling.error and replies.sampling.error.code == -32601 } })
    end
  elseif msg.method == "error" then
    send({ jsonrpc = "2.0", id = msg.id, error = { code = -32000, message = "fixture error" } })
  elseif msg.method == "malformed" then
    io.stdout:write("not json\n"); io.stdout:flush()
  elseif msg.method == "exit" then os.exit(2)
  elseif msg.method == "tools/call" then
    result = { isError = true, content = { { type = "text", text = "fixture tool error" } } }
  end
  if result then send({ jsonrpc = "2.0", id = msg.id, result = result }) end
end
