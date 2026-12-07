# Neovim Config

## Install
1. Clone the repo
```
mkdir -p ~/.config/nvim/lua
cd ~/.config/nvim/lua
git clone https://github.com/JHerget/neovim-config.git neovim-config
```

2. Install Dependencies
    * [Install brew](https://brew.sh/)
    * `brew install ripgrep`
    * `brew install cmake`
    * `brew install tree-sitter-cli`
    * `brew install unzip`

    iOS Specific:
    * `brew install xcodegen`
    * `brew install xcode-build-server`
    * `brew install xcp`
    * `brew install xcbeautify`
    * `brew install jq`
    * `brew install coreutils`

3. Install Hack nerd font (optional)

## Setup
1. In `~/.config/nvim/` create a file `init.lua` that contains:
```
require("neovim-config.plugins-setup")
require("neovim-config.core.options")
require("neovim-config.core.keymaps")
```

2. Set NeoVim as Default Git Editor (optional)
```
git config --global core.editor "nvim"
```

## Notes
Run `:XcodeGen init` in your app directory to create `project.json`. It prompts for
the app name, bundle identifier, and minimum iOS version. Sources are read from
the current directory, excluding `DerivedData` and `build`.
Then run `:XcodeGen` to generate the Xcode project from `project.json` and open
`:XcodebuildSetup` to select the project, scheme, and simulator. The setup also
generates the build-server configuration when `xcode-build-server` is installed.
Add your Swift app source files before building.

From any buffer, use `:build` for `:XcodebuildBuild` and `:run`
for `:XcodebuildBuildRun`. These are command-line
abbreviations that expand when you press Enter or Space.
