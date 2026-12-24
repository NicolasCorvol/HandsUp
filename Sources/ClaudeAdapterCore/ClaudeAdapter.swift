import EditorSupport
import Foundation
import HandsUpCore

/// Turns Claude Code's own list of running sessions into HandsUp state files. Read-only towards
/// Claude Code: it installs nothing and never talks to a session.
public final class ClaudeAdapter {
    public static let source = "claude-code"

    private let sessionsURL: URL
    private let output: StateDirectory
    private let tasks: BackgroundTasks
    private let processes = ProcessInspector()
    private let windowsFor: (Editor) -> EditorWindows
    private var hosts: [Int32: Host] = [:]
    private var written: [String: AgentRecord] = [:]

    struct Host {
        var app: String?
        var window: Int?
        var tty: String?
    }

    public convenience init() {
        let root = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        self.init(sessionsURL: root.appendingPathComponent("sessions"), output: StateDirectory())
    }

    init(sessionsURL: URL, output: StateDirectory, tasks: BackgroundTasks = BackgroundTasks(),
         windowsFor: @escaping (Editor) -> EditorWindows = { EditorWindows(editor: $0) }) {
        self.sessionsURL = sessionsURL
        self.output = output
        self.tasks = tasks
        self.windowsFor = windowsFor
    }

    public func start() throws {
        try output.create()
        clear()
    }

    /// Removes every file of this source, including ones left by a previous crash.
    public func clear() {
        for file in output.files(source: Self.source) { try? FileManager.default.removeItem(at: file) }
        written = [:]
    }

    public func refresh() {
        var current: [String: AgentRecord] = [:]
        var pids: Set<Int32> = []
        for session in sessions() {
            pids.insert(session.pid)
            let record = record(for: session)
            // The same conversation can be running twice; keep the one that changed last.
            if let other = current[record.id], other.since >= record.since { continue }
            current[record.id] = record
        }
        for (id, record) in current where written[id] != record {
            do { try output.write(record) } catch { current[id] = nil }
        }
        for id in written.keys where current[id] == nil { output.remove(source: Self.source, id: id) }
        written = current
        hosts = hosts.filter { pids.contains($0.key) }
    }

    public var isWorking: Bool { written.values.contains(where: \.isActive) }

    /// The `claude` program behind one of the running sessions.
    public func runningExecutable() -> String? {
        sessions().lazy.compactMap { self.processes.path($0.pid) }.first { $0.hasSuffix("/claude") }
    }

    private func sessions() -> [ClaudeSession] {
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsURL, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let session = try? JSONDecoder().decode(ClaudeSession.self, from: data),
                  session.kind == nil || session.kind == "interactive",
                  session.cwd != UsageProbe.folder.path,
                  ProcessProbe.isAlive(session.pid) else { return nil }
            return session
        }
    }

    private func record(for session: ClaudeSession) -> AgentRecord {
        let changed = session.statusUpdatedAt ?? session.startedAt ?? 0
        let folderName = session.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        let open = openSteps(for: session, host: host(of: session))
        // The folder open in the editor, when there is one, rather than a subfolder of it.
        let project = open?.first?.path.flatMap { $0.hasSuffix(".code-workspace") ? nil : $0 } ?? session.cwd
        var state = session.agentStatus
        // While a background subagent runs, Claude Code stays busy although its agent has answered:
        // only a report written during this busy period says so.
        let from = state == .working ? changed : session.startedAt ?? 0
        let report = state == .working || state == .done
            ? tasks.report(of: session.sessionId, since: Date(timeIntervalSince1970: from / 1000)) : nil
        var since = changed
        var busy: Bool?
        if state == .working, let report {
            state = .done
            since = report.date.timeIntervalSince1970 * 1000
            busy = true
        }
        return AgentRecord(source: Self.source, id: session.sessionId,
                           title: session.name.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) } ?? folderName ?? "Claude Code",
                           folder: project, state: state,
                           since: (since / 1000).rounded(), pid: session.pid, open: open,
                           background: report?.count, backgroundAgents: report?.agents, busy: busy)
    }

    func openSteps(for session: ClaudeSession, host: Host) -> [OpenStep]? {
        guard let app = host.app else { return nil }
        guard let editor = Editor.known.first(where: { $0.bundleID == app }) else {
            return [OpenStep(app: app, tty: OpenStepValidator.tabApps.contains(app) ? host.tty : nil)]
        }
        // The link alone selects the conversation but leaves its window in the background, so the
        // window is brought forward first.
        let path = session.cwd.flatMap { windowsFor(editor).openPath(containing: $0) }
        // In VS Code's own terminal, the link would open the conversation a second time.
        guard session.entrypoint == "claude-vscode" else { return [OpenStep(app: app, path: path)] }
        return [OpenStep(app: app, path: path),
                OpenStep(url: Self.link(scheme: editor.scheme, session: session.sessionId, window: host.window))]
    }

    static func link(scheme: String, session: String, window: Int?) -> String {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "anthropic.claude-code"
        parts.path = "/open"
        parts.queryItems = [URLQueryItem(name: "session", value: session)]
        if let window { parts.queryItems?.append(URLQueryItem(name: "windowId", value: String(window))) }
        return parts.string ?? ""
    }

    private func host(of session: ClaudeSession) -> Host {
        if let known = hosts[session.pid], known.window != nil || session.entrypoint != "claude-vscode" { return known }
        let parent = processes.parent(of: session.pid)
        let host = Host(app: parent.flatMap(processes.owningApp),
                        window: session.entrypoint == "claude-vscode" ? parent.flatMap(processes.windowNumber) : nil,
                        tty: processes.tty(of: session.pid))
        hosts[session.pid] = host
        return host
    }
}
