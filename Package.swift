// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "macos-spacesctl",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "spacesctl", targets: ["spacesctl"])],
    dependencies: [
        .package(url: "https://github.com/dduan/TOMLDecoder.git", exact: "0.4.5"),
    ],
    targets: [
        .target(
            name: "SpaceBridge", path: "bridge", publicHeadersPath: ".",
            cSettings: [.unsafeFlags(["-fobjc-arc"])]
        ),
        .executableTarget(
            name: "spacesctl",
            dependencies: ["SpaceBridge", "TOMLDecoder"],
            path: ".",
            exclude: ["bridge", "build", "Makefile", "README.md", "AGENTS.md", "LICENSE", "config.example.toml"],
            sources: ["main.swift", "Arrangement.swift", "WindowSystem.swift", "Watcher.swift", "Background.swift"],
            linkerSettings: [.linkedFramework("AppKit")]
        ),
    ]
)
