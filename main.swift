import Foundation
import SpaceBridge

struct CLIError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func report(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func fail(_ message: String) -> Never {
    report(message)
    exit(1)
}

func printTable(headers: [String], rows: [[String]]) {
    let table = [headers] + rows
    let widths = headers.indices.map { column in table.map { $0[column].count }.max() ?? 0 }
    for row in table {
        let cells = row.enumerated().map { column, value in
            column == headers.count - 1 ? value : value.padding(toLength: widths[column], withPad: " ", startingAt: 0)
        }
        print(cells.joined(separator: "  "))
    }
}

let usage = """
spacesctl — Move and arrange macOS windows across Mission Control desktops

Usage:
  spacesctl list [--app NAME] [--all]
  spacesctl move --app NAME --desktop N [--window-id ID | --all-windows]
  spacesctl arrange [--config PATH] [--dry-run | --watch | --background] [--verbose]
  spacesctl arrange --stop | --status
  spacesctl --version

Options:
  --app NAME      App name or bundle ID; required for move
  --desktop N     Destination desktop number from list, not a Space ID
  --window-id ID  Select a numeric window ID from list
  --all-windows   Move every eligible window of the selected app
  --all           Include helper and non-movable windows in list
  --config PATH   Arrangement file (default: ~/.config/spacesctl/config.toml)
  --dry-run       Preview arrange without moving windows
  --verbose       Show arrange window IDs, skips, and move verification
  --watch         Arrange now, then watch newly opened windows until Ctrl+C
  -b, --background  Same as --watch, in the background until stopped or logout
  --stop          Stop the background watcher
  --status        Show background watcher status
  --version       Show the version embedded at build time
  -h, --help      Show this help

Examples:
  spacesctl list --app 'Microsoft Teams'
  spacesctl move --app Herdr --desktop 1
  spacesctl move --app com.apple.Safari --desktop 2 --all-windows
  spacesctl arrange --dry-run
  spacesctl arrange -b --config presentation.toml

Moving windows does not switch your desktop. Fullscreen and all-desktop
windows are skipped. Watchers leave later manual moves alone; restart the
watcher after editing its config. Background mode does not start at login.
"""

enum ArrangeMode { case once, preview, watch, background, stop, status }

func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    if args == ["--version"] {
        print("spacesctl \(String(cString: spacesctlVersion()))")
        return
    }
    let commands = ["list", "move", "arrange"]
    let subcommandHelp = args.count == 2 && commands.contains(args[0]) && ["--help", "-h"].contains(args[1])
    if args.isEmpty || args == ["--help"] || args == ["-h"] || subcommandHelp {
        print(usage)
        return
    }
    guard let command = args.first, commands.contains(command) else { throw CLIError(usage) }
    var options: [String: String] = [:]
    var flags: Set<String> = []
    var mode = ArrangeMode.once
    let modes: [String: ArrangeMode] = [
        "--dry-run": .preview, "--watch": .watch, "--background": .background,
        "-b": .background, "--stop": .stop, "--status": .status,
    ]
    let valueOptions = ["list": ["--app"], "move": ["--app", "--desktop", "--window-id"], "arrange": ["--config"]]
    var index = 1
    while index < args.count {
        let argument = args[index]
        if let selected = modes[argument] {
            guard command == "arrange", mode == .once else {
                throw CLIError("Choose one arrange mode: --dry-run, --watch, --background, --stop, or --status")
            }
            mode = selected
        } else if argument == "--verbose" {
            guard command == "arrange", flags.insert(argument).inserted else {
                throw CLIError("--verbose is allowed once, with arrange only")
            }
        } else if argument == "--all" || argument == "--all-windows" {
            guard command == (argument == "--all" ? "list" : "move"), flags.insert(argument).inserted else {
                throw CLIError("Invalid or duplicate option: \(argument)")
            }
        } else {
            guard valueOptions[command]!.contains(argument), index + 1 < args.count,
                  !args[index + 1].hasPrefix("-"), options[argument] == nil else {
                throw CLIError("Invalid, missing, or duplicate option: \(argument)")
            }
            options[argument] = args[index + 1]
            index += 1
        }
        index += 1
    }
    let verbose = flags.contains("--verbose")
    if mode == .stop || mode == .status {
        guard options["--config"] == nil, !verbose else { throw CLIError("--config and --verbose cannot be used with --stop or --status") }
        if mode == .stop { try stopBackground() } else { try showBackgroundStatus() }
        return
    }
    let allWindows = flags.contains("--all-windows")
    guard !allWindows || options["--window-id"] == nil else { throw CLIError("Choose --window-id or --all-windows, not both") }
    let configPath = URL(fileURLWithPath: NSString(string: options["--config"] ?? defaultConfigPath()).expandingTildeInPath)
        .standardizedFileURL.path
    var assignments: [Assignment] = []
    if command == "arrange" {
        do { assignments = try readArrangement(path: configPath) }
        catch { throw CLIError("Invalid config at \(configPath): \(error.localizedDescription)") }
    }
    let system = try WindowSystem()
    let desktops = try system.desktops()
    if command == "arrange" {
        try validateDestinations(assignments, desktops: desktops)
        switch mode {
        case .background: try startBackground(configPath: configPath, verbose: verbose)
        case .watch: try watchWindows(assignments, system: system, verbose: verbose)
        default:
            let result = try arrangeOnce(assignments, system: system, preview: mode == .preview, verbose: verbose)
            if result.failures > 0 { exit(1) }
        }
        return
    }
    let windows = system.windows().filter(\.eligibleSize)
    func matches(_ window: Window, _ name: String) -> Bool {
        window.app.caseInsensitiveCompare(name) == .orderedSame || window.bundle == name
    }
    if command == "list" {
        printTable(headers: ["DESKTOP", "SPACE ID", "DISPLAY"], rows: desktops.map {
            [String($0.number), String($0.id), String($0.display)]
        })
        print()
        var rows: [[String]] = []
        for window in windows {
            if let name = options["--app"], !matches(window, name) { continue }
            let spaces = system.spaces(for: window.id)
            if !flags.contains("--all") && !isMovable(spaces, on: desktops) { continue }
            let numbers = desktops.filter { spaces.contains($0.id) }.map { String($0.number) }
            rows.append([String(window.id), window.app, numbers.isEmpty ? "-" : numbers.joined(separator: ","), window.bundle])
        }
        printTable(headers: ["WINDOW ID", "APP", "DESKTOP(S)", "BUNDLE"], rows: rows)
        return
    }
    guard let name = options["--app"], let number = Int(options["--desktop"] ?? ""),
          let target = desktops.first(where: { $0.number == number }) else {
        throw CLIError("Supply --app NAME and an existing --desktop N")
    }
    let candidates = windows.filter { window in
        guard matches(window, name) else { return false }
        if let id = options["--window-id"] { return String(window.id) == id }
        return isMovable(system.spaces(for: window.id), on: desktops)
    }
    guard !candidates.isEmpty else { throw CLIError("No eligible window found; run list --all --app '\(name)' to inspect windows") }
    guard allWindows || candidates.count == 1 else {
        throw CLIError("Found \(candidates.count) movable windows; select --window-id ID or use --all-windows")
    }
    var failures = 0
    for window in candidates {
        if let error = system.move(window, to: target, on: desktops) {
            report("Window \(window.id): \(error)")
            failures += 1
        } else {
            print("\(window.app) window \(window.id) is on Desktop \(target.number)")
        }
    }
    if failures > 0 { throw CLIError("\(failures) of \(candidates.count) windows failed; successful moves were kept") }
}

do { try run() } catch { fail(error.localizedDescription) }
