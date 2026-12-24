import Foundation
import SQLite3
import SwiftUI
import Testing
@testable import ClaudeAdapterCore
@testable import CodexAdapterCore
@testable import EditorSupport
@testable import HandsUp
@testable import HandsUpCore

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("handsup-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func session(_ json: String) throws -> ClaudeSession {
    try JSONDecoder().decode(ClaudeSession.self, from: Data(json.utf8))
}

@Test(arguments: [
    (#""status":"busy""#, AgentStatus.working),
    (#""status":"waiting","waitingFor":"permission prompt""#, .needsApproval),
    (#""status":"waiting","waitingFor":"input needed""#, .asking),
    (#""status":"idle","promptedAt":1"#, .done),
    (#""status":"idle""#, .idle),
    (#""status":"something new""#, .unknown),
])
func mapsClaudeStatus(fields: String, expected: AgentStatus) throws {
    #expect(try session(#"{"pid":1,"sessionId":"a",\#(fields)}"#).agentStatus == expected)
}

@Test func adapterWritesAndRemovesStateFiles() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let output = StateDirectory(url: root.appendingPathComponent("agents"))
    let file = root.appendingPathComponent("1.json")
    try Data(#"{"pid":\#(getpid()),"sessionId":"abc","cwd":"/tmp/demo","status":"busy","statusUpdatedAt":5000}"#.utf8).write(to: file)

    let adapter = ClaudeAdapter(sessionsURL: root, output: output)
    try adapter.start()
    adapter.refresh()
    let record = try #require(output.load().first)
    #expect(record.key == "claude-code/abc" && record.title == "demo" && record.state == .working && record.since == 5)

    try FileManager.default.removeItem(at: file)
    adapter.refresh()
    #expect(output.files().isEmpty)
}

@Test func stateFolderSkipsBadFilesAndDeadProcesses() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = StateDirectory(url: root)
    try directory.write(AgentRecord(source: "other", id: "../x", title: "t", folder: nil, state: .done, since: 0, pid: 42, open: nil))
    try Data("{".utf8).write(to: root.appendingPathComponent("broken.json"))
    #expect(directory.load(isAlive: { _ in true }).count == 1)
    #expect(directory.load(isAlive: { _ in false }).isEmpty)
}

@Test func findsTheOpenWindowHoldingAFolder() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let workspace = root.appendingPathComponent("w.code-workspace")
    try Data(#"{ /* comment */ "folders": [{"path": "/multi/one"}, {"path": "/multi/two"},] }"#.utf8).write(to: workspace)
    let storage = root.appendingPathComponent("storage.json")
    try Data("""
    {"windowsState":{"openedWindows":[{"folder":"file:///work/app"},
      {"workspaceIdentifier":{"id":"1","configURIPath":"\(workspace.absoluteString)"}}]}}
    """.utf8).write(to: storage)
    let windows = EditorWindows(storageURL: storage)
    #expect(windows.openPath(containing: "/work/app/sub") == "/work/app")
    #expect(windows.openPath(containing: "/work/app2") == nil)
    #expect(windows.openPath(containing: "/multi/two") == workspace.path)
}

@Test func buildsLinksAndReadsWindowNumbers() {
    #expect(ClaudeAdapter.link(scheme: "vscode", session: "s", window: 7) == "vscode://anthropic.claude-code/open?session=s&windowId=7")
    #expect(ProcessInspector.windowNumber(inLogPath: "/a/logs/20260101T000000/window12/exthost/exthost.log") == 12)
    #expect(ProcessInspector.windowNumber(inLogPath: "/a/window12/x") == nil)
}

@Test func refusesStepsThatCouldRunSomething() {
    #expect(OpenStepValidator.action(for: OpenStep(url: "file:///bin/ls")) == nil)
    #expect(OpenStepValidator.action(for: OpenStep(app: "x", path: "/bin/ls")) == nil)
    #expect(OpenStepValidator.action(for: OpenStep(app: "x", path: "/System/Applications/Calculator.app")) == nil)
    #expect(OpenStepValidator.action(for: OpenStep(app: "x", path: "/usr")) != nil)
    #expect(OpenStepValidator.action(for: OpenStep(url: "vscode://a/b")) != nil)
}

@Test func stripSticksToTheNearestOfFourEdges() {
    let area = NSRect(x: 0, y: 0, width: 1000, height: 600)
    func edge(_ x: CGFloat, _ y: CGFloat) -> ScreenEdge { .nearest(to: NSRect(x: x, y: y, width: 0, height: 0), in: area) }
    #expect(edge(500, 580) == .top && edge(500, 20) == .bottom && edge(30, 300) == .left && edge(970, 300) == .right)
    let strip = ScreenEdge.top.attach(NSRect(x: 990, y: 300, width: 100, height: 47), in: area)
    #expect(strip == NSRect(x: 900, y: 553, width: 100, height: 47))
}

@Test func creaturesFitTheGrid() {
    for creature in Creature.all {
        for status in AgentStatus.allCases {
            let pixels = creature.pixels(for: status)
            #expect(pixels.count == 14 && pixels.allSatisfy { $0.count == 14 }, "\(creature.id)")
            #expect(pixels[5...9].allSatisfy { !$0.dropFirst(3).dropLast(3).contains(".") }, "\(creature.id)")
        }
    }
}

@Test func projectsGetDifferentCreaturesAndTheirAgentsDifferentColours() {
    let groups = Creature.all.indices.map { project in
        AgentGroup(folder: "/test-\(UUID().uuidString)", agents: AgentColor.all.indices.map {
            AgentRecord(source: "test", id: "\(project)-\($0)", title: "", folder: nil, state: .done, since: 0, pid: nil, open: nil)
        })
    }
    let preferences = AgentPreferences()
    preferences.assign(to: groups)
    #expect(Set(groups.map { preferences.creature(for: $0.folder).id }).count == groups.count)
    for group in groups {
        #expect(Set(group.agents.map { preferences.color(for: $0) }).count == group.agents.count)
    }
}

@Test func aChosenColourIsKeptAndNotGivenToAnotherConversation() {
    #expect(AgentColor.names.count == AgentColor.all.count)
    let agents = AgentColor.all.indices.map {
        AgentRecord(source: "test", id: "\(UUID().uuidString)-\($0)", title: "", folder: nil, state: .done, since: 0, pid: nil, open: nil)
    }
    let preferences = AgentPreferences()
    defer { preferences.chooseColor(nil, for: agents[0]) }
    preferences.chooseColor(3, for: agents[0])
    preferences.assign(to: [AgentGroup(folder: "/test", agents: agents)])
    #expect(preferences.color(for: agents[0]) == AgentColor.all[3])
    #expect(Set(agents.map { preferences.color(for: $0) }).count == agents.count)
    #expect(AgentPreferences().color(for: agents[0]) == AgentColor.all[3])
}

/// Set HANDSUP_SHEET to a file path to get a picture of every creature in every state.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["HANDSUP_SHEET"] != nil))
func drawsSheet() throws {
    let sheet = VStack { ForEach(Creature.all) { creature in
        HStack { ForEach(Array(AgentStatus.allCases.dropLast().enumerated()), id: \.offset) { index, status in
            Face(creature: creature, color: AgentColor.all[index], status: status)
        } }
    } }.padding().background(Color(white: 0.15))
    let renderer = ImageRenderer(content: sheet)
    renderer.scale = 4
    let image = try #require(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init))
    try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HANDSUP_SHEET"]!))
}

@Test func readsTheLimitsThatClaudeCodePrints() {
    let limits = UsageProbe.parse("""
    You are currently using your subscription to power your Claude Code usage

    Current session: 21% used · 1h 43m of 5h · resets Dec 24 at 4:30am (Europe/Paris)
    Current week (all models): 4% used

    Last 24h · 1120 requests · 17 sessions
      63%  Start fresh when you switch tasks
    """)
    #expect(limits == [UsageLimit(name: "Session", percent: 21, resets: "Dec 24 at 4:30am"),
                       UsageLimit(name: "Week (all models)", percent: 4)])
}

@Test func oldUsageReportsAreNotShown() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = UsageDirectory(url: root)
    try directory.write(UsageReport(source: "x", updated: 1000, limits: [UsageLimit(name: "Session", percent: 1)]))
    #expect(directory.load(now: Date(timeIntervalSince1970: 1060)).count == 1)
    #expect(directory.load(now: Date(timeIntervalSince1970: 1000 + UsageReport.lifetime)).isEmpty)
}

@Test func adapterIgnoresItsOwnUsageQuestion() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let output = StateDirectory(url: root.appendingPathComponent("agents"))
    try Data(#"{"pid":\#(getpid()),"sessionId":"abc","cwd":"\#(UsageProbe.folder.path)","status":"busy"}"#.utf8)
        .write(to: root.appendingPathComponent("1.json"))
    let adapter = ClaudeAdapter(sessionsURL: root, output: output)
    try adapter.start()
    adapter.refresh()
    #expect(output.files().isEmpty)
}

@Test func foldedAgentsComeBackWhenTheirStateChanges() {
    func agent(_ id: String, _ state: AgentStatus) -> AgentRecord {
        AgentRecord(source: "t", id: id, title: id, folder: "/p", state: state, since: 1, pid: nil, open: nil)
    }
    var folding = Folding()
    folding.toggle(agent("a", .working))
    folding.toggle(project: "/p", agents: [agent("a", .working), agent("b", .done)])
    folding.update([]) // the adapter restarting must not unfold anything
    folding.update([agent("a", .working), agent("b", .done)])
    #expect(folding.isFolded(agent("a", .working)) && folding.isHidden(agent("b", .done)))

    folding.update([agent("a", .needsApproval), agent("b", .done)])
    #expect(!folding.isFolded(agent("a", .needsApproval)) && !folding.isHidden(agent("a", .needsApproval)))
    #expect(folding.isHidden(agent("b", .done)) && folding.isFolded(project: "/p"))
    // Back to the earlier state: it stays visible.
    folding.update([agent("a", .working)])
    #expect(!folding.isHidden(agent("a", .working)))
    #expect(!folding.isHidden(agent("new", .working)))
}

@Test func showsHowLongAStateHasLasted() {
    func duration(_ seconds: Double) -> String? {
        AgentRecord(source: "t", id: "a", title: "", folder: nil, state: .working, since: 1000, pid: nil, open: nil)
            .duration(at: Date(timeIntervalSince1970: 1000 + seconds))
    }
    #expect(duration(59) == nil && duration(240) == "4 min" && duration(7500) == "2 h 05")
}

@Test func asksForTheLimitsOnlyAroundWork() {
    var schedule = UsageProbe.Schedule(interval: 120)
    func ask(_ working: Bool, _ second: Double) -> Bool {
        schedule.shouldAsk(working: working, now: Date(timeIntervalSince1970: second))
    }
    #expect(!ask(false, 0))
    #expect(ask(true, 1) && !ask(true, 60) && ask(true, 121))
    #expect(ask(false, 130) && !ask(false, 1000))
}

@Test func foldsOnlyFinishedAgents() {
    let agents = [("a", AgentStatus.done), ("b", .working)].map {
        AgentRecord(source: "t", id: $0.0, title: "", folder: nil, state: $0.1, since: 1, pid: nil, open: nil)
    }
    var folding = Folding()
    folding.foldFinished(agents)
    #expect(folding.isFolded(agents[0]) && !folding.isFolded(agents[1]))
}

@Test func remindsEveryFiveMinutesWhileWaiting() {
    let agent = AgentRecord(source: "t", id: "a", title: "", folder: nil, state: .asking, since: 1000, pid: nil, open: nil)
    func at(_ seconds: Double) -> Set<String> { reminders([agent], now: Date(timeIntervalSince1970: 1000 + seconds)) }
    #expect(at(299).isEmpty && at(300).count == 1)
    #expect(at(300) == at(599) && at(300) != at(600))
}

@Test func readsTheBranchOfAFolder() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let git = root.appendingPathComponent("repo/.git")
    let worktree = root.appendingPathComponent("tree")
    for folder in [git.appendingPathComponent("worktrees/tree"), root.appendingPathComponent("repo/sub"), worktree] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    try Data("ref: refs/heads/feature/x\n".utf8).write(to: git.appendingPathComponent("HEAD"))
    try Data("0123456789abcdef\n".utf8).write(to: git.appendingPathComponent("worktrees/tree/HEAD"))
    try Data("gitdir: ../repo/.git/worktrees/tree\n".utf8).write(to: worktree.appendingPathComponent(".git"))
    #expect(gitBranch(of: root.appendingPathComponent("repo/sub").path) == "feature/x")
    #expect(gitBranch(of: worktree.path) == "0123456")
}

private let permission = Data(#"{"session_id":"abc","tool_name":"Bash","tool_input":{"description":"List","command":"ls -a"}}"#.utf8)

@Test func hookShowsEveryFieldAndSpellsOutHiddenCharacters() throws {
    let request = try #require(ApprovalHook.request(from: permission))
    #expect(request.key == "claude-code/abc" && request.text == "ls -a\ndescription: List")
    #expect(ApprovalHook.visible("rm\u{202E}x\r") == "rm\\u{202e}x\\u{d}")
}

@Test(arguments: [
    #"{"session_id":"a","tool_name":"AskUserQuestion","tool_input":{"questions":[]}}"#,
    #"{"session_id":"a","tool_name":"ExitPlanMode","tool_input":{"plan":"p"}}"#,
    #"{"session_id":"a","agent_id":"b","tool_name":"Bash","tool_input":{"command":"ls"}}"#,
    "not json",
])
func hookLeavesOtherRequestsToClaudeCode(input: String) {
    #expect(ApprovalHook.request(from: Data(input.utf8)) == nil)
}

@Test func hookSaysNothingWhenTheAppIsClosed() {
    let socket = URL(fileURLWithPath: "/tmp/handsup-none-\(getpid()).sock")
    #expect(ApprovalHook.answer(to: permission, socket: socket, app: "/nowhere") == nil)
}

/// One connection, answered with `allow`.
private func answerOnce(_ listener: Int32) {
    Thread.detachNewThread {
        let connection = accept(listener, nil, nil)
        if ApprovalSocket.receive(ApprovalRequest.self, from: connection) != nil {
            ApprovalSocket.send(ApprovalDecision.allow, to: connection)
        }
        close(connection)
    }
}

@Test func hookOnlyTakesTheAnswerOfTheApp() throws {
    // Socket paths are short, so not in the temporary folder.
    let socket = URL(fileURLWithPath: "/tmp/handsup-test-\(getpid()).sock")
    let listener = try #require(ApprovalSocket.listen(at: socket))
    defer { close(listener); unlink(socket.path) }
    let thisProgram = try #require(ProcessInspector().path(getpid()))

    answerOnce(listener)
    #expect(ApprovalHook.answer(to: permission, socket: socket, app: "/Applications/Other") == nil)

    answerOnce(listener)
    let output = ApprovalHook.answer(to: permission, socket: socket, app: thisProgram)
    #expect(output?.contains(#""behavior":"allow""#) == true)
}

@Test func approvalsGoAwayOnceAnsweredElsewhere() {
    let start = Date(timeIntervalSince1970: 100)
    func agent(_ state: AgentStatus) -> AgentRecord {
        AgentRecord(source: "s", id: "a", title: "t", folder: nil, state: state, since: 0, pid: nil, open: nil)
    }
    var approvals = Approvals()
    approvals.add(PendingApproval(id: 1, request: ApprovalRequest(source: "s", id: "a", tool: "Bash", text: "ls"), received: start))
    // The list of agents is not up to date yet.
    approvals.update([agent(.working)], now: start + 1)
    #expect(approvals.of(agent(.working)) != nil)
    approvals.update([agent(.needsApproval)], now: start + 2)
    #expect(approvals.update([agent(.working)], now: start + 3) == [1])
    #expect(approvals.pending.isEmpty)
}

private let question = Data(#"{"session_id":"abc","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which?","header":"Format","multiSelect":true,"options":[{"label":"CSV"},{"label":"JSON","description":"One file"}]}]}}"#.utf8)

@Test func hookAnswersQuestionsInTheirOwnWords() throws {
    let request = try #require(ApprovalHook.request(from: question))
    #expect(request.questions?.first?.options.map(\.label) == ["CSV", "JSON"])
    let output = try #require(ApprovalHook.output(.answer([[0, 1]]), for: question))
    #expect(output.contains(#""answers":{"Which?":"CSV, JSON"}"#) && output.contains(#""behavior":"allow""#))
    #expect(ApprovalHook.output(.answer([[2]]), for: question) == nil)
    #expect(ApprovalHook.output(.allow, for: question) == nil)
    #expect(ApprovalHook.output(.answer([[0]]), for: permission) == nil)
}

@MainActor @Test func aRequestIsFoldedUntilItIsOpened() {
    let request = ApprovalRequest(source: "s", id: "a", tool: "Bash", text: String(repeating: "echo line\n", count: 60))
    #expect(ApprovalBox.height(request, expanded: false) == 20)
    #expect(ApprovalBox.height(request, expanded: true) == 264)
}

@Test func endingASessionStopsItsProcess() throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sleep")
    process.arguments = ["30"]
    try process.run()
    AgentStore.stop(AgentRecord(source: "s", id: "a", title: "t", folder: nil, state: .done, since: 0,
                                pid: process.processIdentifier, open: nil))
    process.waitUntilExit()
    #expect(process.terminationReason == .uncaughtSignal && process.terminationStatus == SIGINT)
}

@Test func followsCodexConversations() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let day = root.appendingPathComponent("sessions/2026/01/01")
    try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
    let output = StateDirectory(url: root.appendingPathComponent("agents"))
    try output.create()
    let rollout = day.appendingPathComponent("rollout-a.jsonl")
    func line(_ type: String, _ payload: String, _ time: String = "2026-01-01T10:00:00.000Z") -> String {
        #"{"timestamp":"\#(time)","type":"\#(type)","payload":{\#(payload)}}"# + "\n"
    }
    func append(_ text: String) throws {
        let handle = try FileHandle(forWritingTo: rollout)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }
    try Data(line("session_meta", #""id":"abc","cwd":"/tmp/demo","originator":"codex_vscode","thread_source":"user""#).utf8).write(to: rollout)
    try Data(#"{"id":"abc","thread_name":"Fix the parser"}"#.utf8).write(to: root.appendingPathComponent("session_index.jsonl"))

    var servers = [CodexAdapter.Server(started: 0, app: "com.microsoft.VSCode")]
    var now = try #require(CodexAdapter.time("2026-01-01T10:00:05.000Z"))
    let adapter = CodexAdapter(home: root, output: output, servers: { servers },
                               windowsFor: { _ in EditorWindows(storageURL: root.appendingPathComponent("none")) },
                               now: { Date(timeIntervalSince1970: now) })
    adapter.refresh()
    #expect(output.files().isEmpty) // Nothing asked yet.

    // Half a line must wait for its end.
    let started = line("event_msg", #""type":"task_started""#)
    try append(String(started.prefix(20)))
    adapter.refresh()
    #expect(output.files().isEmpty)
    try append(String(started.dropFirst(20)))
    adapter.refresh()
    var record = try #require(output.load().first)
    #expect(record.key == "codex/abc" && record.title == "Fix the parser" && record.state == .working && record.pid == nil)
    #expect(record.open?.last?.url == "vscode://openai.chatgpt/local/abc")

    try append(line("event_msg", #""type":"task_complete""#, "2026-01-01T10:00:04.000Z"))
    adapter.refresh()
    record = try #require(output.load().first)
    #expect(record.state == .done)

    now += CodexAdapter.keepDone + 60
    adapter.refresh()
    #expect(output.files().isEmpty)

    now -= CodexAdapter.keepDone + 60
    adapter.refresh()
    #expect(output.files().count == 1)
    servers = []
    now += 10
    adapter.refresh()
    #expect(output.files().isEmpty)
}

@Test func opensACodexConversationInTheEditorThatHasItsFolder() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let day = root.appendingPathComponent("sessions/2026/01/01")
    try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
    let output = StateDirectory(url: root.appendingPathComponent("agents"))
    try output.create()
    try Data("""
    {"timestamp":"2026-01-01T10:00:00.000Z","type":"session_meta","payload":{"id":"abc","cwd":"/work/app","originator":"codex_vscode"}}
    {"timestamp":"2026-01-01T10:00:00.000Z","type":"event_msg","payload":{"type":"task_complete"}}

    """.utf8).write(to: day.appendingPathComponent("rollout-a.jsonl"))
    let insiders = root.appendingPathComponent("insiders.json")
    try Data(#"{"windowsState":{"openedWindows":[{"folder":"file:///work/app"}]}}"#.utf8).write(to: insiders)

    let now = try #require(CodexAdapter.time("2026-01-01T10:00:05.000Z"))
    let adapter = CodexAdapter(home: root, output: output,
        servers: { [.init(started: 0, app: "com.microsoft.VSCode"), .init(started: 0, app: "com.microsoft.VSCodeInsiders")] },
        windowsFor: { EditorWindows(storageURL: $0.scheme == "vscode-insiders" ? insiders : root.appendingPathComponent("none")) },
        now: { Date(timeIntervalSince1970: now) })
    adapter.refresh()
    let open = try #require(output.load().first?.open)
    #expect(open.first == OpenStep(app: "com.microsoft.VSCodeInsiders", path: "/work/app"))
    #expect(open.last?.url == "vscode-insiders://openai.chatgpt/local/abc")
}

@Test func leavesAloneAProcessThatTookTheNumber() throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sleep")
    process.arguments = ["30"]
    try process.run()
    defer { process.terminate() }
    let agent = AgentRecord(source: "s", id: "a", title: "t", folder: nil, state: .done, since: 0,
                            pid: process.processIdentifier, open: nil)
    let started = try #require(ProcessProbe.started(process.processIdentifier))
    AgentStore.stop(agent, started: started - 60)
    Thread.sleep(forTimeInterval: 0.2)
    #expect(process.isRunning)
}

@Test func aCodexLinkGoesToTheWindowThatHoldsTheConversation() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    var database: OpaquePointer?
    #expect(sqlite3_open(root.appendingPathComponent("logs_2.sqlite").path, &database) == SQLITE_OK)
    sqlite3_exec(database, """
        CREATE TABLE logs (ts INTEGER, ts_nanos INTEGER, thread_id TEXT, process_uuid TEXT);
        INSERT INTO logs VALUES (1, 0, 'abc', 'pid:10:x'), (2, 0, 'abc', 'pid:20:y');
        """, nil, nil, nil)
    sqlite3_close(database)

    let day = root.appendingPathComponent("sessions/2026/01/01")
    try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
    let output = StateDirectory(url: root.appendingPathComponent("agents"))
    try output.create()
    try Data("""
    {"timestamp":"2026-01-01T10:00:00.000Z","type":"session_meta","payload":{"id":"abc","originator":"codex_vscode"}}
    {"timestamp":"2026-01-01T10:00:00.000Z","type":"event_msg","payload":{"type":"task_complete"}}

    """.utf8).write(to: day.appendingPathComponent("rollout-a.jsonl"))
    let now = try #require(CodexAdapter.time("2026-01-01T10:00:05.000Z"))
    let adapter = CodexAdapter(home: root, output: output,
        servers: { [.init(pid: 10, started: 0, app: "com.microsoft.VSCode", window: 1),
                    .init(pid: 20, started: 0, app: "com.microsoft.VSCodeInsiders", window: 2)] },
        now: { Date(timeIntervalSince1970: now) })
    adapter.refresh()
    #expect(output.load().first?.open?.last?.url == "vscode-insiders://openai.chatgpt/local/abc?windowId=2")
}
