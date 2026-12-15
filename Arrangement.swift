import Foundation
import TOMLDecoder

struct Assignment {
    let desktop: Int
    let apps: [String]
}

private struct Arrangement: Decodable {
    struct DesktopRule: Decodable {
        let apps: [String]
    }
    let desktop: [String: DesktopRule]
}

private struct ConfigError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func defaultConfigPath() -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] ?? ""
    let root = xdg.hasPrefix("/") ? xdg : "\(home)/.config"
    return "\(root)/spacesctl/config.toml"
}

func readArrangement(path: String) throws -> [Assignment] {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    let config = try TOMLDecoder().decode(Arrangement.self, from: text)
    guard !config.desktop.isEmpty else { throw ConfigError("No desktop sections found") }
    var assignments: [Assignment] = []
    var destinations: [String: Int] = [:]
    for (key, rule) in config.desktop {
        guard let number = Int(key), number > 0, key == String(number) else {
            throw ConfigError("Invalid desktop number: \(key)")
        }
        guard !rule.apps.isEmpty else { throw ConfigError("Desktop \(number) has an empty apps list") }
        for bundle in rule.apps {
            let parts = bundle.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count > 1, parts.allSatisfy({ !$0.isEmpty }),
                  bundle.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
                throw ConfigError("Use a bundle ID in desktop \(number), not '\(bundle)'")
            }
            if let previous = destinations[bundle] {
                throw ConfigError("Duplicate app '\(bundle)' in desktops \(previous) and \(number)")
            }
            destinations[bundle] = number
        }
        assignments.append(Assignment(desktop: number, apps: rule.apps))
    }
    return assignments.sorted { $0.desktop < $1.desktop }
}
