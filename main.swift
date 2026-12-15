import AppKit
import Foundation
import SpaceBridge

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func printTable(headers: [String], rows: [[String]]) {
    let table = [headers] + rows
    let widths = headers.indices.map { column in
        table.map { $0[column].count }.max() ?? 0
    }
    for row in table {
        let cells = row.enumerated().map { column, value in
            column == headers.count - 1
                ? value
                : value.padding(toLength: widths[column], withPad: " ", startingAt: 0)
        }
        print(cells.joined(separator: "  "))
    }
}

let args = Array(CommandLine.arguments.dropFirst())
let usage = """
spacesctl — Move and arrange macOS windows across Mission Control desktops

Usage:
  spacesctl list [--app NAME] [--all]
  spacesctl move --app NAME --desktop N [--window-id ID | --all-windows]
  spacesctl arrange [--config PATH] [--dry-run]

Commands:
  list           Show desktops and movable windows
  move           Move app windows and verify their destination
  arrange        Apply app-to-desktop mappings from a TOML config

Options:
  --app NAME      App name or bundle ID; required for move
  --desktop N     Destination desktop number from list, not a Space ID
  --window-id ID  Select a numeric window ID from list
  --all-windows   Move every eligible window of the selected app
  --all           Include helper and non-movable windows in list
  --config PATH   Arrangement file (default: ~/.config/spacesctl/config.toml)
  --dry-run       Preview arrange without moving windows
  -h, --help      Show this help

Examples:
  spacesctl list --app 'Microsoft Teams'
  spacesctl move --app Herdr --desktop 1
  spacesctl move --app 'Microsoft Teams' --desktop 2 --window-id 123
  spacesctl move --app com.google.Chrome --desktop 2 --all-windows
  spacesctl arrange --dry-run
  spacesctl arrange --config presentation.toml

Moving a window does not switch your current desktop. Fullscreen windows
and windows assigned to every desktop cannot be moved.
"""
let commands = ["list", "move", "arrange"]
let subcommandHelp = args.count == 2 && commands.contains(args[0])
    && ["--help", "-h"].contains(args[1])
if args.isEmpty || args.first == "--help" || args.first == "-h" || subcommandHelp {
    print(usage)
    exit(0)
}
guard let command = args.first, commands.contains(command) else {
    fail(usage)
}
var options: [String: String] = [:]
var showAll = false
var allWindows = false
var dryRun = false
let valueOptions = [
    "list": ["--app"],
    "move": ["--app", "--desktop", "--window-id"],
    "arrange": ["--config"],
]
var index = 1
while index < args.count {
    if args[index] == "--dry-run" {
        guard command == "arrange", !dryRun else { fail("--dry-run is allowed once, with arrange only") }
        dryRun = true
        index += 1
        continue
    }
    if args[index] == "--all-windows" {
        guard command == "move", !allWindows else {
            fail("--all-windows is allowed once, with move only")
        }
        allWindows = true
        index += 1
        continue
    }
    if args[index] == "--all" {
        guard command == "list", !showAll else { fail("--all is allowed once, with list only") }
        showAll = true
        index += 1
        continue
    }
    guard valueOptions[command]!.contains(args[index]),
          index + 1 < args.count, options[args[index]] == nil else {
        fail("Invalid or duplicate option: \(args[index])")
    }
    options[args[index]] = args[index + 1]
    index += 2
}
guard !allWindows || options["--window-id"] == nil else {
    fail("Choose --window-id or --all-windows, not both")
}

