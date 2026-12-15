import AppKit
import Darwin

final class WatcherLock {
    private let descriptor: Int32

    init() throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/spacesctl")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let fd = open(directory.appendingPathComponent("watch.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CLIError("Cannot open watcher lock: \(String(cString: strerror(errno)))") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw CLIError("A watcher is already running. Stop it before starting another.")
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}

// Remember windows for the lifetime of their app, including temporarily hidden ones.
// Newly created windows get up to 15 seconds to acquire a regular desktop.
struct WindowTracker {
    private var seen: Set<WindowKey>
    private var waiting: [WindowKey: TimeInterval]

    init(handled: Set<WindowKey>) {
        seen = handled
        waiting = [:]
    }

    mutating func candidates(visible: Set<WindowKey>, activePIDs: Set<Int32>, now: TimeInterval) -> Set<WindowKey> {
        seen = seen.filter { activePIDs.contains($0.pid) }
        waiting = waiting.filter { activePIDs.contains($0.key.pid) && now - $0.value < 15 }
        for key in visible.subtracting(seen) {
            seen.insert(key)
            waiting[key] = now
        }
        return Set(waiting.filter { visible.contains($0.key) && now - $0.value >= 1 }.keys)
    }

    mutating func handled(_ key: WindowKey) { waiting.removeValue(forKey: key) }
}

func validateDestinations(_ assignments: [Assignment], desktops: [Desktop]) throws {
    let missing = assignments.map(\.desktop).filter { number in !desktops.contains { $0.number == number } }
    guard missing.isEmpty else { throw CLIError("Missing desktop(s): \(missing). No windows moved.") }
}

private func printAppMoves(_ moves: [(Window, Desktop)]) {
    let counts = Dictionary(grouping: moves, by: { $0.0.bundle }).mapValues(\.count)
    let width = moves.map { $0.0.app.count }.max() ?? 0
    var printed: Set<String> = []
    for (window, target) in moves where printed.insert(window.bundle).inserted {
        let name = window.app.padding(toLength: width, withPad: " ", startingAt: 0)
        let count = counts[window.bundle]!
        let suffix = count > 1 ? " · \(count) windows" : ""
        print("\(name)  → Desktop \(target.number)\(suffix)")
    }
}

private func executeMoves(_ moves: [(Window, Desktop)], system: WindowSystem, desktops: [Desktop], verbose: Bool,
                          shouldStop: () -> Bool = { false })
    -> (moved: Int, failures: Int) {
    var successful: [(Window, Desktop)] = []
    var failures = 0
    for (window, target) in moves {
        if shouldStop() { break }
        if let error = system.move(window, to: target, on: desktops, verbose: verbose) {
            let name = verbose ? "\(window.app) window \(window.id)" : window.app
            report("Failed: \(name) → Desktop \(target.number): \(error)")
            failures += 1
        } else {
            successful.append((window, target))
        }
    }
    if !verbose { printAppMoves(successful) }
    return (successful.count, failures)
}

func arrangeOnce(_ assignments: [Assignment], system: WindowSystem, preview: Bool, verbose: Bool) throws -> (handled: Set<WindowKey>, failures: Int) {
    let desktops = try system.desktops()
    try validateDestinations(assignments, desktops: desktops)
    let windows = system.windows().filter(\.eligibleSize)
    let running = NSWorkspace.shared.runningApplications
    var rows: [[String]] = []
    var moves: [(Window, Desktop)] = []
    var handled: Set<WindowKey> = []
    var already = 0
    var skipped = 0
    var absent = 0
    for assignment in assignments {
        let target = desktops.first { $0.number == assignment.desktop }!
        for bundle in assignment.apps {
            let matches = windows.filter { $0.bundle == bundle }
            if matches.isEmpty {
                let reason = running.contains { $0.bundleIdentifier == bundle } ? "no matching windows" : "not running"
                rows.append(["-", bundle, String(target.number), "skip: \(reason)"])
                absent += 1
            }
            for window in matches {
                let spaces = system.spaces(for: window.id)
                let status: String
                if !isMovable(spaces, on: desktops) {
                    let reason = spaces.isEmpty ? "no desktop" : spaces.count > 1 ? "multiple desktops" : "not a regular desktop"
                    status = "skip: \(reason)"
                    skipped += 1
                } else {
                    handled.insert(window.key)
                    if spaces == [target.id] {
                        status = "already placed"
                        already += 1
                    } else {
                        let current = desktops.first { $0.id == spaces[0] }!.number
                        status = "move from \(current)"
                        moves.append((window, target))
                    }
                }
                rows.append([String(window.id), window.app, String(target.number), status])
            }
        }
    }
    if verbose {
        if preview { print("Preview (no windows moved):") }
        printTable(headers: ["WINDOW ID", "APP", "DESKTOP", "ACTION"], rows: rows)
    } else if preview && !moves.isEmpty {
        print("Would move:")
        printAppMoves(moves)
    }
    let result = preview ? (moved: moves.count, failures: 0)
        : executeMoves(moves, system: system, desktops: desktops, verbose: verbose)
    var summary = ["\(result.moved) \(preview ? "would move" : "moved")"]
    if already > 0 { summary.append("\(already) already placed") }
    if skipped > 0 { summary.append("\(skipped) skipped") }
    if absent > 0 { summary.append("\(absent) \(absent == 1 ? "app" : "apps") without windows") }
    if result.failures > 0 { summary.append("\(result.failures) failed") }
    if verbose || result.moved > 0 { print() }
    print(summary.joined(separator: " · "))
    return (handled, result.failures)
}

func watchWindows(_ assignments: [Assignment], system: WindowSystem, verbose: Bool) throws {
    let lock = try WatcherLock()
    defer { withExtendedLifetime(lock) {} }
    setbuf(stdout, nil)
    var stopping = false
    let signals = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { stopping = true }
        source.resume()
        return source
    }
    defer { signals.forEach { $0.cancel() } }
    let result = try arrangeOnce(assignments, system: system, preview: false, verbose: verbose)
    var tracker = WindowTracker(handled: result.handled)
    let destinations = Dictionary(uniqueKeysWithValues: assignments.flatMap { assignment in
        assignment.apps.map { ($0, assignment.desktop) }
    })
    print("Watching new windows every second. Ctrl+C stops. Restart the watcher after editing the config.")
    var lastError: String?
    while !stopping {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        if stopping { break }
        autoreleasepool {
            do {
                let desktops = try system.desktops()
                try validateDestinations(assignments, desktops: desktops)
                let windows = system.windows().filter { destinations[$0.bundle] != nil }
                let activePIDs = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
                let candidates = tracker.candidates(visible: Set(windows.map(\.key)), activePIDs: activePIDs,
                                                    now: ProcessInfo.processInfo.systemUptime)
                var moves: [(Window, Desktop)] = []
                for window in windows where candidates.contains(window.key) {
                    if stopping { break }
                    guard window.eligibleSize, isMovable(system.spaces(for: window.id), on: desktops),
                          let target = desktops.first(where: { $0.number == destinations[window.bundle] }) else { continue }
                    // Attempt each window once; never fight a later manual move.
                    tracker.handled(window.key)
                    if system.spaces(for: window.id) != [target.id] { moves.append((window, target)) }
                }
                _ = executeMoves(moves, system: system, desktops: desktops, verbose: verbose, shouldStop: { stopping })
                lastError = nil
            } catch {
                let message = error.localizedDescription
                if message != lastError { report("Watcher paused: \(message)") }
                lastError = message
            }
        }
    }
    print("Stopped watching")
}
