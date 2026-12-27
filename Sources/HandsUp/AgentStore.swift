import AppKit
import HandsUpCore

/// The agents of one project folder.
struct AgentGroup: Identifiable {
    var folder: String?
    var agents: [AgentRecord]

    var id: String { folder ?? "" }
    var name: String { folder.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Other" }
}

/// The list of agents, read from the state folder twice a second.
final class AgentStore: ObservableObject {
    @Published private(set) var agents: [AgentRecord] = []
    @Published private(set) var limits: [UsageLimit] = []
    /// Branch of each project folder that is a git repository.
    @Published private(set) var branches: [String: String] = [:]
    private(set) var overdue: Set<String> = []
    @Published private(set) var approvals = Approvals()
    var onChange: () -> Void = {}
    /// Agents that must not be counted for reminders, because they are snoozed.
    var silenced: (AgentRecord) -> Bool = { _ in false }

    var groups: [AgentGroup] {
        Dictionary(grouping: agents, by: \.folder).map { AgentGroup(folder: $0.key, agents: $0.value) }
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    private let directory = StateDirectory()
    private let usage = UsageDirectory()
    private let server = ApprovalServer()
    private var timer: Timer?

    func start() {
        try? directory.create()
        server.received = { [weak self] connection, request in
            self?.approvals.add(PendingApproval(id: connection, request: request, received: Date()))
            self?.onChange()
        }
        server.closed = { [weak self] connection in
            guard let self, approvals.pending.contains(where: { $0.id == connection }) else { return }
            approvals.remove(connection)
            onChange()
        }
        server.start()
        refresh()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Lets the app ask for an immediate refresh after a snooze starts or ends.
    func refreshNow() { refresh() }

    private func refresh() {
        // A fixed order, so rows do not move under the mouse.
        let latest = directory.load().sorted { $0.key < $1.key }
        let used = usage.load().flatMap(\.limits)
        let checkedOut = Dictionary(Set(latest.compactMap(\.folder)).compactMap { folder in gitBranch(of: folder).map { (folder, $0) } },
                                    uniquingKeysWith: { first, _ in first })
        let late = reminders(latest.filter { !silenced($0) }, now: Date())
        var asked = approvals
        let dropped = asked.update(latest, now: Date())
        guard latest != agents || used != limits || checkedOut != branches || late != overdue || asked != approvals else { return }
        approvals = asked
        dropped.forEach(server.release)
        agents = latest
        limits = used
        branches = checkedOut
        overdue = late
        onChange()
    }

    func answer(_ approval: PendingApproval, _ decision: ApprovalDecision) {
        server.answer(approval.id, decision)
        approvals.remove(approval.id)
        onChange()
    }

    /// Stops the agent's process, after asking when that would interrupt something. Its row goes away
    /// with the process.
    func end(_ agent: AgentRecord) {
        // Noted before the question: the process may leave while it is on screen.
        guard let started = agent.pid.flatMap(ProcessProbe.started) else { return }
        if agent.isAwaitingTasks || (agent.state != .done && agent.state != .idle) {
            let alert = NSAlert()
            alert.messageText = "End this session?"
            alert.informativeText = "“\(agent.title)” has not finished. What it is doing will be interrupted."
            alert.addButton(withTitle: "End Session")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        Self.stop(agent, started: started)
    }

    /// First an interrupt, on which Claude Code leaves without error, so that the editor reports
    /// none; then, if the process is still there, a request to terminate. Never a group of
    /// processes, nor the app itself.
    static func stop(_ agent: AgentRecord, started: Double? = nil, patience: TimeInterval = 3) {
        guard let pid = agent.pid, pid > 1, pid != getpid(),
              let born = started ?? ProcessProbe.started(pid), ProcessProbe.started(pid) == born else { return }
        kill(pid, SIGINT)
        DispatchQueue.global().asyncAfter(deadline: .now() + patience) {
            if ProcessProbe.started(pid) == born { kill(pid, SIGTERM) }
        }
    }

    func open(_ agent: AgentRecord) {
        run((agent.open ?? []).compactMap(OpenStepValidator.action))
    }

    /// One step after the other: the window must be in front before the link is opened.
    private func run(_ actions: [OpenStepValidator.Action]) {
        guard let action = actions.first else { return }
        let next: (NSRunningApplication?, Error?) -> Void = { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.run(Array(actions.dropFirst())) }
        }
        let workspace = NSWorkspace.shared
        let options = NSWorkspace.OpenConfiguration()
        switch action {
        case .activate(let app):
            guard let url = workspace.urlForApplication(withBundleIdentifier: app) else { return next(nil, nil) }
            workspace.openApplication(at: url, configuration: options, completionHandler: next)
        case .openPath(let path, let app):
            guard let url = workspace.urlForApplication(withBundleIdentifier: app) else { return next(nil, nil) }
            workspace.open([path], withApplicationAt: url, configuration: options, completionHandler: next)
        case .selectTab(let tty, let app):
            // Whatever comes of it, the terminal itself is brought forward.
            TerminalTabs.select(tty: tty, app: app) { [weak self] in
                self?.run([.activate(app: app)] + actions.dropFirst())
            }
        case .openURL(let url):
            workspace.open(url, configuration: options, completionHandler: next)
        }
    }
}
