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

    Android Specific:
    * `brew install android-cli`
    *
    ```
    export ANDROID_HOME="$HOME/Library/Android/sdk"
    mkdir -p "$ANDROID_HOME"
    android --sdk="$ANDROID_HOME" sdk install emulator platform-tools
    ```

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

## iOS development
The `ios-dev` plugin provides `:XcodeGen init`. Run it in your app directory to create `project.json`.
Enter the app name, bundle identifier, and minimum iOS version,
then add your Swift app source files in that directory.

Run `:XcodeGen` in Neovim to generate the Xcode project.
Use `:XcodebuildSetup` or `<leader>xs` to select the project, scheme, and simulator.
Setup also generates the build-server configuration when `xcode-build-server` is installed.

- `<leader>xr` generates the Xcode project, then builds and runs the app.
- `<leader>xb` generates the Xcode project, then builds the app.

Build actions wait for generation to succeed.

## Android development
Run `:AndroidGen init` from your project root. Enter the app name, package name,
and minimum Android API level. `android-dev` creates a Kotlin/Jetpack Compose
starter under `Android/` and writes `Dockerfile` and `docker-compose.yaml` at the
root. Docker Compose supplies Gradle, Java, and the build SDK.

- `<leader>xs` shows existing Android virtual devices and profiles available to
  install. Selecting a new profile lets the Android CLI download what it needs
  and create the device. The picker saves the selected device for this project.
- `<leader>xb` builds in Docker and exports `artifacts/app-debug.apk`.
- `<leader>xr` builds, starts or reuses the selected emulator, waits for it to
  boot, and installs the APK. If there is no saved emulator, it opens the picker.

Android builds use Docker Compose with `linux/amd64` support. Running an emulator
uses Android SDK tools from `ANDROID_HOME`, `ANDROID_SDK_ROOT`,
`~/Library/Android/sdk`, or `PATH`. Listing and installing new profiles requires
`android` on `PATH`. [Android CLI documentation](https://developer.android.com/tools/agents/android-cli)

In a project with both platforms, the shortcuts use Android from `Android/` or
the root Docker files and iOS from Swift and XcodeGen files. Shared files such as
the root README open a platform picker.
