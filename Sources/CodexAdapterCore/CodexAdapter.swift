import EditorSupport
import Foundation
import HandsUpCore

/// Turns the session logs of Codex in VS Code into HandsUp state files. Read-only towards Codex.
/// Only the type and date of each event are used, plus the generated name of the conversation.
public final class CodexAdapter {
    public static let source = "codex"
    /// Codex does not say which conversations are open, so a finished one leaves after this long.
    static let keepDone: Double = 2 * 3600
    /// A task that has written nothing for this long is taken for lost.
    static let keepSilent: Double = 3600

    /// A running `codex app-server`: one per VS Code window.
    struct Server {
        var pid: Int32 = 0
        var started: Double
        var app: String?
        /// The number of its VS Code window.
        var window: Int?
    }

    /// What is known of one rollout file, read as it grows.
    private struct Conversation {
        var offset: UInt64 = 0
        var rest = Data()
        var ignored = false
        var id: String?
        var cwd: String?
        var state: AgentStatus?
        var since: Double = 0
        var modified: Double = 0
    }

    private let home: URL
    private let output: StateDirectory
    private let servers: () -> [Server]
    private let windowsFor: (Editor) -> EditorWindows
    private let now: () -> Date
    private let holder: (String) -> Int32?
    /// The answers of `holder`, forgotten each time the servers are looked for.
    private var holders: [String: Int32?] = [:]
    private var running: [Server] = []
    private var serversChecked = 0.0
    private var filesChecked = 0.0
    private var conversations: [URL: Conversation] = [:]
    private var names: [String: String] = [:]
    private var namesModified: Date?
    private var written: [String: AgentRecord] = [:]

    public convenience init() {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let finder = ServerFinder()
        self.init(home: home, output: StateDirectory(), servers: finder.find)
    }

    init(home: URL, output: StateDirectory, servers: @escaping () -> [Server],
         windowsFor: @escaping (Editor) -> EditorWindows = { EditorWindows(editor: $0) },
         now: @escaping () -> Date = Date.init, holder: ((String) -> Int32?)? = nil) {
        self.holder = holder ?? CodexLogs(home: home).holder
        self.home = home
        self.output = output
        self.servers = servers
        self.windowsFor = windowsFor
        self.now = now
    }

    /// Removes every file of this source, including ones left by a previous crash.
    public func clear() {
        for file in output.files(source: Self.source) { try? FileManager.default.removeItem(at: file) }
        written = [:]
    }

    public func refresh() {
        let time = now().timeIntervalSince1970
        if abs(time - serversChecked) >= 2 {
            running = servers()
            serversChecked = time
            holders = [:]
        }
        var current: [String: AgentRecord] = [:]
        if !running.isEmpty {
            if abs(time - filesChecked) >= 5 {
                findFiles(since: time - Self.keepDone)
                filesChecked = time
            }
            readNames()
            for file in Array(conversations.keys) {
                read(file)
                guard let record = record(for: conversations[file], at: time) else { continue }
                current[record.id] = record
            }
        }
        for (id, record) in current where written[id] != record {
            do { try output.write(record) } catch { current[id] = nil }
        }
        for id in written.keys where current[id] == nil { output.remove(source: Self.source, id: id) }
        written = current
    }

    /// A conversation resumed days later is still written in the folder of its first day, so every
    /// folder is looked at.
    private func findFiles(since: Double) {
        let folder = home.appendingPathComponent("sessions")
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        var recent: [URL: Conversation] = [:]
        for case let file as URL in all where file.pathExtension == "jsonl" {
            guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  date.timeIntervalSince1970 >= since else { continue }
            recent[file] = conversations[file] ?? Conversation()
        }
        conversations = recent
    }

    private func read(_ file: URL) {
        guard var conversation = conversations[file], !conversation.ignored,
              let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = attributes[.size] as? UInt64 else { return }
        conversation.modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        if size < conversation.offset { conversation = Conversation(modified: conversation.modified) }
        if size > conversation.offset, let handle = try? FileHandle(forReadingFrom: file) {
            defer { try? handle.close() }
            try? handle.seek(toOffset: conversation.offset)
            if let added = try? handle.readToEnd() {
                conversation.offset += UInt64(added.count)
                conversation.rest.append(added)
                var start = conversation.rest.startIndex
                while let end = conversation.rest[start...].firstIndex(of: 0x0A) {
                    apply(conversation.rest[start..<end], to: &conversation)
                    start = end + 1
                }
                conversation.rest = Data(conversation.rest[start...])
            }
        }
        conversations[file] = conversation
    }

