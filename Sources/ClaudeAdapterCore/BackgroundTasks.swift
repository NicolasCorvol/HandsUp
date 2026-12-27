import Foundation
import HandsUpCore

/// How many tasks of a session were still running when its agent last finished answering. Claude
/// Code's Stop hook says so, and UserPromptSubmit that the agent has started again, also when a task
/// wakes it. The adapter reads it back. Only two numbers are kept: all tasks, and the agents among them.
public struct BackgroundTasks: Sendable {
    /// Stop reports are snapshots. Claude Code does not always send a hook when a background task
    /// disappears, so an old snapshot must not keep showing a task indefinitely.
    static let reportLifetime: TimeInterval = 30 * 60
    public static var defaultURL: URL {
        StateDirectory.supportURL.appendingPathComponent("background", isDirectory: true)
    }

    /// The types of task that are an agent at work, which will come back with a result.
    static let agentTypes: Set<String> = ["subagent", "workflow", "teammate", "cloud session"]

    let url: URL

    public init(url: URL = BackgroundTasks.defaultURL) { self.url = url }

    private func file(_ session: String) -> URL {
        url.appendingPathComponent(StateDirectory.fileName(source: ClaudeAdapter.source, id: session))
    }

    /// The input of either hook. Without the list, as with another version, nothing is known.
    public func record(_ input: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              let event = object["hook_event_name"] as? String, event == "Stop" || event == "UserPromptSubmit",
              let session = object["session_id"] as? String else { return }
        let tasks = event == "Stop" ? object["background_tasks"] as? [Any] ?? [] : []
        guard !tasks.isEmpty else {
            try? FileManager.default.removeItem(at: file(session))
            return
        }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let agents = tasks.filter { Self.agentTypes.contains(($0 as? [String: Any])?["type"] as? String ?? "") }.count
        try? Data("\(tasks.count) \(agents)".utf8).write(to: file(session), options: .atomic)
    }

    /// Nil when there is none. A number written before `since` is about an earlier process, or an
    /// earlier turn.
    func report(of session: String, since: Date, now: Date = Date()) -> (count: Int, agents: Int, date: Date)? {
        let file = file(session)
        guard let written = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date,
              written >= since, now.timeIntervalSince(written) < Self.reportLifetime,
              let text = try? String(contentsOf: file, encoding: .utf8)
        else { return nil }
        let numbers = text.split(separator: " ").compactMap { Int($0) }
        guard let count = numbers.first, count > 0 else { return nil }
        return (count, numbers.count > 1 ? numbers[1] : 0, written)
    }
}
