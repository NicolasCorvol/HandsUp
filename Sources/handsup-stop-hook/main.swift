import ClaudeAdapterCore
import Foundation

// Run by Claude Code each time an agent finishes answering. Prints nothing and always succeeds.
BackgroundTasks().record(FileHandle.standardInput.readDataToEndOfFile())
