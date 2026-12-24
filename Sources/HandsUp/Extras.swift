import Foundation
import HandsUpCore

/// Keeps the Mac from going to sleep on its own while an agent works. Closing the lid still does.
final class KeepAwake {
    private var activity: NSObjectProtocol?

    func set(_ active: Bool) {
        if active, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "An agent is working")
        } else if !active, let current = activity {
            ProcessInfo.processInfo.endActivity(current)
            activity = nil
        }
    }
}

/// One entry for each agent that has been waiting for you too long, and a new one every time the
/// delay passes again. A new entry is what brings the window back.
func reminders(_ agents: [AgentRecord], now: Date, every delay: TimeInterval = 5 * 60) -> Set<String> {
    Set(agents.filter { $0.state.needsYou && $0.since > 0 }.compactMap { agent in
        let times = Int((now.timeIntervalSince1970 - agent.since) / delay)
        return times < 1 ? nil : "\(agent.key) \(agent.since) again \(times)"
    })
}

/// The branch checked out in a folder, or the start of the commit when detached. Reads .git only.
func gitBranch(of folder: String) -> String? {
    var directory = URL(fileURLWithPath: folder)
    while directory.path != "/" {
        let dotGit = directory.appendingPathComponent(".git")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) else {
            directory.deleteLastPathComponent()
            continue
        }
        var head = dotGit.appendingPathComponent("HEAD")
        // In a worktree, .git is a file that says where the real folder is.
        if !isDirectory.boolValue {
            guard let link = try? String(contentsOf: dotGit, encoding: .utf8), link.hasPrefix("gitdir: ") else { return nil }
            let path = link.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
            head = URL(fileURLWithPath: path, relativeTo: directory).appendingPathComponent("HEAD")
        }
        guard let text = try? String(contentsOf: head, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text.hasPrefix("ref: refs/heads/") ? String(text.dropFirst(16)) : String(text.prefix(7))
    }
    return nil
}
