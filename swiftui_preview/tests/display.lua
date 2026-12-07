-- Real Snacks placement regression, with terminal graphics output stubbed.
-- nvim --headless -u NONE -i NONE -l swiftui_preview/tests/display.lua
local root = vim.fn.getcwd()
package.path = root .. "/../?.lua;" .. root .. "/../?/init.lua;" .. package.path
vim.opt.runtimepath:append(vim.fn.expand("~/.local/share/nvim/lazy/snacks.nvim"))
local cache = vim.fn.tempname()
vim.fn.mkdir(cache, "p")
local stdpath = vim.fn.stdpath
vim.fn.stdpath = function(kind) return kind == "cache" and cache or stdpath(kind) end
require("snacks").setup({ image = { enabled = true } })
Snacks.image.terminal._env = { supported = true, placeholders = true }
Snacks.image.terminal.request = function() end
local Display = require("neovim-config.swiftui_preview.display")
local owner = Display.new()
local source = vim.api.nvim_get_current_buf()
local tab = vim.api.nvim_get_current_tabpage()
local entry = { block = { end_row = 0, end_col = 0 } }
local image_new = Snacks.image.image.new
local release = false
-- Hold readiness long enough for the real progress timer to draw its text.
Snacks.image.image.new = function(...)
  local image = image_new(...)
  local ready = image.ready
  image.ready = function(self) return release and ready(self) end
  return image
end
local function marks(buf)
  return vim.api.nvim_buf_get_extmarks(buf, Snacks.image.placement.ns, 0, -1, { details = true })
end
local function loading(buf)
  for _, mark in ipairs(marks(buf)) do
    for _, chunk in ipairs(mark[4].virt_text or {}) do
      if chunk[2] == "SnacksImageLoading" then return true end
    end
  end
  return false
end
local function grid(buf)
  for _, mark in ipairs(marks(buf)) do
    if mark[4].virt_lines and #mark[4].virt_lines > 0 then return true end
  end
  return false
end
local ok, err = xpcall(function()
  local image = cache .. "/source.png"
  local result = vim.system({ "magick", "-size", "120x240", "xc:white", image }):wait()
  assert(result.code == 0, result.stderr)
  assert(Display.place(owner, source, entry, image, { layout = "pane", tab = tab }))
  local pane = owner.panes[tab]
  assert(vim.wait(3000, function() return loading(pane.buf) end, 10), "loading text never appeared")
  release = true
  assert(vim.wait(5000, function()
    entry.placement:update()
    return grid(pane.buf)
  end, 20), "image grid never appeared")
  assert(not loading(pane.buf), "loading text remained after image rendered")
  local initial = Snacks.image.util.fit(entry.placement.img.file, {
    width = math.max(1, math.floor(vim.o.columns * 0.4)),
    height = vim.api.nvim_win_get_height(pane.win),
  }, { info = entry.placement.img.info })
  assert(vim.api.nvim_win_get_width(pane.win) == initial.width, "initial pane width does not fit image")
  local function check_width()
    local expected = Snacks.image.util.fit(entry.placement.img.file, {
      width = vim.api.nvim_win_get_width(pane.win),
      height = vim.api.nvim_win_get_height(pane.win),
    }, { info = entry.placement.img.info })
    assert(entry.placement._state.loc.width == expected.width, "image does not fit pane width")
    local height = vim.api.nvim_win_get_height(pane.win)
    local image_height = entry.placement._state.loc.height
    local top = math.max(0, math.floor((height - image_height) / 2))
    local found, overlay
    for _, mark in ipairs(marks(pane.buf)) do
      if mark[4].virt_text and mark[4].virt_text_win_col == 0 then
        assert(mark[2] == top, "first image row is not centered")
        overlay = true
      end
      if mark[4].virt_lines then
        assert(mark[2] == top and not mark[4].virt_lines_above, "image rows must follow the visible anchor")
        assert(#mark[4].virt_lines == image_height - 1, "unexpected image grid height")
        found = true
      end
    end
    assert(overlay, "first image row must overlay the anchor so topline=1 cannot clip it")
    assert(found, "centered image grid missing")
  end
  check_width()
  vim.wait(200)
  assert(not loading(pane.buf), "progress timer restored loading text")
  vim.api.nvim_win_set_width(pane.win, 25)
  entry.placement:update()
  vim.wait(50)
  assert(grid(pane.buf) and not loading(pane.buf), "resize lost image or restored loading text")
  assert(vim.api.nvim_win_get_width(pane.win) == 25, "manual width was reset")
  check_width()
  -- Editor height changes must preserve the chosen width and recenter.
  vim.o.lines = vim.o.lines + 20
  entry.placement:update()
  vim.wait(100)
  assert(vim.api.nvim_win_get_width(pane.win) == 25, "height change reset manual width")
  check_width()
  -- Refreshing with a different image must preserve manual width too.
  local replacement = cache .. "/wide.png"
  assert(vim.system({ "magick", "-size", "240x120", "xc:white", replacement }):wait().code == 0)
  assert(Display.place(owner, source, entry, replacement, { layout = "pane", tab = tab }))
  assert(vim.wait(5000, function() return entry.placement._state ~= nil end, 20), "replacement not rendered")
  assert(vim.api.nvim_win_get_width(pane.win) == 25, "refresh reset manual width")
  check_width()
  assert(not loading(pane.buf), "replacement left loading text")
  vim.o.lines = vim.o.lines + 10
  entry.placement:update()
  vim.wait(100)
  check_width()
  vim.api.nvim_win_set_width(pane.win, 8)
  entry.placement:update()
  vim.wait(100)
  assert(vim.api.nvim_win_get_width(pane.win) == 8, "narrow manual width was reset")
  check_width()
  print("SwiftUI preview: real Snacks loading, width, and vertical-centering regressions passed")
end, debug.traceback)
Snacks.image.image.new = image_new
Display.remove(owner, entry)
Display.close(owner)
vim.fn.stdpath = stdpath
vim.fn.delete(cache, "rf")
if not ok then io.stderr:write(err .. "\n"); vim.cmd("cquit 1") else vim.cmd("qa!") end
