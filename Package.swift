// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "HandsUp",
    platforms: [.macOS(.v14)],
    targets: [
        // The state format and character images. Knows nothing about any agent harness.
        .target(name: "HandsUpCore"),
        // Questions about VS Code and running processes, for the adapter.
        .target(name: "EditorSupport"),
        // Everything specific to Claude Code.
        .target(name: "ClaudeAdapterCore", dependencies: ["HandsUpCore", "EditorSupport"]),
        .executableTarget(name: "handsup-adapter", dependencies: ["ClaudeAdapterCore"]),
        .executableTarget(name: "handsup-approval-hook", dependencies: ["ClaudeAdapterCore"]),
        .executableTarget(name: "handsup-stop-hook", dependencies: ["ClaudeAdapterCore"]),
        // The menu bar app. Must not depend on ClaudeAdapterCore.
        .executableTarget(name: "HandsUp", dependencies: ["HandsUpCore"]),
        .testTarget(name: "HandsUpTests", dependencies: ["HandsUp", "HandsUpCore", "EditorSupport", "ClaudeAdapterCore"]),
    ],
    swiftLanguageModes: [.v5]
)
