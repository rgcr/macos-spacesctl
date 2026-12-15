import Foundation
import Darwin

private let watcherLabel = "io.github.rgcr.spacesctl.watch"
private var watcherTarget: String { "gui/\(getuid())/\(watcherLabel)" }
private var watcherLog: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/spacesctl.log")
}

private func launchctl(_ arguments: [String]) throws -> (code: Int32, output: String) {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

private struct BackgroundState {
    let loaded: Bool
    let pid: Int?
    let lastExit: String?
}

private func backgroundState() throws -> BackgroundState {
    let result = try launchctl(["print", watcherTarget])
    if result.code == 113 { return BackgroundState(loaded: false, pid: nil, lastExit: nil) }
    guard result.code == 0 else { throw CLIError("Cannot query watcher: \(result.output)") }
    // launchctl print is diagnostic text; missing fields mean unknown, never success.
    func field(_ name: String) -> String? {
        result.output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("\(name) = ") }
            .map { String($0.dropFirst(name.count + 3)) }
    }
    return BackgroundState(loaded: true, pid: field("pid").flatMap(Int.init), lastExit: field("last exit code"))
}

func showBackgroundStatus() throws {
    let state = try backgroundState()
    if let pid = state.pid {
        print("Background watcher running (PID \(pid))")
    } else if state.loaded {
        print("Background watcher is loaded but not running (last exit: \(state.lastExit ?? "unknown"))")
        print("Run arrange --stop before starting it again.")
    } else {
        print("Background watcher is not running")
    }
    if state.loaded { print("Log: \(watcherLog.path)") }
}

func stopBackground() throws {
    let state = try backgroundState()
    guard state.loaded else {
        print("Background watcher is not running")
        return
    }
    let result = try launchctl(["bootout", watcherTarget])
    guard result.code == 0 || result.code == 113 else {
        throw CLIError("Cannot stop watcher: \(result.output)")
    }
    let deadline = Date().addingTimeInterval(8)
    while Date() < deadline {
        let processAlive = state.pid.map { kill(Int32($0), 0) == 0 } ?? false
        if !(try backgroundState().loaded) && !processAlive {
            print("Background watcher stopped")
            return
        }
        Thread.sleep(forTimeInterval: 0.1)
    }
    throw CLIError("Watcher is still stopping; check arrange --status")
}

func startBackground(configPath: String, verbose: Bool) throws {
    let state = try backgroundState()
    if state.loaded {
        guard state.pid != nil else {
            throw CLIError("Background watcher is loaded but not running. Run arrange --stop, then start it again. Log: \(watcherLog.path)")
        }
        try showBackgroundStatus()
        print("Use arrange --stop before changing the watcher config.")
        return
    }
    // Check foreground watchers too. The child acquires its own lock after launch.
    do {
        let lock = try WatcherLock()
        withExtendedLifetime(lock) {}
    }
    let executable = Bundle.main.executableURL?.resolvingSymlinksInPath()
    guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else {
        throw CLIError("Cannot locate the spacesctl executable")
    }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spacesctl-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                           attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: watcherLog.deletingLastPathComponent(), withIntermediateDirectories: true)
    let plist: [String: Any] = [
        "Label": watcherLabel,
        "ProgramArguments": [executable.path, "arrange", "--watch", "--config", configPath] + (verbose ? ["--verbose"] : []),
        "WorkingDirectory": FileManager.default.homeDirectoryForCurrentUser.path,
        "RunAtLoad": true,
        "StandardOutPath": watcherLog.path,
        "StandardErrorPath": watcherLog.path,
    ]
    let path = directory.appendingPathComponent("watcher.plist")
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: path)
    let result = try launchctl(["bootstrap", "gui/\(getuid())", path.path])
    guard result.code == 0 else {
        throw CLIError("Cannot start watcher: \(result.output)Use arrange --status to check for an existing watcher.")
    }
    // The temporary plist is never installed in LaunchAgents, so login won't restart it.
    Thread.sleep(forTimeInterval: 0.5)
    if let pid = try backgroundState().pid {
        print("Background watcher started (PID \(pid)); stops at logout")
        print("Log: \(watcherLog.path)")
    } else {
        _ = try? launchctl(["bootout", watcherTarget])
        throw CLIError("Watcher did not stay running; check \(watcherLog.path)")
    }
}