var assignments: [Assignment] = []
if command == "arrange" {
    let path = NSString(string: options["--config"] ?? defaultConfigPath()).expandingTildeInPath
    do {
        assignments = try readArrangement(path: path)
    } catch {
        fail("Invalid config at \(path): \(error.localizedDescription)")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW) else {
    fail("Cannot load SkyLight")
}
func symbol<T>(_ name: String, _ type: T.Type) -> T {
    guard let address = dlsym(handle, name) else { fail("Missing macOS function: \(name)") }
    return unsafeBitCast(address, to: type)
}
typealias Connection = @convention(c) () -> Int32
typealias DisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
typealias WindowSpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
let connection = symbol("SLSMainConnectionID", Connection.self)()
let displaySpaces = symbol("SLSCopyManagedDisplaySpaces", DisplaySpaces.self)
let windowSpaces = symbol("SLSCopySpacesForWindows", WindowSpaces.self)

func spacesForWindow(_ id: UInt32) -> [UInt64] {
    let value = windowSpaces(connection, 7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue()
    return (value as? [NSNumber] ?? []).map { $0.uint64Value }
}

struct Desktop {
    let number: Int
    let id: UInt64
    let display: Int
}
let displays = displaySpaces(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
var desktops: [Desktop] = []
for (displayIndex, display) in displays.enumerated() {
    for space in display["Spaces"] as? [[String: Any]] ?? [] {
        if (space["type"] as? NSNumber)?.intValue == 0,
           let id = (space["ManagedSpaceID"] as? NSNumber)?.uint64Value {
            desktops.append(Desktop(number: desktops.count + 1, id: id, display: displayIndex + 1))
        }
    }
}
guard !desktops.isEmpty else { fail("No Mission Control desktops found") }

func isMovable(_ spaces: [UInt64]) -> Bool {
    spaces.count == 1 && desktops.contains(where: { $0.id == spaces[0] })
}

struct Window {
    let id: UInt32
    let app: String
    let bundle: String
}
let running = NSWorkspace.shared.runningApplications
let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
let windows: [Window] = info.compactMap { item in
    guard (item[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
          let id = (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
          let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
          let owner = running.first(where: { $0.processIdentifier == pid }),
          let name = owner.localizedName,
          let bounds = item[kCGWindowBounds as String] as? [String: NSNumber],
          (bounds["Width"]?.doubleValue ?? 0) > 100,
          (bounds["Height"]?.doubleValue ?? 0) > 100 else { return nil }
    return Window(id: id, app: name, bundle: owner.bundleIdentifier ?? "")
}

if command == "list" {
    printTable(headers: ["DESKTOP", "SPACE ID", "DISPLAY"], rows: desktops.map {
        [String($0.number), String($0.id), String($0.display)]
    })
    print()
    var rows: [[String]] = []
    for window in windows {
        if let name = options["--app"],
           window.app.caseInsensitiveCompare(name) != .orderedSame,
           window.bundle != name { continue }
        let spaces = spacesForWindow(window.id)
        if !showAll && !isMovable(spaces) { continue }
        let numbers = desktops.filter { spaces.contains($0.id) }.map { String($0.number) }
        let location = numbers.isEmpty ? "-" : numbers.joined(separator: ",")
        rows.append([String(window.id), window.app, location, window.bundle])
    }
    printTable(headers: ["WINDOW ID", "APP", "DESKTOP(S)", "BUNDLE"], rows: rows)
    exit(0)
}

if command == "arrange" {
    let missing = assignments.map(\.desktop).filter { number in
        !desktops.contains(where: { $0.number == number })
    }
    guard missing.isEmpty else { fail("Missing desktop(s): \(missing). No windows moved.") }
    var rows: [[String]] = []
    var moves: [(Window, Desktop)] = []
    var already = 0
    var skipped = 0
    var absent = 0
    for assignment in assignments {
        let target = desktops.first { $0.number == assignment.desktop }!
        for bundle in assignment.apps {
            let matches = windows.filter { $0.bundle == bundle }
            if matches.isEmpty {
                let reason = running.contains { $0.bundleIdentifier == bundle }
                    ? "no matching windows" : "not running"
                rows.append(["-", bundle, String(target.number), "skip: \(reason)"])
                absent += 1
            }
            for window in matches {
                let spaces = spacesForWindow(window.id)
                let status: String
                if !isMovable(spaces) {
                    status = "skip: not movable"
                    skipped += 1
                } else if spaces == [target.id] {
                    status = "already placed"
                    already += 1
                } else {
                    let current = desktops.first { $0.id == spaces[0] }!.number
                    status = "move from \(current)"
                    moves.append((window, target))
                }
                rows.append([String(window.id), window.app, String(target.number), status])
            }
        }
    }
    printTable(headers: ["WINDOW ID", "APP", "DESKTOP", "ACTION"], rows: rows)
    if dryRun {
        print("\nDry run: \(moves.count) to move, \(already) already placed, \(skipped) windows skipped, \(absent) apps without windows")
        exit(0)
    }
    var failures = 0
    for (window, target) in moves {
        if let error = moveWindow(window, to: target) {
            FileHandle.standardError.write(Data(("Window \(window.id): \(error)\n").utf8))
            failures += 1
        }
    }
    print("\nArrange: \(moves.count - failures) placed, \(already) already placed, \(skipped) windows skipped, \(absent) apps without windows, \(failures) failed")
    exit(failures == 0 ? 0 : 1)
}

guard let name = options["--app"], let number = Int(options["--desktop"] ?? ""),
      let target = desktops.first(where: { $0.number == number }) else {
    fail("Supply --app NAME and an existing --desktop N")
}
let candidates = windows.filter { window in
    guard window.app.caseInsensitiveCompare(name) == .orderedSame || window.bundle == name else {
        return false
    }
    if let id = options["--window-id"] { return String(window.id) == id }
    let spaces = spacesForWindow(window.id)
    return isMovable(spaces)
}
guard !candidates.isEmpty else {
    fail("No eligible window found; run list --all --app '\(name)' to inspect windows and desktops")
}
guard allWindows || candidates.count == 1 else {
    fail("Found \(candidates.count) movable windows; select one with --window-id ID or use --all-windows")
}

func moveWindow(_ window: Window, to target: Desktop) -> String? {
    let before = spacesForWindow(window.id)
    guard isMovable(before) else {
        return "Window must be on one regular desktop"
    }
    if before == [target.id] {
        print("Window \(window.id) already on Desktop \(target.number); no change")
        return nil
    }
    print("Moving \(window.app) window \(window.id): Space \(before[0]) → \(target.id) (Desktop \(target.number))")
    guard moveDesktopWindow(window.id, target.id) else {
        return "New window-move operation unavailable"
    }
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        if spacesForWindow(window.id) == [target.id] {
            print("Verified: window \(window.id) is on Desktop \(target.number)")
            return nil
        }
    }
    return "Move not verified; current Spaces: \(spacesForWindow(window.id))"
}

var failures = 0
for window in candidates {
    if let error = moveWindow(window, to: target) {
        FileHandle.standardError.write(Data(("Window \(window.id): \(error)\n").utf8))
        failures += 1
    }
}
if failures > 0 {
    fail("\(failures) of \(candidates.count) windows failed; successful moves were kept")
}
