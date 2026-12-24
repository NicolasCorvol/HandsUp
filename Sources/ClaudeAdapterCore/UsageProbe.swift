import Foundation
import HandsUpCore

/// Asks Claude Code for the plan limits, the way `/usage` shows them. No model is called, so it
/// costs nothing, and HandsUp never touches the account's credentials.
public final class UsageProbe: @unchecked Sendable {
    /// Where the question is asked from. Claude Code lists the asking process among its sessions,
    /// and this folder is how the adapter tells it apart from a real agent.
    public static let folder = StateDirectory.supportURL.appendingPathComponent("probe", isDirectory: true)

    private static let interval: TimeInterval = 120
    private let output = UsageDirectory()
    private let queue = DispatchQueue(label: "usage")
    private var schedule = Schedule(interval: UsageProbe.interval)

    public init() {}

    /// `running` is the executable of a session, for when `claude` is not installed on its own.
    public func refreshIfDue(working: Bool, running: () -> String?) {
        guard schedule.shouldAsk(working: working, now: Date()) else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let installed = [home + "/.local/bin/claude", home + "/.claude/local/claude",
                         "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        guard let claude = installed.first(where: FileManager.default.isExecutableFile) ?? running() else { return }
        queue.async { [output] in
            guard let text = Self.ask(claude) else { return }
            let limits = Self.parse(text)
            // Accounts billed by the token have no limits to show.
            if limits.isEmpty { return output.remove(source: ClaudeAdapter.source) }
            try? output.write(UsageReport(source: ClaudeAdapter.source, updated: Date().timeIntervalSince1970, limits: limits))
        }
    }

    /// The figures only move while an agent works: ask then, and once more when the work stops.
    struct Schedule {
        var interval: TimeInterval
        private var due = Date.distantPast
        private var wasWorking = false

        init(interval: TimeInterval) { self.interval = interval }

        mutating func shouldAsk(working: Bool, now: Date) -> Bool {
            let justStopped = wasWorking && !working
            wasWorking = working
            guard justStopped || (working && now >= due) else { return false }
            due = now + interval
            return true
        }
    }

    public func clear() { output.remove(source: ClaudeAdapter.source) }

    /// Lines such as "Current session: 21% used · 1h 43m of 5h · resets Dec 24 at 4:30am (Europe/Paris)".
    static func parse(_ text: String) -> [UsageLimit] {
        text.split(separator: "\n").compactMap { line in
            guard let match = line.firstMatch(of: #/^Current (.+?): (\d+)% used/#), let percent = Int(match.2) else { return nil }
            let resets = line.firstMatch(of: #/resets (.+?)(?: \([^)]*\))?$/#).map { String($0.1) }
            let name = match.1.prefix(1).uppercased() + match.1.dropFirst()
            return UsageLimit(name: name, percent: min(percent, 100), resets: resets)
        }
    }

    private static func ask(_ claude: String) -> String? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: claude)
        // Without the user's hooks, plugins and servers, and without saving a conversation.
        process.arguments = ["-p", "/usage", "--safe-mode", "--strict-mcp-config", "--no-session-persistence", "--no-chrome"]
        process.currentDirectoryURL = folder
        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let timeout = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: timeout)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
