import AppKit
import SpaceBridge

struct Desktop {
    let number: Int
    let id: UInt64
    let display: Int
}

struct WindowKey: Hashable {
    let id: UInt32
    let pid: Int32
}

struct Window {
    let key: WindowKey
    let app: String
    let bundle: String
    let eligibleSize: Bool
    var id: UInt32 { key.id }
}

func isMovable(_ spaces: [UInt64], on desktops: [Desktop]) -> Bool {
    spaces.count == 1 && desktops.contains { $0.id == spaces[0] }
}

final class WindowSystem {
    private typealias Connection = @convention(c) () -> Int32
    private typealias DisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias WindowSpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private let handle: UnsafeMutableRawPointer
    private let connection: Int32
    private let displaySpaces: DisplaySpaces
    private let windowSpaces: WindowSpaces

    init() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW) else {
            throw CLIError("Cannot load SkyLight")
        }
        self.handle = handle
        func symbol<T>(_ name: String, _: T.Type) throws -> T {
            guard let address = dlsym(handle, name) else { throw CLIError("Missing macOS function: \(name)") }
            return unsafeBitCast(address, to: T.self)
        }
        connection = try symbol("SLSMainConnectionID", Connection.self)()
        displaySpaces = try symbol("SLSCopyManagedDisplaySpaces", DisplaySpaces.self)
        windowSpaces = try symbol("SLSCopySpacesForWindows", WindowSpaces.self)
    }

    deinit { dlclose(handle) }

    func spaces(for id: UInt32) -> [UInt64] {
        let value = windowSpaces(connection, 7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue()
        return (value as? [NSNumber] ?? []).map { $0.uint64Value }
    }

    func desktops() throws -> [Desktop] {
        let displays = displaySpaces(connection)?.takeRetainedValue() as? [[String: Any]] ?? []
        var result: [Desktop] = []
        for (displayIndex, display) in displays.enumerated() {
            for space in display["Spaces"] as? [[String: Any]] ?? [] {
                if (space["type"] as? NSNumber)?.intValue == 0,
                   let id = (space["ManagedSpaceID"] as? NSNumber)?.uint64Value {
                    result.append(Desktop(number: result.count + 1, id: id, display: displayIndex + 1))
                }
            }
        }
        guard !result.isEmpty else { throw CLIError("No Mission Control desktops found") }
        return result
    }

    func windows() -> [Window] {
        let owners = Dictionary(uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map {
            ($0.processIdentifier, $0)
        })
        let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return info.compactMap { item in
            guard (item[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let id = (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let owner = owners[pid], let name = owner.localizedName,
                  let bounds = item[kCGWindowBounds as String] as? [String: NSNumber] else { return nil }
            return Window(
                key: WindowKey(id: id, pid: pid), app: name, bundle: owner.bundleIdentifier ?? "",
                eligibleSize: (bounds["Width"]?.doubleValue ?? 0) > 100
                    && (bounds["Height"]?.doubleValue ?? 0) > 100
            )
        }
    }

    func move(_ window: Window, to target: Desktop, on desktops: [Desktop], verbose: Bool = true) -> String? {
        let before = spaces(for: window.id)
        guard isMovable(before, on: desktops) else { return "Window must be on one regular desktop" }
        if before == [target.id] { return nil }
        if verbose { print("Moving \(window.app) window \(window.id) → Desktop \(target.number)") }
        guard moveDesktopWindow(window.id, target.id) else { return "Window-move operation unavailable" }
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            if spaces(for: window.id) == [target.id] {
                if verbose { print("Verified: window \(window.id) is on Desktop \(target.number)") }
                return nil
            }
        }
        return verbose ? "Move not verified; current Spaces: \(spaces(for: window.id))" : "Move could not be verified"
    }
}
