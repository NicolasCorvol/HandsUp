import ClaudeAdapterCore
import Foundation

// Run by Claude Code when it asks for a permission. Always succeeds: with no output, Claude Code's
// own dialog is the only one.
guard let own = Bundle.main.executableURL?.resolvingSymlinksInPath() else { exit(0) }
let app = own.deletingLastPathComponent().appendingPathComponent("HandsUp").path
if let output = ApprovalHook.answer(to: FileHandle.standardInput.readDataToEndOfFile(), app: app) {
    print(output)
}
