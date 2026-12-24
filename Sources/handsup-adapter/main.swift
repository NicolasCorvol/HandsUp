import ClaudeAdapterCore
import CodexAdapterCore
import Foundation

// Started and stopped by the app. `--once` writes the current state and exits, for debugging.
let adapter = ClaudeAdapter()
let codex = CodexAdapter()
do {
    try adapter.start()
    codex.clear()
} catch {
    FileHandle.standardError.write(Data("handsup-adapter: \(error.localizedDescription)\n".utf8))
    exit(1)
}
if CommandLine.arguments.contains("--once") {
    adapter.refresh()
    codex.refresh()
    exit(0)
}

let usage = UsageProbe()
signal(SIGTERM, SIG_IGN)
let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
stop.setEventHandler { adapter.clear(); codex.clear(); usage.clear(); exit(0) }
stop.resume()

let parent = getppid()
let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(100))
timer.setEventHandler {
    // The app is gone: nobody is reading any more.
    if getppid() != parent { adapter.clear(); codex.clear(); usage.clear(); exit(0) }
    adapter.refresh()
    codex.refresh()
    usage.refreshIfDue(working: adapter.isWorking, running: adapter.runningExecutable)
}
timer.resume()
dispatchMain()
