// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "HandsUp",
    platforms: [.macOS(.v14)],
    targets: [
        // The state format and character images. Knows nothing about any agent harness.
        .target(name: "HandsUpCore"),
        // Everything specific to Claude Code and VS Code.
        .target(name: "ClaudeAdapterCore", dependencies: ["HandsUpCore"]),
        .executableTarget(name: "handsup-claude-adapter", dependencies: ["ClaudeAdapterCore"]),
        .executableTarget(name: "handsup-approval-hook", dependencies: ["ClaudeAdapterCore"]),
        // The menu bar app. Must not depend on ClaudeAdapterCore.
        .executableTarget(name: "HandsUp", dependencies: ["HandsUpCore"]),
        .testTarget(name: "HandsUpTests", dependencies: ["HandsUp", "HandsUpCore", "ClaudeAdapterCore"]),
    ],
    swiftLanguageModes: [.v5]
)
