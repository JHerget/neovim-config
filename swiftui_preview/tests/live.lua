-- Opt-in live integration check. Run from a configured Xcode project:
-- nvim --headless -u NONE -i NONE -l /absolute/path/to/tests/swiftui_preview/live.lua Source.swift
-- Uses real Xcode, ImageMagick, and Snacks placements. Only terminal output is
-- stubbed: an actual terminal still needs an interactive visual check.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
package.path = root .. "/../?.lua;" .. root .. "/../?/init.lua;" .. package.path
vim.opt.runtimepath:append(vim.fn.expand("~/.local/share/nvim/site"))
for _, dir in ipairs(vim.fn.glob(vim.fn.stdpath("data") .. "/lazy/*", false, true)) do
  vim.opt.runtimepath:append(dir)
end
assert(arg[1], "Pass a Swift source file as the first argument")
local source = vim.fn.fnamemodify(arg[1], ":p")
require("snacks").setup({ image = { enabled = true } })
Snacks.image.terminal._env = { name = "headless-test", supported = true, placeholders = true }
Snacks.image.terminal.request = function() end
require("xcodebuild").setup({ restore_on_start = false })
require("neovim-config.swiftui_preview").setup()
vim.cmd.edit(source)
vim.bo.filetype = "swift"
local blocks, problem = require("neovim-config.swiftui_preview.discovery").discover(0)
assert(blocks and #blocks > 0, problem or "No native previews found")
local original = vim.api.nvim_buf_get_lines(0, 0, -1, false)
local errors, updated, warnings = {}, 0, {}
local notify = vim.notify
vim.notify = function(message, level)
  print(message)
  if level == vim.log.levels.ERROR then errors[#errors + 1] = message
  elseif level == vim.log.levels.WARN then warnings[#warnings + 1] = message
  elseif message:find("Updated ", 1, true) == 1 then updated = updated + 1 end
end
local function marks()
  return vim.api.nvim_buf_get_extmarks(0, Snacks.image.placement.ns, 0, -1, { details = true })
end
local function image_rows()
  local rows = {}
  for _, mark in ipairs(marks()) do
    if mark[4].virt_lines and #mark[4].virt_lines > 0 then rows[mark[2]] = true end
  end
  return rows
end
local ok, err = xpcall(function()
  local start = vim.uv.hrtime()
  -- Start with inline mode to exercise multiple previews explicitly.
  vim.cmd.SwiftUIPreviewToggleLayout()
  vim.cmd.SwiftUIPreviewAll()
  assert(vim.wait(#blocks * 200000, function() return #errors > 0 or updated + #warnings >= #blocks end, 20), "native render timed out")
  assert(#errors == 0, table.concat(errors, "\n"))
  assert(vim.wait(15000, function() return vim.tbl_count(image_rows()) == #blocks end, 20), "Snacks did not place every native snapshot")
  for _, block in ipairs(blocks) do assert(image_rows()[block.end_row], "missing image below preview block") end
  assert(vim.deep_equal(original, vim.api.nvim_buf_get_lines(0, 0, -1, false)), "rendering changed source")
  print(("Rendered and placed %d native previews in %.2fs"):format(#blocks, (vim.uv.hrtime() - start) / 1e9))
  local before = updated + #warnings
  vim.api.nvim_win_set_cursor(0, { blocks[1].row + 1, blocks[1].col + 1 })
  start = vim.uv.hrtime()
  vim.cmd.SwiftUIPreview()
  assert(vim.wait(200000, function() return #errors > 0 or updated + #warnings > before end, 20), "cursor render timed out")
  assert(#errors == 0, table.concat(errors, "\n"))
  print(("Warm cursor render completed in %.2fs"):format((vim.uv.hrtime() - start) / 1e9))
  before = updated + #warnings
  local source_buf, source_win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  vim.cmd.SwiftUIPreviewToggleLayout()
  assert(#marks() == 0, "layout switch retained inline previews")
  assert(vim.wait(200000, function() return #errors > 0 or updated + #warnings > before end, 20), "pane render timed out")
  assert(#errors == 0, table.concat(errors, "\n"))
  assert(updated + #warnings == before + 1, "pane rendered more than the first preview")
  assert(vim.api.nvim_get_current_win() == source_win, "pane stole source focus")
  assert(#marks() == 0, "inline images remained in pane mode")
  local pane
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "swiftuipreview" then pane = win end
  end
  assert(pane, "preview split missing")
  local pane_buf = vim.api.nvim_win_get_buf(pane)
  assert(vim.wait(15000, function()
    return #vim.api.nvim_buf_get_extmarks(pane_buf, Snacks.image.placement.ns, 0, -1, {}) > 0
  end, 20), "pane image missing")
  assert(vim.deep_equal(original, vim.api.nvim_buf_get_lines(source_buf, 0, -1, false)), "pane changed source")
  before = updated + #warnings
  vim.cmd.SwiftUIPreviewToggleLayout()
  assert(#marks() == 0, "layout switch restored cached inline previews")
  assert(not vim.api.nvim_win_is_valid(pane), "pane leaked after switching inline")
  assert(updated + #warnings == before, "layout switch rendered inline previews")
  vim.cmd.SwiftUIPreviewAll()
  assert(vim.wait(#blocks * 200000, function() return #errors > 0 or updated + #warnings >= before + #blocks end, 20), "inline restoration timed out")
  assert(#errors == 0, table.concat(errors, "\n"))
  assert(vim.wait(15000, function() return vim.tbl_count(image_rows()) == #blocks end, 20), "inline images were not restored")
  assert(not vim.api.nvim_win_is_valid(pane), "pane leaked after switching inline")
  print("Native first-preview pane rendering and inline restoration passed")
  vim.cmd.SwiftUIPreviewClear()
  assert(#marks() == 0, "image placements leaked after clear")
  print("Native command, source preservation, cursor refresh, and cleanup checks passed; terminal graphics output stubbed")
end, debug.traceback)
vim.notify = notify
if not ok then io.stderr:write(err .. "\n"); vim.cmd("cquit 1") else vim.cmd("qa!") end
