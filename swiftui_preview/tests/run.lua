-- Run from this repository: nvim --headless -u NONE -i NONE -l swiftui_preview/tests/run.lua
local root = vim.fn.getcwd()
package.path = root .. "/../?.lua;" .. root .. "/../?/init.lua;" .. package.path
vim.opt.runtimepath:append(vim.fn.expand("~/.local/share/nvim/site"))
local count = 0
local function check(value, message)
  assert(value, message)
  count = count + 1
end
local function wait(predicate) check(vim.wait(3000, predicate, 5), "asynchronous operation timed out") end
local function same(a, b) check(vim.deep_equal(a, b), vim.inspect(a) .. " != " .. vim.inspect(b)) end
local function buffer(source)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_name(buf, "/private/tmp/swiftui-preview-test-" .. vim.uv.hrtime() .. "-" .. buf .. ".swift")
  vim.bo[buf].filetype = "swift"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(source, "\n", { plain = true }))
  return buf
end

local function run()
  local discovery = require("neovim-config.swiftui_preview.discovery")
  local buf = buffer('// #Preview { Fake() }\nlet text = "#Preview { Fake() }"\n#Preview("Light") {\n ContentView()\n}\n#Preview { @Previewable @State var n = 0; Text("hi") }')
  local blocks, err = discovery.discover(buf)
  check(blocks, err); same(#blocks, 2); same(blocks[1].end_row, 4); same(blocks[2].index, 1)
  same(discovery.at_cursor(blocks, 3, 1), blocks[1]); same(discovery.at_cursor(blocks, 1, 0), nil)
  for _, source in ipairs({ '#if DEBUG\n#Preview { Text("x") }\n#endif',
    'struct Old: PreviewProvider { static var previews: some View { Text("x") } }\n#Preview { Text("x") }' }) do
    local bad = buffer(source)
    local result, problem = discovery.discover(bad)
    check(not result and problem, "ambiguous preview layouts must be rejected")
  end

  local Xcode = require("neovim-config.swiftui_preview.xcode")
  same(Xcode.decode({ structuredContent = { snapshot = { path = "/tmp/a.png" } } }), { snapshot = { path = "/tmp/a.png" } })
  same(Xcode.decode({ content = { { type = "text", text = '{"value":42}' } } }), { value = 42 })
  local _, tool_error = Xcode.decode({ isError = true, content = { { type = "text", text = '{"type":"error","data":"Compile failed"}' } } })
  same(tool_error, "Compile failed")
  same(Xcode.source_lines('     1\\tButton("Tapped \\\\(n)")\\n     2\\t'), { 'Button("Tapped \\(n)")', '' })
  local _, schema_error = Xcode.validate({})
  check(schema_error ~= nil, "unknown schema must be rejected")
  local destination = { identifier = "opaque", deviceModelName = "iPhone", systemVersion = "27.2", platformName = "iOS Simulator" }
  same(Xcode.destination({ destination }, { destination = "uuid", deviceName = "iPhone", os = "27.2", platform = "iOS Simulator" }), destination)
  same(Xcode.destination({ destination, vim.deepcopy(destination) }, { destination = "uuid", deviceName = "iPhone", os = "27.2" }), nil)

  -- A fresh generated project may have no configured or active scheme.
  local backend = Xcode.new({})
  backend.tools = { XcodeListSchemes = true, XcodeSwitchScheme = true }
  local scheme_calls, listed, chosen = {}, {}, nil
  backend.call = function(_, name, args, callback)
    scheme_calls[#scheme_calls + 1] = { name = name, args = args }
    if name == "XcodeListSchemes" then callback(listed)
    else callback({ activeDestinationDisplayTitle = "iPhone" }) end
  end
  backend.select = function(_, items, _, callback) callback(chosen and items[chosen]) end
  local context = { workspace = "workspace1", project = "/tmp/App.xcodeproj", settings = {} }
  local selected, scheme_problem
  local function select_scheme(active)
    scheme_calls, selected, scheme_problem = {}, nil, nil
    backend:select_scheme(context, active, function(result, problem) selected, scheme_problem = result, problem end)
  end
  listed = { schemes = { { name = "App", disambiguatedName = "App (Project)" } } }
  select_scheme(nil)
  same(selected, context); same(scheme_calls[2].args.schemeName, "App (Project)")
  same(context.active_destination, "iPhone")
  select_scheme("App")
  same(selected, context); same(#scheme_calls, 0)
  context.settings.scheme = "Configured"
  select_scheme(nil)
  same(scheme_calls[1].name, "XcodeSwitchScheme"); same(scheme_calls[1].args.schemeName, "Configured")
  context.settings.scheme = nil
  listed = { schemes = {} }
  select_scheme(nil)
  check(not selected and scheme_problem:find("No schemes found", 1, true), "missing scheme explains recovery")
  listed = { schemes = { { name = "App" }, { name = "Other" } } }
  chosen = 2
  select_scheme(nil)
  same(selected, context); same(scheme_calls[2].args.schemeName, "Other")
  chosen = nil
  select_scheme(nil)
  same(scheme_problem, "Scheme selection cancelled"); same(#scheme_calls, 1)

  local Client = require("neovim-config.swiftui_preview.transport")
  local c = Client.new({ command = { vim.v.progpath, "--headless", "-u", "NONE", "-i", "NONE", "-l", root .. "/swiftui_preview/tests/fixture.lua" }, initialize_timeout = 1000 })
  local ready
  c:connect(function(result, problem) check(result and not problem, problem); ready = true end)
  wait(function() return ready end)
  same(c.protocol_version, "2025-06-18")
  local tools
  c:list_tools(function(result, problem) check(not problem, problem); tools = result end)
  wait(function() return tools end); check(tools.first and tools.second, "tools pagination")
  check(c.stderr:find("fixture diagnostics", 1, true), "stderr captured separately")
  local echoes = {}
  c:request("echo", { n = 1 }, 1000, function(result) echoes[1] = result.n end)
  c:request("echo", { n = 2 }, 1000, function(result) echoes[2] = result.n end)
  wait(function() return echoes[1] and echoes[2] end); same(echoes, { 1, 2 })
  local exercise
  c:request("exercise", {}, 1000, function(result) exercise = result end)
  wait(function() return exercise end); check(exercise.ping and exercise.rejected, "capability-limited server requests")
  local rpc_error
  c:request("error", {}, 1000, function(_, problem) rpc_error = problem end)
  wait(function() return rpc_error end); same(rpc_error, "fixture error")
  local call_result
  c:call("anything", {}, function(result) call_result = result end)
  wait(function() return call_result end); check(call_result.isError, "tool errors preserved")
  local timeout
  c:request("never", {}, 40, function(_, problem) timeout = problem end)
  wait(function() return timeout end); check(timeout:find("timed out", 1, true), "request timeout")
  same(next(c.pending), nil); check(not c.process, "timed-out bridge reset")
  ready = false
  c:connect(function(result) ready = result ~= nil end); wait(function() return ready end)
  local malformed
  c:request("malformed", {}, 1000, function(_, problem) malformed = problem end)
  wait(function() return malformed end); check(malformed:find("Invalid JSON", 1, true), "malformed protocol closes connection")
  ready = false
  c:connect(function(result) ready = result ~= nil end); wait(function() return ready end)
  local exited
  c:request("exit", {}, 1000, function(_, problem) exited = problem end)
  wait(function() return exited end); check(not c.process, "unexpected exit resets connection")
  c:stop()

  for _, mode in ipairs({ "init-error", "bad-version", "silent-init" }) do
    local command = vim.deepcopy(c.opts.command); command[#command + 1] = mode
    local bad_client = Client.new({ command = command, initialize_timeout = 150 })
    local problems, callbacks = {}, 0
    for i = 1, 2 do
      bad_client:connect(function(result, problem)
        callbacks = callbacks + 1; problems[i] = problem
        check(not result and problem, "initialization failure delivered")
      end)
    end
    wait(function() return callbacks == 2 end)
    check(problems[1] and problems[2] and not bad_client.process, "all connection waiters released")
    same(next(bad_client.pending), nil)
  end

  -- Xcode's verified schema and render result handling, independent of a service.
  local tools = {
    RenderPreview = { inputSchema = { properties = { workspaceIdentifier = {}, sourceFilePath = {},
      previewDefinitionIndexInFile = {}, preferredRenderDestination = {}, timeout = {} }, required = { "sourceFilePath" } },
      outputSchema = { properties = { snapshot = { properties = { path = {} } } } } },
    XcodeOpenWorkspace = { inputSchema = { properties = { path = {} } } }, XcodeGlob = {}, XcodeRead = {},
  }
  same(Xcode.validate(tools), { path = "snapshot" })
  local b = Xcode.new({ render_timeout = 180000 })
  b.tools, b.profile = tools, { path = "snapshot" }
  b.source_path = function(_, _, _, callback) callback("Project/Views/Sample.swift") end
  local requests = {}
  local desired = { identifier = "sim-uuid", deviceModelName = "iPhone", systemVersion = "27.2" }
  local ctx = { workspace = "workspace-test", settings = { destination = "sim-uuid" } }
  b.call = function(_, name, arguments, callback)
    requests[#requests + 1] = arguments
    callback({ snapshot = { path = "/tmp/native.png" }, sourceLineNumber = 4, errors = {},
      supportedOverrides = { renderDestinations = { desired } },
      renderedDestination = { identifier = arguments.preferredRenderDestination and "sim-uuid" or "default" } })
  end
  local rendered
  b:render(ctx, "/tmp/Sample.swift", { row = 3, index = 1 }, function(result, problem) check(not problem, problem); rendered = result end)
  check(rendered ~= nil, "native snapshot extracted")
  same(#requests, 2); same(requests[1].sourceFilePath, "Project/Views/Sample.swift")
  same(requests[2].preferredRenderDestination, { identifier = "sim-uuid" })
  b:render(ctx, "/tmp/Sample.swift", { row = 3, index = 1 }, function() end)
  same(#requests, 3) -- advertised destinations are reused within this scheme
  local line_error
  b:render(ctx, "/tmp/Sample.swift", { row = 7, index = 1 }, function(_, problem) line_error = problem end)
  check(line_error and line_error:find("source line", 1, true), "wrong definition rejected")
  b.call = function(_, _, _, callback) callback({ errors = { { message = "Compiler rejected preview" } } }) end
  local build_error
  b:render(ctx, "/tmp/Sample.swift", { row = 3, index = 1 }, function(_, problem) build_error = problem end)
  same(build_error, "Compiler rejected preview")
  local select = vim.ui.select
  local selection_callback, cancelled, calls = nil, false, 0
  vim.ui.select = function(_, _, callback) selection_callback = callback end
  b:select({ "project" }, {}, function(choice) calls = calls + 1; cancelled = choice == nil end)
  b:stop(); check(cancelled, "stop releases pending selection callbacks")
  selection_callback("project"); same(calls, 1)
  vim.ui.select = select

  local held, renders, placed, removed, context = {}, 0, 0, 0, "project-a"
  local backend = {
    prepare = function(_, _, callback) callback({}) end,
    render = function(_, _, _, _, callback) renders = renders + 1; held[#held + 1] = callback end,
    stop = function() for _, callback in ipairs(held) do callback(nil, "closed") end; held = {} end,
  }
  local display = {
    new = function() return {} end, check = function() return true end,
    place = function(_, _, entry) placed = placed + 1; entry.image = "image"; return true end,
    remove = function(_, entry) if entry.image then removed = removed + 1; entry.image = nil end end,
    move = function() end, close = function() end,
  }
  local controller = require("neovim-config.swiftui_preview.controller").new({ refresh_on_save = true, debounce = 20 }, {
    backend = backend, display = display, context_key = function() return context end,
  })
  controller.notify = function() end
  local source = '#Preview("One") { Text("one") }\n#Preview("Two") { Text("two") }'
  buf = buffer(source)
  same(controller:toggle_layout(0), "inline")
  local function complete(result, problem)
    local callback = table.remove(held, 1)
    check(callback ~= nil, "expected an in-flight render")
    callback(result or { path = "/tmp/image.png" }, problem)
  end
  controller:render(buf, true); same(renders, 1)
  complete(); same(renders, 2); complete(); same(placed, 2)
  controller:render(buf, true)
  controller:render(buf, true)
  controller:render(buf, true)
  complete(); same(placed, 2)
  wait(function() return #held == 1 end)
  same(renders, 4); complete(); complete(); same(placed, 4)
  controller:render(buf, true)
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// inserted line" })
  complete(); same(placed, 4)
  wait(function() return not controller.running end)
  controller:reconcile(controller.states[buf]); same(controller.states[buf].entries[1].block.row, 1)
  controller:render(buf, true)
  context = "project-b"; complete(); same(placed, 4)
  context = "project-a"
  controller:render(buf, true)
  local callback = table.remove(held, 1); callback(nil, "build failed")
  same(placed, 4); check(controller.states[buf].entries[1].image, "build errors retain image")
  complete()
  local before = renders
  controller:on_save(buf); controller:on_save(buf); controller:on_save(buf)
  vim.wait(40); same(renders, before)
  same(controller:toggle_auto_reload(), false)
  controller:on_save(buf); vim.wait(40); same(renders, before)
  check(controller.states[buf].entries[1].image, "disabling auto reload retains images")
  same(controller:toggle_auto_reload(), true)
  controller:on_save(buf); vim.wait(40); same(renders, before)
  vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
  controller:reconcile(controller.states[buf]); same(#controller.states[buf].entries, 1)
  check(removed > 0, "deleted preview removes its image")
  vim.api.nvim_win_set_cursor(0, { 2, 2 })
  controller:render(buf, false); same(#held, 1); complete(); same(#held, 0)
  vim.api.nvim_create_autocmd("BufWriteCmd", { buffer = buf, callback = function() error("fixture save denied") end })
  vim.bo[buf].modified = true
  before = renders; controller:render(buf, true); same(renders, before)
  controller:clear(buf); same(#controller.states[buf].entries, 0)
  controller:on_save(buf); vim.wait(30); same(renders, before)
  controller:close()

  -- Layout selection and asynchronous ownership use the real controller.
  held = {}
  local rendered_indices, layouts = {}, {}
  backend.render = function(_, _, _, block, callback)
    rendered_indices[#rendered_indices + 1] = block.index
    held[#held + 1] = callback
  end
  display.hide = function(entry) entry.placement = nil end
  display.present = function(_, _, entry, target)
    layouts[#layouts + 1] = target.layout
    entry.layout = target.layout
    return true
  end
  display.place = function(_, _, entry, _, target)
    placed = placed + 1; entry.image = "image"; entry.layout = target.layout
    return true
  end
  controller = require("neovim-config.swiftui_preview.controller").new({ refresh_on_save = true, debounce = 5 }, {
    backend = backend, display = display, context_key = function() return context end,
  })
  controller.notify = function() end
  buf = buffer(source)
  controller:on_save(buf); vim.wait(30)
  same(#rendered_indices, 0); same(#held, 0)
  same(controller:state(buf).layout, "pane")
  same(controller.states[buf].active, false)
  same(#rendered_indices, 0); same(#layouts, 0)
  controller:on_save(buf); vim.wait(30); same(#held, 0)
  controller:render(buf, true)
  same(rendered_indices, { 0 }); complete(); same(#held, 0)
  vim.api.nvim_win_set_cursor(0, { 2, 2 })
  controller:render(buf, false); same(rendered_indices[#rendered_indices], 0); complete()
  controller:render(buf, true); complete(); same(#held, 0)
  local old_count = #rendered_indices
  controller:on_save(buf); controller:on_save(buf); controller:on_save(buf)
  wait(function() return #held == 1 end); complete()
  same(#rendered_indices, old_count + 1)
  old_count = #rendered_indices
  controller:on_save(buf)
  same(controller:toggle_auto_reload(), false)
  vim.wait(30); same(#rendered_indices, old_count)
  controller:on_save(buf); vim.wait(30); same(#rendered_indices, old_count)
  same(controller:toggle_auto_reload(), true)
  controller:on_save(buf)
  wait(function() return #held == 1 end); complete()
  same(#rendered_indices, old_count + 1)
  controller:render(buf, true)
  local before_placed = placed
  controller.owner.on_pane_close(buf, vim.api.nvim_get_current_tabpage())
  complete(); same(placed, before_placed)
  old_count = #rendered_indices
  controller:on_save(buf); vim.wait(30); same(#rendered_indices, old_count)
  controller:render(buf, true)
  wait(function() return #held == 1 end); complete()
  controller:on_save(buf) -- A pending pane refresh must not run after switching inline.
  same(controller:toggle_layout(0), "inline")
  old_count = #rendered_indices
  same(#held, 0); same(#controller.states[buf].entries, 0)
  same(#layouts, 0) -- No cached images were presented in either new layout.
  vim.wait(30); same(#rendered_indices, old_count)
  controller:on_save(buf); vim.wait(30); same(#rendered_indices, old_count)
  -- Inline xp falls back to the first block outside previews, while still
  -- selecting the second block when the cursor is inside it.
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// outside previews" })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  controller:render(buf, false)
  wait(function() return #held == 1 end)
  same(rendered_indices[#rendered_indices], 0); complete(); same(#held, 0)
  vim.api.nvim_win_set_cursor(0, { 3, 10 })
  controller:render(buf, false)
  wait(function() return #held == 1 end)
  same(rendered_indices[#rendered_indices], 1); complete(); same(#held, 0)
  controller:render(buf, true)
  wait(function() return #held == 1 end); complete(); complete()
  same({ rendered_indices[#rendered_indices - 1], rendered_indices[#rendered_indices] }, { 0, 1 })
  -- Switching to vertical cancels old work and renders only the first preview.
  controller:render(buf, true)
  controller:render(buf, true)
  before_placed = placed
  old_count = #rendered_indices
  same(controller:toggle_layout(0), "pane")
  vim.wait(30)
  same(placed, before_placed); same(#held, 1)
  same(#rendered_indices, old_count + 1); same(controller.pending[buf], nil)
  same(rendered_indices[#rendered_indices], 0)
  wait(function() return #held == 1 end); complete()
  same(#held, 0); same(placed, before_placed + 1)
  old_count = #rendered_indices
  controller:on_save(buf)
  wait(function() return #held == 1 end); complete()
  same(#rendered_indices, old_count + 1)
  same(controller:toggle_layout(0), "inline")
  same(#held, 0)
  controller:render(buf, true)
  wait(function() return #held == 1 end); complete(); complete()
  -- A render for another source invalidates the previous source's pending result.
  same(controller:toggle_layout(0), "pane")
  local other = buffer(source)
  same(controller:state(other).layout, "pane")
  controller:render(other, true)
  before_placed = placed
  complete(); same(placed, before_placed)
  wait(function() return #held == 1 end); complete()
  old_count = #rendered_indices
  controller:on_save(buf); vim.wait(30); same(#rendered_indices, old_count)
  controller:clear(other); controller:close()

  -- Exercise actual cache ownership and placement options without a terminal.
  local Display = require("neovim-config.swiftui_preview.display")
  local cache = vim.fn.tempname(); vim.fn.mkdir(cache, "p")
  local stdpath = vim.fn.stdpath
  vim.fn.stdpath = function(kind) return kind == "cache" and cache or stdpath(kind) end
  local owner = Display.new()
  vim.fn.stdpath = stdpath
  local image = cache .. "/source.png"; vim.fn.writefile({ "fixture snapshot" }, image)
  local options, closed
  local previous = package.loaded.snacks
  package.loaded.snacks = { image = { placement = { new = function(_, _, opts)
    options = opts; return { close = function() closed = true end }
  end } } }
  local entry = { block = { end_row = 5, end_col = 1 } }
  check(Display.place(owner, buf, entry, image), "image copied and placed")
  same(options.range, { 6, 1, 6, 1 }); check(not options.conceal, "source stays visible")
  local old_image = entry.image
  local success = Display.place(owner, buf, entry, "/missing.png")
  check(not success and entry.image == old_image, "failed replacement retains prior image")
  Display.remove(owner, entry); check(closed and not vim.uv.fs_stat(old_image), "owned image cleaned")
  check(vim.uv.fs_stat(image), "source snapshot is never deleted")
  -- A real split receives the cached snapshot without changing source text.
  local original_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local focus = vim.api.nvim_get_current_win()
  local tab = vim.api.nvim_get_current_tabpage()
  check(Display.place(owner, buf, entry, image, { layout = "pane", tab = tab }), "pane placement")
  local pane = owner.panes[tab]
  check(pane and vim.api.nvim_win_is_valid(pane.win), "pane opens a split")
  same(vim.api.nvim_get_current_win(), focus)
  same(options.inline, false)
  local cached = entry.image
  check(Display.present(owner, buf, entry, { layout = "pane", tab = tab }), "reuse cached pane")
  same(owner.panes[tab].win, pane.win); same(entry.image, cached)
  vim.api.nvim_win_set_width(pane.win, 25)
  same(vim.api.nvim_win_get_width(pane.win), 25)
  local closed_source
  owner.on_pane_close = function(source_buf) closed_source = source_buf end
  vim.api.nvim_win_close(pane.win, true)
  same(closed_source, buf); same(owner.panes[tab], nil)
  check(vim.uv.fs_stat(cached), "manual pane close retains cached snapshot")
  check(Display.present(owner, buf, entry), "restore inline placement from cache")
  same(options.inline, true)
  same(vim.api.nvim_buf_get_lines(buf, 0, -1, false), original_lines)
  check(Display.present(owner, buf, entry, { layout = "pane", tab = tab }), "reopen pane")
  pane = owner.panes[tab]
  same(require("neovim-config.swiftui_preview.controller").source_buffer({ owner = owner }, 0), vim.api.nvim_get_current_buf())
  vim.api.nvim_set_current_win(pane.win)
  same(require("neovim-config.swiftui_preview.controller").source_buffer({ owner = owner }, 0), buf)
  vim.api.nvim_set_current_win(focus)
  Display.clear_buffer(owner, buf)
  same(owner.panes[tab], nil)
  check(not vim.api.nvim_buf_is_valid(pane.buf), "scratch buffer cleaned")
  -- Closing a tab releases its pane and scratch buffer, retaining the snapshot.
  vim.cmd("tabnew")
  local second_tab = vim.api.nvim_get_current_tabpage()
  check(Display.present(owner, buf, entry, { layout = "pane", tab = second_tab }), "pane in another tab")
  local second_pane = owner.panes[second_tab]
  vim.cmd("tabclose")
  same(owner.panes[second_tab], nil)
  check(not vim.api.nvim_buf_is_valid(second_pane.buf), "tab closure cleans scratch buffer")
  check(vim.uv.fs_stat(entry.image), "tab closure retains snapshot")
  Display.remove(owner, entry)
  Display.close(owner); vim.uv.fs_unlink(image); vim.uv.fs_rmdir(cache)
  package.loaded.snacks = previous
  print(("SwiftUI preview: %d checks passed"):format(count))
end

local ok, err = xpcall(run, debug.traceback)
if not ok then io.stderr:write(err .. "\n"); vim.cmd("cquit 1") else vim.cmd("qa!") end
