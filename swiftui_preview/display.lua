local M = {}
local uv = vim.uv

function M.check()
  local ok, snacks = pcall(require, "snacks")
  if not ok or not snacks.image or not snacks.image.config.enabled then
    return nil, "Enable Snacks image support before rendering SwiftUI previews"
  end
  if vim.fn.executable("magick") ~= 1 then return nil, "ImageMagick is required (brew install imagemagick)" end
  local env = snacks.image.terminal.env()
  if not env.supported or not env.placeholders then
    return nil, "SwiftUI previews require a terminal with Kitty graphics and Unicode placeholders; run :checkhealth snacks"
  end
  return true
end

function M.new()
  local dir = vim.fn.stdpath("cache") .. "/swiftui-preview/session-" .. vim.fn.getpid() .. "-" .. uv.hrtime()
  vim.fn.mkdir(dir, "p")
  local owner = { dir = dir, files = {}, sequence = 0, panes = {} }
  owner.group = vim.api.nvim_create_augroup("SwiftUIPreviewDisplay" .. uv.hrtime(), {})
  vim.api.nvim_create_autocmd({ "WinClosed", "TabClosed" }, { group = owner.group, callback = function(args)
    for tab, pane in pairs(owner.panes) do
      if (args.event == "WinClosed" and tonumber(args.match) == pane.win)
        or not vim.api.nvim_win_is_valid(pane.win) or not vim.api.nvim_tabpage_is_valid(tab) then
        M.close_pane(owner, tab, true)
      end
    end
  end })
  return owner
end

function M.hide(entry)
  if entry.placement then entry.placement:close(); entry.placement = nil end
end

function M.remove(owner, entry)
  M.hide(entry)
  if entry.image and owner.files[entry.image] then
    uv.fs_unlink(entry.image)
    owner.files[entry.image] = nil
    entry.image = nil
  end
end

function M.close_pane(owner, tab, manual)
  local pane = owner.panes[tab]
  if not pane then return end
  owner.panes[tab] = nil
  if pane.entry then M.hide(pane.entry) end
  if vim.api.nvim_win_is_valid(pane.win) then pcall(vim.api.nvim_win_close, pane.win, true) end
  if vim.api.nvim_buf_is_valid(pane.buf) then pcall(vim.api.nvim_buf_delete, pane.buf, { force = true }) end
  if manual and owner.on_pane_close then owner.on_pane_close(pane.source, tab) end
end

function M.clear_buffer(owner, buf)
  for tab, pane in pairs(owner.panes) do
    if pane.source == buf then M.close_pane(owner, tab) end
  end
end

