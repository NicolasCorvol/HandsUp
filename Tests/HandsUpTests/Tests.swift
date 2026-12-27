import Foundation
import SQLite3
import SwiftUI
import Testing
@testable import ClaudeAdapterCore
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

@Test(arguments: [
    "/dev/ttys03; ls", "/dev/ttys003\n", "/dev/ttys003\" & quit", "/dev/ttys", "/dev/ttys٣٣٣", "/dev/disk0",
    "/dev/../dev/ttys003", "ttys003", "-e", "",
])
func refusesAnythingButATerminalDevice(tty: String) {
    #expect(OpenStepValidator.action(for: OpenStep(app: "com.apple.Terminal", tty: tty)) == nil)
}

@Test func acceptsATabOnlyInAKnownTerminal() throws {
    let tty = "/dev/ttys003"
    #expect(OpenStepValidator.action(for: OpenStep(app: "com.apple.Terminal", tty: tty)) == .selectTab(tty: tty, app: "com.apple.Terminal"))
    #expect(OpenStepValidator.action(for: OpenStep(app: "com.example.other", tty: tty)) == nil)
    #expect(OpenStepValidator.action(for: OpenStep(tty: tty)) == nil)
    #expect(OpenStepValidator.action(for: OpenStep(app: "com.apple.Terminal", path: "/usr", tty: tty)) == nil)
    #expect(OpenStepValidator.action(for: OpenStep(app: "com.apple.Terminal", url: "vscode://a/b", tty: tty)) == nil)
}

@Test func aClickGoesToTheTabOrTheWindowOfTheAgent() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = root.appendingPathComponent("storage.json")
    try Data(#"{"windowsState":{"openedWindows":[{"folder":"file:///work/app"}]}}"#.utf8).write(to: storage)
    let adapter = ClaudeAdapter(sessionsURL: root, output: StateDirectory(url: root),
                                windowsFor: { _ in EditorWindows(storageURL: storage) })
    let terminal = try session(#"{"pid":1,"sessionId":"s","cwd":"/work/app/sub","entrypoint":"cli"}"#)
    let panel = try session(#"{"pid":1,"sessionId":"s","cwd":"/work/app/sub","entrypoint":"claude-vscode"}"#)
    func steps(_ session: ClaudeSession, _ app: String?, window: Int? = nil) -> [OpenStep]? {
        adapter.openSteps(for: session, host: .init(app: app, window: window, tty: "/dev/ttys003"))
    }
    #expect(steps(terminal, "com.apple.Terminal") == [OpenStep(app: "com.apple.Terminal", tty: "/dev/ttys003")])
    // A terminal whose tabs are not known, then none at all, as under tmux.
    #expect(steps(terminal, "com.example.other") == [OpenStep(app: "com.example.other")])
    #expect(steps(terminal, nil) == nil)
    let window = OpenStep(app: "com.microsoft.VSCode", path: "/work/app")
    #expect(steps(terminal, "com.microsoft.VSCode") == [window])
    #expect(steps(panel, "com.microsoft.VSCode", window: 7)
        == [window, OpenStep(url: "vscode://anthropic.claude-code/open?session=s&windowId=7")])
}

@Test func readsTheParentOfAnotherUsersProcess() {
    // launchd runs as root, like the `login` between Terminal and a shell.
    #expect(ProcessInspector().parent(of: 1) == 0)
    #expect(ProcessInspector().parent(of: getpid()) == getppid())
}

@Test func readsTheTerminalOfAProcess() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    // `script` gives its child a terminal of its own; the child writes down its number and terminal.
    let file = root.appendingPathComponent("child")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
    process.arguments = ["-q", "/dev/null", "/bin/sh", "-c", "echo $$ $(tty) > \"$0\"; exec sleep 20", file.path]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    defer { process.terminate() }
    var text = ""
    for _ in 0..<100 where !text.hasSuffix("\n") {
        usleep(50_000)
        text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }
    let match = try #require(text.firstMatch(of: #/([0-9]+) (\/dev\/ttys[0-9]+)/#))
    let pid = try #require(Int32(match.1)), tty = String(match.2)
    #expect(ProcessInspector().tty(of: pid) == tty)
    #expect(OpenStepValidator.action(for: OpenStep(app: "com.apple.Terminal", tty: tty)) != nil)
}

