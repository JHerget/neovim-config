local Controller = {}
Controller.__index = Controller
local ns = vim.api.nvim_create_namespace("neovim-config.swiftui-preview")

function Controller.new(opts, deps)
  deps = deps or {}
  local display = deps.display or require("neovim-config.swiftui_preview.display")
  local self = setmetatable({ opts = opts, display = display, owner = display.new(),
    backend = deps.backend or require("neovim-config.swiftui_preview.xcode").new(opts),
    discovery = deps.discovery or require("neovim-config.swiftui_preview.discovery"),
    context_key = deps.context_key or require("neovim-config.swiftui_preview.xcode").context_key,
    states = {}, queue = {}, pending = {}, pane_targets = {}, closed = false }, Controller)
  self.owner.on_pane_close = function(buf, tab)
    self.pane_targets[tab] = nil
    local state = self.states[buf]
    if state then state.pane_hidden = true; state.generation = state.generation + 1 end
  end
  return self
end

function Controller:notify(message, level)
  if not self.closed then vim.notify(message, level or vim.log.levels.INFO, { title = "SwiftUI preview" }) end
end

function Controller:remove(state, entry)
  self.display.remove(self.owner, entry)
  if vim.api.nvim_buf_is_valid(state.buf) then pcall(vim.api.nvim_buf_del_extmark, state.buf, ns, entry.mark) end
end

function Controller:reconcile(state)
  local blocks, err = self.discovery.discover(state.buf)
  if not blocks then
    -- Incomplete edits must not wipe the last successful images. Invalidated
    -- ranges still get removed, so deleting a whole block clears its image.
    local kept = {}
    for _, entry in ipairs(state.entries) do
      local mark = vim.api.nvim_buf_get_extmark_by_id(state.buf, ns, entry.mark, { details = true })
      if #mark == 0 or mark[3].invalid then self:remove(state, entry)
      else kept[#kept + 1] = entry end
    end
    state.entries = kept
    return nil, err
  end
  local old, entries = state.entries, {}
  for _, block in ipairs(blocks) do
    local found
    for i, entry in ipairs(old) do
      local mark = vim.api.nvim_buf_get_extmark_by_id(state.buf, ns, entry.mark, { details = true })
      if #mark > 0 and not mark[3].invalid and mark[1] == block.row and mark[2] == block.col then
        found = table.remove(old, i); break
      end
    end
    local entry = found or {}
    entry.block = block
    entry.mark = vim.api.nvim_buf_set_extmark(state.buf, ns, block.row, block.col, {
      id = entry.mark, end_row = block.end_row, end_col = block.end_col,
      right_gravity = true, end_right_gravity = false, invalidate = true,
    })
    entries[#entries + 1] = entry
    self.display.move(entry)
  end
  for _, entry in ipairs(old) do self:remove(state, entry) end
  state.entries = entries
  if state.layout == "pane" and not state.pane_hidden and self.display.present then
    for tab, pane in pairs(self.owner.panes or {}) do
      if pane.source == state.buf and pane.entry ~= entries[1] then
        if entries[1] then
          local ok, problem = self.display.present(self.owner, state.buf, entries[1], { layout = "pane", tab = tab })
          if not ok then self:notify(problem, vim.log.levels.ERROR) end
        else
          self.display.close_pane(self.owner, tab)
        end
      end
    end
  end
  return entries
end

function Controller:state(buf)
  if self.states[buf] then return self.states[buf] end
  local state = { buf = buf, generation = 0, entries = {}, active = false, layout = "pane" }
  self.states[buf] = state
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function()
      if self.closed or self.states[buf] ~= state then return true end
      state.generation = state.generation + 1
      state.edit_token = (state.edit_token or 0) + 1
      local token = state.edit_token
      vim.defer_fn(function()
        if not self.closed and self.states[buf] == state and state.edit_token == token
          and vim.api.nvim_buf_is_loaded(buf) then self:reconcile(state) end
      end, 50)
    end,
    on_detach = function()
      vim.schedule(function()
        if self.states[buf] == state then self:clear(buf); self.states[buf] = nil end
      end)
    end,
    on_reload = function()
      state.generation = state.generation + 1
      vim.schedule(function()
        if not self.closed and self.states[buf] == state and vim.api.nvim_buf_is_loaded(buf) then self:reconcile(state) end
      end)
    end,
  })
  return state
