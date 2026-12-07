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
Run `:XcodeGen init` in your app directory to create `project.json`.
Enter the app name, bundle identifier, and minimum iOS version,
then add your Swift app source files in that directory.

Run `:XcodeGen` in Neovim to generate the Xcode project.
Use `:XcodebuildSetup` or `<leader>xs` to select the project, scheme, and simulator.
Setup also generates the build-server configuration when `xcode-build-server` is installed.

- `<leader>xr` generates the Xcode project, then builds and runs the app.
- `<leader>xb` generates the Xcode project, then builds the app.

Build actions wait for generation to succeed.