@Test func tellsARefusalFromAMissingTab() {
    #expect(TerminalTabs.outcome(status: 0, output: "selected\n", error: "") == .selected)
    #expect(TerminalTabs.outcome(status: 0, output: "not found\n", error: "") == .notFound)
    #expect(TerminalTabs.outcome(status: 1, output: "", error: "execution error: Not authorized to send Apple events to Terminal. (-1743)") == .refused)
    #expect(TerminalTabs.outcome(status: 1, output: "", error: "execution error: (-1728)") == .failed)
}

@Test func theTabScriptCompiles() throws {
    let script = try #require(NSAppleScript(source: TerminalTabs.script))
    #expect(script.compileAndReturnError(nil))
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

@Test func animatedFacesFitTheGridAndStopAfterCelebrating() {
    for creature in Creature.all {
        for (status, count) in [(AgentStatus.working, FaceAnimation.loopSteps),
                                (.needsApproval, FaceAnimation.loopSteps),
                                (.asking, FaceAnimation.loopSteps),
                                (.done, FaceAnimation.joySteps)] {
            for step in 0..<count {
                let layers = FaceAnimation.frame(status: status, step: step).layers(for: creature)
                #expect(layers.allSatisfy { $0.count <= 14 && $0.allSatisfy { $0.count <= 14 } })
            }
        }
    }
    let start = Date(timeIntervalSince1970: 2_000_000_000)
    #expect(FaceAnimation.step(status: .done, awaiting: false, since: start.timeIntervalSince1970, at: start) == 0)
    #expect(FaceAnimation.step(status: .done, awaiting: false, since: start.timeIntervalSince1970,
                               at: start.addingTimeInterval(2.75)) == nil)
    #expect(FaceAnimation.step(status: .done, awaiting: true, since: start.timeIntervalSince1970, at: start) == nil)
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