end

function Controller:fresh(job)
  return not self.closed and self.states[job.buf] == job.state
    and vim.api.nvim_buf_is_loaded(job.buf) and job.state.generation == job.generation
    and vim.api.nvim_buf_get_changedtick(job.buf) == job.tick
    and vim.api.nvim_buf_get_name(job.buf) == job.file
    and self.context_key() == job.context
    and (job.layout ~= "pane" or (vim.api.nvim_tabpage_is_valid(job.tab)
      and self.pane_targets[job.tab] == job.state and not job.state.pane_hidden))
end

function Controller:drain()
  if self.running or self.closed then return end
  local job
  while #self.queue > 0 do
    local buf = table.remove(self.queue, 1)
    job, self.pending[buf] = self.pending[buf], nil
    if job and self:fresh(job) then break end
    job = nil
  end
  if not job then return end
  self.running = job
  local function done()
    if self.running ~= job then return end
    self.running = nil
    vim.schedule(function() self:drain() end)
  end
  self.backend:prepare(job.file, function(ctx, err)
    if not self:fresh(job) then done(); return end
    if not ctx then self:notify(err, vim.log.levels.ERROR); done(); return end
    local index = 0
    local function next_preview()
      if not self:fresh(job) then done(); return end
      index = index + 1
      local item = job.items[index]
      if not item then done(); return end
      self:notify("Rendering " .. (item.block.label or ("preview " .. (item.block.index + 1))))
      self.backend:render(ctx, job.file, item.block, function(result, render_error)
        if not self:fresh(job) then done(); return end
        if result then
          local placed, placement_error = self.display.place(self.owner, job.buf, item.entry, result.path, { layout = job.layout, tab = job.tab })
          if not placed then self:notify(placement_error, vim.log.levels.ERROR)
          elseif result.warnings and result.warnings ~= "" then self:notify(result.warnings, vim.log.levels.WARN)
          else self:notify("Updated " .. (item.block.label or "preview")) end
        else self:notify(render_error or "Preview rendering failed", vim.log.levels.ERROR) end
        next_preview()
      end)
    end
    next_preview()
  end)
end