    private func apply(_ line: Data, to conversation: inout Conversation) {
        // Most lines are messages and tool output; they are not even decoded.
        let head = line.prefix(200)
        guard head.range(of: Data(#""event_msg""#.utf8)) != nil || head.range(of: Data(#""session_meta""#.utf8)) != nil,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return }
        if object["type"] as? String == "session_meta" {
            // A forked conversation repeats the description of the one it comes from.
            guard conversation.id == nil else { return }
            let thread = payload["thread_source"] as? String ?? "user"
            guard payload["originator"] as? String == "codex_vscode", thread == "user" else {
                conversation.ignored = true
                return
            }
            conversation.id = payload["id"] as? String
            conversation.cwd = payload["cwd"] as? String
        } else if object["type"] as? String == "event_msg" {
            let state: AgentStatus
            switch payload["type"] as? String {
            case "task_started": state = .working
            case "task_complete", "turn_aborted": state = .done
            default: return
            }
            conversation.state = state
            conversation.since = ((object["timestamp"] as? String).flatMap(Self.time) ?? conversation.modified).rounded(.down)
        }
    }

    static func time(_ text: String) -> Double? {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? format.parse(text))?.timeIntervalSince1970
    }

    private func readNames() {
        let file = home.appendingPathComponent("session_index.jsonl")
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        guard modified != namesModified, let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        namesModified = modified
        for line in text.split(separator: "\n") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = object["id"] as? String, let name = object["thread_name"] as? String else { continue }
            names[id] = name // The last line wins.
        }
    }

    private func record(for conversation: Conversation?, at time: Double) -> AgentRecord? {
        guard let conversation, !conversation.ignored, let id = conversation.id, let state = conversation.state
        else { return nil }
        switch state {
        case .working:
            // Started by a Codex that is still there, and not silent for too long.
            guard running.contains(where: { $0.started <= conversation.since + 1 }),
                  time - conversation.modified < Self.keepSilent else { return nil }
        default:
            guard time - conversation.since < Self.keepDone else { return nil }
        }
        let open = openSteps(id: id, cwd: conversation.cwd)
        let folderName = conversation.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        // The folder open in the editor, when there is one, rather than a subfolder of it.
        let project = open?.first?.path.flatMap { $0.hasSuffix(".code-workspace") ? nil : $0 } ?? conversation.cwd
        return AgentRecord(source: Self.source, id: id,
                           title: names[id].flatMap { $0.isEmpty ? nil : String($0.prefix(200)) } ?? folderName ?? "Codex",
                           folder: project, state: state, since: conversation.since,
                           // No process of its own: all the conversations of a window share one.
                           pid: nil, open: open)
    }

    private func openSteps(id: String, cwd: String?) -> [OpenStep]? {
        let held = holders[id] ?? holder(id)
        holders[id] = .some(held)
        let server = running.first { $0.pid == held }
        let apps = server.map { [$0.app].compactMap { $0 } } ?? running.compactMap(\.app)
        let editors = Editor.known.filter { apps.contains($0.bundleID) }
        // When the logs do not say which window holds it: the editor that has its folder open.
        let holding = editors.lazy.compactMap { editor in
            cwd.flatMap { self.windowsFor(editor).openPath(containing: $0) }.map { (editor, $0) }
        }.first
        guard let editor = holding?.0 ?? editors.first else { return apps.first.map { [OpenStep(app: $0)] } }
        let window = server?.window.map { "?windowId=\($0)" } ?? ""
        return [OpenStep(app: editor.bundleID, path: holding?.1),
                OpenStep(url: "\(editor.scheme)://openai.chatgpt/local/\(id)\(window)")]
    }
}

/// Finds the Codex programs that VS Code extensions are running.
private final class ServerFinder {
    private let processes = ProcessInspector()
    private var known: [Int32: CodexAdapter.Server?] = [:]

    func find() -> [CodexAdapter.Server] {
        var seen: [Int32: CodexAdapter.Server?] = [:]
        for pid in processes.all() where pid > 1 {
            // A window's log may not be open yet when its Codex starts, so a missing number is asked again.
            if let cached = known[pid], cached == nil || cached?.window != nil {
                seen[pid] = cached
                continue
            }
            guard let path = processes.path(pid) else { continue }
            var server: CodexAdapter.Server?
            if path.hasSuffix("/codex"), path.contains("/extensions/openai.chatgpt-"), let started = ProcessProbe.started(pid) {
                server = CodexAdapter.Server(pid: pid, started: started, app: processes.owningApp(of: pid),
                                             window: processes.parent(of: pid).flatMap(processes.windowNumber))
            }
            seen[pid] = .some(server)
        }
        known = seen
        return seen.values.compactMap { $0 }
    }
}