@Test func countsTheTasksLeftRunningWhenAnAgentStops() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let tasks = BackgroundTasks(url: root.appendingPathComponent("background"))
    let output = StateDirectory(url: root.appendingPathComponent("agents"))
    try Data(#"{"pid":\#(getpid()),"sessionId":"abc","status":"idle","promptedAt":1,"startedAt":1000}"#.utf8)
        .write(to: root.appendingPathComponent("1.json"))
    let adapter = ClaudeAdapter(sessionsURL: root, output: output, tasks: tasks)
    try adapter.start()
    func stop(_ list: String) throws -> AgentRecord {
        tasks.record(Data(#"{"hook_event_name":"Stop","session_id":"abc","background_tasks":[\#(list)]}"#.utf8))
        adapter.refresh()
        return try #require(output.load().first)
    }

    let running = try stop(#"{"type":"shell"},{"type":"subagent"},{"type":"monitor"}"#)
    #expect(running.background == 3 && running.isAwaitingTasks && running.label == "Replied · 1 agent · 2 tasks")
    #expect(tasks.report(of: "abc", since: Date(timeIntervalSince1970: 1),
                         now: Date().addingTimeInterval(BackgroundTasks.reportLifetime + 1)) == nil)
    let reportFile = tasks.url.appendingPathComponent(StateDirectory.fileName(source: ClaudeAdapter.source, id: "abc"))
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-BackgroundTasks.reportLifetime - 1)],
                                          ofItemAtPath: reportFile.path)
    adapter.refresh()
    #expect(try #require(output.load().first).background == nil)
    _ = try stop(#"{"type":"shell"},{"type":"subagent"},{"type":"monitor"}"#)
    var folding = Folding()
    folding.foldFinished([running])
    #expect(!folding.isFolded(running))
    // Left by an earlier process of the same conversation.
    #expect(tasks.report(of: "abc", since: Date() + 60) == nil)
    // A background subagent keeps the session busy after the answer.
    func session(_ status: String, at time: Date) throws -> AgentRecord {
        try Data(#"{"pid":\#(getpid()),"sessionId":"abc","status":"\#(status)","startedAt":1000,"statusUpdatedAt":\#(Int(time.timeIntervalSince1970 * 1000))}"#.utf8)
            .write(to: root.appendingPathComponent("1.json"))
        adapter.refresh()
        return try #require(output.load().first)
    }
    let replied = try session("busy", at: Date() - 60)
    #expect(replied.isAwaitingTasks && replied.isActive && replied.background == 3 && replied.backgroundAgents == 1)
    // A busy period that began after the answer, then the agent woken within the same one.
    #expect(try session("busy", at: Date() + 60).state == .working)
    tasks.record(Data(#"{"hook_event_name":"UserPromptSubmit","session_id":"abc"}"#.utf8))
    #expect(try session("busy", at: Date() - 60).state == .working)
    try Data(#"{"pid":\#(getpid()),"sessionId":"abc","status":"idle","promptedAt":1,"startedAt":1000}"#.utf8)
        .write(to: root.appendingPathComponent("1.json"))

    let done = try stop("")
    #expect(done.background == nil && done.label == "Done")
}

/// Set HANDSUP_SHEET to a file path to get a picture of every creature in every state.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["HANDSUP_SHEET"] != nil))
func drawsSheet() throws {
    let sheet = VStack { ForEach(Creature.all) { creature in
        HStack { ForEach(Array(AgentStatus.allCases.dropLast().enumerated()), id: \.offset) { index, status in
            Face(creature: creature, color: AgentColor.all[index], status: status)
        }
        Face(creature: creature, color: AgentColor.all[5], status: .done, awaiting: true) }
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

private func temporaryDefaults() -> (UserDefaults, String) {
    let name = "handsup-test-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return (defaults, name)
}

@Test func timedPauseAndSnoozesExpire() {
    let (defaults, name) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: name) }
    var clock = Date(timeIntervalSince1970: 1_000_000)
    let quiet = Quiet(defaults: defaults, now: { clock })
    var changes = 0
    quiet.onChange = { changes += 1 }

    quiet.pause(for: 30 * 60)
    #expect(quiet.isPaused && quiet.pauseLabel() == "30 min")
    clock = clock.addingTimeInterval(30 * 60)
    quiet.expire()
    #expect(!quiet.isPaused)
    let afterPause = changes

    let agent = AgentRecord(source: "t", id: "a", title: "", folder: "/p", state: .asking, since: 0, pid: nil, open: nil)
    quiet.snooze(agent, until: clock.addingTimeInterval(10 * 60))
    #expect(quiet.isSnoozed(agent))
    quiet.expire(at: clock.addingTimeInterval(10 * 60))
    #expect(!quiet.isSnoozed(agent))

    quiet.snooze(project: "/p", until: clock.addingTimeInterval(60 * 60))
    #expect(quiet.isSnoozed(agent) && quiet.projectSnoozeEnd("/p") != nil)
    quiet.unsnooze(project: "/p")
    #expect(!quiet.isSnoozed(agent))
    #expect(changes > afterPause)
}

@Test func pauseAndSnoozesSurviveARestart() {
    let (defaults, name) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: name) }
    let clock = Date(timeIntervalSince1970: 2_000_000)
    let first = Quiet(defaults: defaults, now: { clock })
    first.pause(for: 60 * 60)
    let agent = AgentRecord(source: "t", id: "a", title: "", folder: "/p", state: .done, since: 0, pid: nil, open: nil)
    first.snooze(agent, until: clock.addingTimeInterval(10 * 60))

    let second = Quiet(defaults: defaults, now: { clock })
    #expect(second.isPaused && second.pauseLabel() == "1 h 00")
    #expect(second.isSnoozed(agent))
    // A timed pause that ended while the app was closed is over.
    let later = Quiet(defaults: defaults, now: { clock.addingTimeInterval(2 * 60 * 60) })
    #expect(!later.isPaused)
}

@Test func indefinitePauseLastsUntilResumed() {
    let (defaults, name) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: name) }
    let quiet = Quiet(defaults: defaults, now: { Date(timeIntervalSince1970: 1_000_000) })
    quiet.pauseIndefinitely()
    #expect(quiet.isPaused && quiet.pauseLabel() == "Paused")
    quiet.expire(at: Date(timeIntervalSince1970: 10_000_000))
    #expect(quiet.isPaused)
    quiet.resume()
    #expect(!quiet.isPaused)
}

@Test func nextNineOClockIsTodayOrTomorrowAtNine() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
    let late = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 23, minute: 30))!
    let tomorrow = Quiet.nextNineOClock(after: late, calendar: calendar)
    #expect(calendar.component(.day, from: tomorrow) == 25)
    #expect(calendar.component(.hour, from: tomorrow) == 9)
    // At 1:41 the next 9:00 is the same morning, not the next day.
    let early = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 1, minute: 41))!
    let sameMorning = Quiet.nextNineOClock(after: early, calendar: calendar)
    #expect(calendar.component(.day, from: sameMorning) == 24)
    #expect(calendar.component(.hour, from: sameMorning) == 9)
    // Exactly at 9:00, the pause lasts until 9:00 the next day.
    let atNine = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9, minute: 0))!
    let nextDay = Quiet.nextNineOClock(after: atNine, calendar: calendar)
    #expect(calendar.component(.day, from: nextDay) == 25)
}

