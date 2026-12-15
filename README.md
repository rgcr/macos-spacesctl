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
or `make uninstall` to remove the installed command and keep your config.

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

`make install` creates `~/.config/spacesctl/config.toml` from the example
if it does not exist. Existing configs are preserved.
Edit it before arranging apps, using **bundle IDs** from `list`:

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
Add `--verbose` for window IDs, skip reasons, and move verification.

## Watch new windows

```sh
spacesctl arrange --watch       # Foreground; Ctrl+C stops
spacesctl arrange --background  # Background; shortcut: -b
spacesctl arrange --status      # Check background watcher
spacesctl arrange --stop        # Stop background watcher
```

Arranges existing windows once, then checks for new ones every second.
Later manual moves are left alone. Run `spacesctl arrange` to reapply your layout.
Restart the watcher after config edits. Background mode stops at logout;
logs go to `~/Library/Logs/spacesctl.log`. Stop it before uninstalling.

## Version

`spacesctl --version` shows the Git version embedded by `make`.
Tags such as `v0.1.0` become `0.1.0`; untagged builds show the commit ID,
and local edits add `-dirty`. Without Git, use `make VERSION=0.1.0`.

## Keep in mind

- Create desktops first; use the numbers shown by `list`.
- Fullscreen and all-desktop windows are skipped. Apps are not launched.
- Moves are verified. If one fails, successful moves remain in place.

MIT licensed. The bridge adapts [Hammerspoon 2](https://github.com/Hammerspoon/Hammerspoon2)
code; attribution is preserved in [LICENSE](LICENSE).
