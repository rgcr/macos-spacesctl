# macos-spacesctl

Move and arrange macOS windows across Mission Control desktops from the command line.
The `spacesctl` command uses Swift with a small Objective-C bridge; no background service.

## Build

Requires macOS and Xcode Command Line Tools (`swiftc`, `clang`, and `make`).
Swift Package Manager fetches the pinned TOMLDecoder dependency on the first
build. Keep `Package.resolved` with the project for reproducible dependencies.

```sh
make
./build/spacesctl --help
```

Build output stays in `build/`. Use `make clean` to remove it.

## Use

```sh
# Inspect desktops and windows without moving them
./build/spacesctl list
./build/spacesctl list --app Herdr

# Include helper and other non-movable windows for troubleshooting
./build/spacesctl list --all

# Move one app window to Desktop 1
./build/spacesctl move --app Herdr --desktop 1

# Select a specific window when an app has several
./build/spacesctl move --app Herdr --desktop 1 --window-id WINDOW_ID

# Move all eligible windows using a stable bundle ID
./build/spacesctl move --app com.google.Chrome --desktop 2 --all-windows
```

## Arrange

Put mappings in `~/.config/spacesctl/config.toml` (or under an absolute
`$XDG_CONFIG_HOME`). See `config.example.toml` for a complete example:

```toml
[desktop.1]
apps = [
  "dev.herdr.app",
  "com.googlecode.iterm2",
]

[desktop.2]
apps = [
  "com.google.Chrome",
  "org.mozilla.firefox",
]
```

```sh
./build/spacesctl arrange --dry-run
./build/spacesctl arrange
./build/spacesctl arrange --config presentation.toml --dry-run
```

Arrangement entries use bundle IDs and move all eligible windows for each app.
Apps that are not running or have no matching windows are skipped. Missing
desktops, invalid TOML, or duplicate app assignments stop the command before any
moves. Preview and execution report planned moves, already placed windows, and
skips. Execution verifies each move, continues after failures, and exits nonzero
if any move fails. Successful moves are kept; no automatic rollback occurs.

New windows opened during execution are handled on the next run. `--dry-run`
never invokes the native movement operation.

## Window selection

`--app` accepts an application name or bundle ID. Desktop numbers follow the
order returned by macOS, excluding fullscreen Spaces and continuing across
displays. Use `list` to confirm the mapping; internal Space IDs are not desktop
numbers. Automatic selection considers only windows on one regular desktop,
ignoring helper windows without a Space. If several movable windows remain,
select one with `--window-id`, or move them together with `--all-windows`.
These two options cannot be combined. Batch moves process each eligible window
and verify its destination; windows already there are left alone. If a move
fails, the remaining windows are still attempted and the command exits nonzero.
Successful moves are kept; there is no automatic rollback. No matching movable
windows also produces a nonzero exit status.

The prototype inspects normal-layer windows larger than 100×100 points. By
default, `list` shows only windows on one regular desktop, matching automatic
move selection. `--all` also includes helpers without a desktop, fullscreen
windows, and windows on multiple desktops. A `-` means no regular desktop was
found. Fullscreen windows and windows assigned to every desktop cannot be moved.
A successful
command confirms the destination through a separate Space-membership query;
it times out after five seconds if the move cannot be verified. It does not
switch the visible desktop or resize windows.

## How it works

- `main.swift`: parses arguments, finds apps/windows, maps desktops, and verifies
  moves using WindowServer queries
- `Arrangement.swift`: decodes and validates the TOML config
- `bridge/bridge.m` / `bridge/bridge.h`: invoke
  `SLSBridgedMoveWindowsToManagedSpaceOperation` in Apple's private SkyLight
  framework
- `LICENSE`: retains the MIT notice for the bridge adapted from
  [Hammerspoon 2](https://github.com/Hammerspoon/Hammerspoon2/blob/main/Hammerspoon%202/Modules/hs.screen/HSSpacesPrivate.m)

Verified moving Herdr from Desktop 2 to Desktop 1 on macOS 27.2.1, without
changing SIP settings. Private APIs can change across macOS updates; this is
an experimental local tool. Hammerspoon shortcuts are not implemented yet.
