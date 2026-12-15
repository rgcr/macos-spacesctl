# macos-spacesctl

Move and arrange app windows across macOS Mission Control desktops.

## Install

Requires macOS and Xcode Command Line Tools. The first build downloads dependencies.

```sh
make install
```

Builds and copies `spacesctl` to `~/.local/bin`. **That directory must be in your `PATH`.**
If needed, add this to `~/.zshrc` (or `~/.bashrc` for Bash):

```sh
export PATH="$HOME/.local/bin:$PATH"
```

Open a new terminal after editing. Use `make` to build without installing,
or `make uninstall` to remove the installed command.

## Move windows

```sh
# Find apps and desktop numbers
spacesctl list

# Move an app
spacesctl move --app Herdr --desktop 1

# Move all windows of an app
spacesctl move --app Safari --desktop 2 --all-windows
```

For one specific window, use `--window-id ID` instead of `--all-windows`.
Run `spacesctl --help` for all options.

## Arrange apps

Create `~/.config/spacesctl/config.toml` using **bundle IDs** from `list`:

```toml
[desktop.1]
apps = ["dev.herdr.app", "com.googlecode.iterm2"]

[desktop.2]
apps = ["com.apple.Safari"]
```

```sh
spacesctl arrange --dry-run   # Preview
spacesctl arrange             # Apply
```

Use `--config PATH` for another file. See [example config](config.example.toml).
If you set `XDG_CONFIG_HOME` to an absolute path, the default config lives under it.

## Keep in mind

- Create desktops first; use the numbers shown by `list`.
- Fullscreen and all-desktop windows are skipped. Apps are not launched.
- Moves are verified. If one fails, successful moves remain in place.

MIT licensed. The bridge adapts [Hammerspoon 2](https://github.com/Hammerspoon/Hammerspoon2)
code; attribution is preserved in [LICENSE](LICENSE).
