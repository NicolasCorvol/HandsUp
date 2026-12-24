// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "HandsUp",
    platforms: [.macOS(.v14)],
    targets: [
        // The state format and character images. Knows nothing about any agent harness.
        .target(name: "HandsUpCore"),
        // Questions about VS Code and running processes, for the adapters.
        .target(name: "EditorSupport"),
        // Everything specific to Claude Code.
        .target(name: "ClaudeAdapterCore", dependencies: ["HandsUpCore", "EditorSupport"]),
        // Everything specific to Codex.
        .target(name: "CodexAdapterCore", dependencies: ["HandsUpCore", "EditorSupport"]),
        .executableTarget(name: "handsup-adapter", dependencies: ["ClaudeAdapterCore", "CodexAdapterCore"]),
        .executableTarget(name: "handsup-approval-hook", dependencies: ["ClaudeAdapterCore"]),
        // The menu bar app. Must not depend on ClaudeAdapterCore.
        .executableTarget(name: "HandsUp", dependencies: ["HandsUpCore"]),
        .testTarget(name: "HandsUpTests", dependencies: ["HandsUp", "HandsUpCore", "EditorSupport", "ClaudeAdapterCore", "CodexAdapterCore"]),
    ],
    swiftLanguageModes: [.v5]
)