function Controller:render(buf, all, saved)
  if self.closed then return end
  buf = self:source_buffer(buf)
  if vim.bo[buf].filetype ~= "swift" or vim.api.nvim_buf_get_name(buf) == "" then
    self:notify("Open a named Swift buffer before rendering", vim.log.levels.ERROR); return
  end
  local available, dependency_error = self.display.check()
  if not available then self:notify(dependency_error, vim.log.levels.ERROR); return end
  local state = self:state(buf)
  if saved and state.layout ~= "pane" then return end
  if not saved then
    state.save_token = (state.save_token or 0) + 1
    state.saving = true
    local ok, write_error = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd("silent update") end)
    state.saving = false
    if not ok then self:notify("Cannot save Swift buffer: " .. tostring(write_error), vim.log.levels.ERROR); return end
  end
  local entries, err = self:reconcile(state)
  if not entries then self:notify(err, vim.log.levels.ERROR); return end
  local selected
  if not all and state.layout ~= "pane" then
    local cursor = vim.api.nvim_win_get_cursor(0)
    local blocks = vim.tbl_map(function(entry) return entry.block end, entries)
    selected = self.discovery.at_cursor(blocks, cursor[1] - 1, cursor[2]) or blocks[1]
  end
  if #entries == 0 then self:notify("No #Preview blocks found"); return end
  local tab = saved and state.tab or vim.api.nvim_get_current_tabpage()
  if state.layout == "pane" then
    if saved and (state.pane_hidden or self.pane_targets[tab] ~= state) then return end
    if not saved and state.tab and state.tab ~= tab and self.display.clear_buffer then
      self.display.clear_buffer(self.owner, buf)
      self.pane_targets[state.tab] = nil
    end
    state.pane_hidden = false
    self.pane_targets[tab] = state
  end
  state.tab = tab
  state.active, state.generation = true, state.generation + 1
  local items = {}
  for _, entry in ipairs(entries) do
    if (state.layout == "pane" and entry == entries[1]) or (state.layout ~= "pane" and (all or entry.block == selected)) then items[#items + 1] = { entry = entry, block = vim.deepcopy(entry.block) } end
  end
  local job = { buf = buf, file = vim.api.nvim_buf_get_name(buf), state = state,
    generation = state.generation, tick = vim.api.nvim_buf_get_changedtick(buf),
    context = self.context_key(), items = items, layout = state.layout, tab = tab }
  if not self.pending[buf] then self.queue[#self.queue + 1] = buf end
  self.pending[buf] = job
  self:drain()
end

function Controller:source_buffer(buf)
  if buf ~= 0 then return buf end
  local current = vim.api.nvim_get_current_buf()
  for _, pane in pairs(self.owner.panes or {}) do
    if pane.buf == current then return pane.source end
  end
  return current
end

function Controller:toggle_layout(buf)
  buf = self:source_buffer(buf)
  if vim.bo[buf].filetype ~= "swift" or vim.api.nvim_buf_get_name(buf) == "" then
    self:notify("Open a named Swift buffer before toggling layout", vim.log.levels.ERROR); return
  end
  local state = self:state(buf)
  -- Discard the previous layout's work before entering the new layout.
  self:clear(buf)
  state.layout = state.layout == "inline" and "pane" or "inline"
  state.pane_hidden = true
  self:notify("Preview layout: " .. state.layout)
  if state.layout == "pane" then self:render(buf, false) end
  return state.layout
end

function Controller:toggle_auto_reload()
  self.opts.refresh_on_save = not self.opts.refresh_on_save
  for _, state in pairs(self.states) do
    state.save_token = (state.save_token or 0) + 1
  end
  return self.opts.refresh_on_save
end

function Controller:on_save(buf)
  local state = self.states[buf]
  if not self.opts.refresh_on_save or not state or not state.active or state.saving
    or state.layout ~= "pane" or state.pane_hidden or self.pane_targets[state.tab] ~= state then return end
  state.save_token = (state.save_token or 0) + 1
  local token = state.save_token
  vim.defer_fn(function()
    if not self.closed and self.opts.refresh_on_save and self.states[buf] == state
      and state.layout == "pane" and state.active and state.save_token == token
      and vim.api.nvim_buf_is_loaded(buf) then self:render(buf, true, true) end
  end, self.opts.debounce)
end

function Controller:clear(buf)
  buf = self:source_buffer(buf)
  local state = self.states[buf]
  if not state then return end
  state.active, state.generation = false, state.generation + 1
  state.save_token, state.edit_token = (state.save_token or 0) + 1, (state.edit_token or 0) + 1
  self.pending[buf] = nil
  self.queue = vim.tbl_filter(function(queued) return queued ~= buf end, self.queue)
  if self.display.clear_buffer then self.display.clear_buffer(self.owner, buf) end
  for tab, target in pairs(self.pane_targets) do if target == state then self.pane_targets[tab] = nil end end
  for _, entry in ipairs(state.entries) do self:remove(state, entry) end
  state.entries = {}
  if self.running and self.running.buf == buf then self.backend:stop() end
end

function Controller:close()
  self.closed = true
  for buf in pairs(self.states) do self:clear(buf) end
  self.backend:stop()
  self.display.close(self.owner)
end

return Controller