function M.present(owner, buf, entry, target)
  target = target or {}
  local destination, opts = buf, {
    inline = true, conceal = false, auto_resize = true,
    pos = { entry.block.end_row + 1, entry.block.end_col },
    range = { entry.block.end_row + 1, entry.block.end_col, entry.block.end_row + 1, entry.block.end_col },
    max_width = 80, max_height = 40,
  }
  local previous_entry, pane, title
  if target.layout == "pane" then
    local tab = target.tab
    if not vim.api.nvim_tabpage_is_valid(tab) then return nil, "Preview tab was closed" end
    pane = owner.panes[tab]
    if not pane then
      local scratch = vim.api.nvim_create_buf(false, true)
      vim.bo[scratch].bufhidden = "hide"
      vim.bo[scratch].filetype = "swiftuipreview"
      local ok, win = pcall(vim.api.nvim_open_win, scratch, false, {
        split = "right", win = vim.api.nvim_tabpage_get_win(tab),
        width = math.max(1, math.floor(vim.o.columns * 0.4)),
      })
      if not ok then vim.api.nvim_buf_delete(scratch, { force = true }); return nil, tostring(win) end
      pane = { buf = scratch, win = win }
      owner.panes[tab] = pane
      -- Move to the outside edge, including when other splits already exist.
      vim.api.nvim_win_call(win, function() vim.cmd("wincmd L") end)
      vim.api.nvim_win_set_width(win, math.max(1, math.floor(vim.o.columns * 0.4)))
      vim.wo[win].number, vim.wo[win].relativenumber = false, false
      vim.wo[win].signcolumn = "no"
      vim.wo[win].winfixwidth = true
    end
    previous_entry = pane.entry
    title = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t") .. " — " .. (entry.block.label or "Preview 1")
    destination = pane.buf
    opts = { inline = false, auto_resize = true, pos = { 1, 0 }, on_update_pre = function(placement)
      if owner.panes[target.tab] ~= pane or pane.entry ~= entry
        or not vim.api.nvim_win_is_valid(pane.win) then return end
      local util = require("snacks").image.util
      -- Choose the image width once when opening the pane. Later updates
      -- fit inside the existing split, preserving the user's chosen width.
      if not pane.sized then
        local initial = util.fit(placement.img.file, {
          width = math.max(1, math.floor(vim.o.columns * 0.4)),
          height = vim.api.nvim_win_get_height(pane.win),
        }, { info = placement.img.info })
        vim.api.nvim_win_set_width(pane.win, initial.width)
        pane.sized = true
      end
      local size = util.fit(placement.img.file, {
        width = vim.api.nvim_win_get_width(pane.win),
        height = vim.api.nvim_win_get_height(pane.win),
      }, { info = placement.img.info })
      local top = math.max(0, math.floor((vim.api.nvim_win_get_height(pane.win) - size.height) / 2))
      -- Anchor the grid after blank buffer rows so its position participates
      -- in Snacks' resize detection, even for images smaller than the pane.
      if vim.api.nvim_buf_line_count(pane.buf) ~= top + 1 then
        local lines = {}
        for i = 1, top + 1 do lines[i] = "" end
        local modifiable = vim.bo[pane.buf].modifiable
        vim.bo[pane.buf].modifiable = true
        vim.api.nvim_buf_set_lines(pane.buf, 0, -1, false, lines)
        vim.bo[pane.buf].modifiable = modifiable
      end
      placement.opts.pos = { top + 1, 0 }
      -- Snacks' progress timer creates an extmark outside placement.eids.
      -- Its placeholder renderer does not remove that mark once ready.
      local ns = require("snacks").image.placement.ns
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(placement.buf, ns, 0, -1, { details = true })) do
        for _, chunk in ipairs(mark[4].virt_text or {}) do
          if chunk[2] == "SnacksImageLoading" then
            vim.api.nvim_buf_del_extmark(placement.buf, ns, mark[1])
            break
          end
        end
      end
    end, on_update = function(placement)
      -- Put the grid above its blank anchor, avoiding an extra top row.
      local ns = require("snacks").image.placement.ns
      for _, id in ipairs(placement.eids) do
        local mark = vim.api.nvim_buf_get_extmark_by_id(placement.buf, ns, id, { details = true })
        if mark[3] and mark[3].virt_lines then
          vim.api.nvim_buf_set_extmark(placement.buf, ns, mark[1], mark[2], {
            id = id, virt_lines = mark[3].virt_lines, virt_lines_above = true,
          })
        end
      end
    end }
  end
  local function commit_pane()
    if pane then
      pane.source, pane.entry = buf, entry
      vim.wo[pane.win].winbar = title:gsub("%%", "%%%%")
    end
  end
  if not entry.image then
    commit_pane()
    if previous_entry then M.hide(previous_entry) end
    return true
  end
  local ok, placement = pcall(function()
    return require("snacks").image.placement.new(destination, entry.image, opts)
  end)
  if not ok then
    if pane and not pane.entry then M.close_pane(owner, target.tab) end
    return nil, tostring(placement)
  end
  commit_pane()
  if previous_entry and previous_entry ~= entry then M.hide(previous_entry) end
  M.hide(entry)
  entry.placement, entry.layout = placement, target.layout or "inline"
  return true
end

function M.place(owner, buf, entry, source, target)
  local stat = uv.fs_stat(source)
  if not stat or stat.type ~= "file" or stat.size == 0 then return nil, "Xcode returned a missing or empty snapshot: " .. source end
  local ext = source:match("%.([%w]+)$")
  if not ext or not vim.tbl_contains({ "png", "jpg", "jpeg", "heic", "tiff", "webp" }, ext:lower()) then
    return nil, "Unsupported preview snapshot format: " .. source
  end
  owner.sequence = owner.sequence + 1
  local path = owner.dir .. "/" .. owner.sequence .. "." .. ext
  local copied, err = uv.fs_copyfile(source, path)
  if not copied then return nil, "Cannot cache preview: " .. tostring(err) end
  owner.files[path] = true
  local old_image = entry.image
  entry.image = path
  local placed, placement_error = M.present(owner, buf, entry, target)
  if not placed then
    entry.image = old_image
    uv.fs_unlink(path); owner.files[path] = nil
    return nil, placement_error
  end
  if old_image and owner.files[old_image] then uv.fs_unlink(old_image); owner.files[old_image] = nil end
  return true
end

function M.move(entry)
  if not entry.placement or entry.layout == "pane" then return end
  local b = entry.block
  entry.placement.opts.pos = { b.end_row + 1, b.end_col }
  entry.placement.opts.range = { b.end_row + 1, b.end_col, b.end_row + 1, b.end_col }
  entry.placement:update()
end

function M.close(owner)
  for tab in pairs(owner.panes) do M.close_pane(owner, tab) end
  vim.api.nvim_del_augroup_by_id(owner.group)
  -- Only files recorded by this session are ours to delete.
  for file in pairs(owner.files) do uv.fs_unlink(file) end
  uv.fs_rmdir(owner.dir)
  owner.files = {}
end

return M
