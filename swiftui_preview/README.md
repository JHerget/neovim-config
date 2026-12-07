# Native SwiftUI previews

The local `neovim-config.swiftui_preview` module renders native `#Preview` blocks through
Xcode's headless MCP service. It needs no Swift package, view modifier, or preview
host in your app. Existing `XcodebuildPreview*` commands still use the separate
modifier-based integration.

Requirements: Xcode 27.2 with headless MCP tools, a compatible simulator runtime,
the Swift Tree-sitter parser, ImageMagick, and a terminal with Kitty graphics and
Unicode placeholders (Ghostty or Kitty). The iOS 18.1 runtime cannot render
previews with this Xcode; install a current runtime through Xcode Settings →
Components, or `xcodebuild -downloadPlatform iOS`.

Install ImageMagick with `brew install imagemagick`.

Select full Xcode in the shell used to launch Neovim:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
sudo env DEVELOPER_DIR="$DEVELOPER_DIR" xcrun mcp-server enable
sudo env DEVELOPER_DIR="$DEVELOPER_DIR" xcrun mcp-server allow-folder /path/to/project --always
xcrun mcp-server open /path/to/project/App.xcodeproj
```

Neovim needs its own Xcode MCP client permission. If rendering reports a pending
approval, approve Neovim in the Xcode MCP menu bar icon, or inspect requests using
`xcrun mcp-server status --format json` and approve the relevant ID with
`sudo env DEVELOPER_DIR="$DEVELOPER_DIR" xcrun mcp-server approve ID --always`.
Updating the Neovim executable may require renewing this permission.

Launch Neovim from your project root and run `:XcodebuildSetup` to select the
project, scheme, and simulator. The module also discovers nearby projects if
xcodebuild.nvim has no project selected.

| Command | Mapping | Action |
| --- | --- | --- |
| `:SwiftUIPreview` | `<leader>xp` | Render the preview under the cursor in inline mode, falling back to the first; render the first in vertical mode |
| `:SwiftUIPreviewAll` | `<leader>xP` | Render all previews in the current Swift file |
| `:SwiftUIPreviewToggleLayout` | `<leader>xv` | Toggle this Swift buffer between inline previews and a right-side pane |
| `:SwiftUIPreviewClear` | `<leader>xc` | Clear this buffer's images and pending work |
| `:SwiftUIPreviewHealth` | `<leader>xh` | Inspect service, dependencies, workspace, and tool compatibility |
| `:SwiftUIPreviewToggleAutoReload` | — | Toggle vertical-pane refresh on save for this session |

Manual render commands save the current buffer, including normal write hooks.
Rendering is asynchronous and serialized. An edit invalidates pending results;
failed renders keep the previous image. Images appear below each block and move
with it. Clearing, closing the buffer, and exiting release owned images and
cache files. Exiting terminates the owned bridge, leaving the shared Xcode
service running.

The right-side vertical pane is the default layout. No previews appear on opening
or saving a file until you render with `<leader>xp` or `<leader>xP`, or switch
from inline to vertical mode.
In pane mode, both bindings render only the first `#Preview` in source order;
the other previews are not rendered. Automatic refresh does the same once a
preview has been rendered. Use `<leader>xv` to switch to inline previews. Layout choices
last for the current session and are per buffer.

Switching layouts clears visible and cached previews and cancels pending renders.
Switching from inline to vertical immediately renders the first preview and
enables save refreshes. Switching from vertical to inline leaves previews hidden
until you use `<leader>xp` or `<leader>xP`. Failed renders retain
the previous snapshot. When opened, the pane defaults to the image's width,
fitting its proportions to the pane's height and at most 40% of the editor width.
Resize it normally; image refreshes preserve the chosen pane width and fit the
image within it. Closing and reopening the pane restores the image-width default.
The image is vertically
centered in the available pane height. Opening it keeps focus in the source window.
Each tab has one pane showing the most recently explicitly previewed source;
save refreshes from other files do not replace it. Preview commands issued inside
the pane act on its source buffer. Previewing the same source in another tab moves
its pane there.

Close the pane normally to hide it and suspend its save refreshes; render again
to reopen it. `:SwiftUIPreviewClear` closes its pane and clears its cached images.

Configuration lives in [`plugins/swift.lua`](../plugins/swift.lua):

```lua
require("neovim-config.swiftui_preview").setup({
  refresh_on_save = true,
  debounce = 500,
  initialize_timeout = 15000,
  render_timeout = 180000,
})
```

`refresh_on_save` defaults to `true` and applies only to the vertical pane.
Inline previews never reload on save, regardless of this setting. Saving the
source displayed in an open pane refreshes its first preview after the debounce
delay. `:SwiftUIPreviewClear` disables save refresh for that buffer until you render
again. Durations are milliseconds.

Use `:SwiftUIPreviewToggleAutoReload` to toggle vertical-pane reload on save across buffers without
restarting Neovim. A notification shows whether it is enabled. Disabling it
cancels scheduled save refreshes; renders already in progress finish normally.
Enabling it refreshes the visible pane on the next save. The toggle also works
while inline, remembering your choice for the next time you use the pane.

Xcode navigator paths are resolved by comparing saved file contents; ambiguous
matches prompt for a selection. Rendering honors the configured scheme. When
Xcode advertises a matching render destination, the module uses it and checks
the returned destination; otherwise it reports Xcode's automatically chosen
destination. A cold request can require a discovery render before selecting a
different simulator.

Snapshots are static. Files containing conditional compilation or legacy
`PreviewProvider` declarations are rejected because their indices may differ
from native source order. Move previews into an unconditional native preview
file for now. Unsupported MCP schemas and missing dependencies produce errors
instead of falling back to GUI Xcode. Use `:checkhealth snacks` for terminal
image problems.

Run the isolated transport, discovery, scheduler, and placement tests from this
repository root:

```sh
nvim --headless -u NONE -i NONE -l swiftui_preview/tests/run.lua
```

For an opt-in live check, run `swiftui_preview/tests/live.lua` by its absolute path
from a configured Xcode project, passing the Swift source path as its argument.
This renders through real Xcode and checks real Snacks virtual-line placements;
terminal graphics output is stubbed, so also inspect images interactively.
