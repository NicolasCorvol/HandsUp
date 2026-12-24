import Foundation
import HandsUpCore

/// How many tasks of a session were still running when its agent last finished answering. Claude
/// Code's Stop hook says so; the adapter reads it back. Only the number is kept.
public struct BackgroundTasks: Sendable {
    public static var defaultURL: URL {
        StateDirectory.supportURL.appendingPathComponent("background", isDirectory: true)
    }

    let url: URL

    public init(url: URL = BackgroundTasks.defaultURL) { self.url = url }

    private func file(_ session: String) -> URL {
        url.appendingPathComponent(StateDirectory.fileName(source: ClaudeAdapter.source, id: session))
    }

    /// The input of the Stop hook. Without the list, as with another version, nothing is known.
    public func record(_ input: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              object["hook_event_name"] as? String == "Stop",
              let session = object["session_id"] as? String else { return }
        let count = (object["background_tasks"] as? [Any])?.count ?? 0
        guard count > 0 else {
            try? FileManager.default.removeItem(at: file(session))
            return
        }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? Data(String(count).utf8).write(to: file(session), options: .atomic)
    }

    /// Nil when there is none. A number written before this process started is about tasks that
    /// ended with the previous one.
    func count(of session: String, startedAt: Date) -> Int? {
        let file = file(session)
        guard let written = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date,
              written >= startedAt,
              let text = try? String(contentsOf: file, encoding: .utf8), let count = Int(text), count > 0
        else { return nil }
        return count
    }
}