@Test func readsATimeOfDay() {
    func h(_ text: String) -> (Int, Int)? { Quiet.time(from: text).map { ($0.hour, $0.minute) } }
    #expect(h("14h30")?.0 == 14 && h("14h30")?.1 == 30)
    #expect(h("14:30")?.0 == 14 && h("14:30")?.1 == 30)
    #expect(h("14")?.0 == 14 && h("14")?.1 == 0)
    #expect(h("9h")?.0 == 9 && h("9h")?.1 == 0)
    #expect(h(" 14 h 5 ")?.0 == 14 && h(" 14 h 5 ")?.1 == 5)
    #expect(h("1430")?.0 == 14 && h("1430")?.1 == 30)
    #expect(h("930")?.0 == 9 && h("930")?.1 == 30)
    #expect(h("14.30")?.0 == 14 && h("14.30")?.1 == 30)
    #expect(h("14h30min")?.0 == 14 && h("14h30min")?.1 == 30)
    for bad in ["", " ", "24", "24:00", "14:60", "14h61", "abc", "9am", "1:2:3", ":30", "12345"] {
        #expect(Quiet.time(from: bad) == nil, "\(bad)")
    }
}

@Test func aTypedTimeIsTodayOrTomorrow() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
    let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 10, minute: 0))!
    let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 16, minute: 0))!
    let afternoon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 14, minute: 30))!
    let tomorrowAfternoon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 14, minute: 30))!

    let today = try #require(Quiet.nextTime(from: "14h30", after: morning, calendar: calendar))
    #expect(today == afternoon)
    #expect(Quiet.nextTime(from: "14h30", after: evening, calendar: calendar) == tomorrowAfternoon)
    // At the time itself, the next one is tomorrow.
    #expect(Quiet.nextTime(from: "14:30", after: afternoon, calendar: calendar) == tomorrowAfternoon)
    #expect(Quiet.nextTime(from: "nope", after: morning, calendar: calendar) == nil)

    // A typed time pauses until then.
    let (defaults, name) = temporaryDefaults()
    defer { defaults.removePersistentDomain(forName: name) }
    let quiet = Quiet(defaults: defaults, now: { morning })
    quiet.pause(until: today)
    #expect(quiet.isPaused && quiet.pauseLabel() == "4 h 30")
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
