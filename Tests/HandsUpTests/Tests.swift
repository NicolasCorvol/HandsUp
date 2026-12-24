import Foundation
import SwiftUI
import Testing
@testable import ClaudeAdapterCore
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
