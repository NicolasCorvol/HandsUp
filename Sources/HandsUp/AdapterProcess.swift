import Foundation

/// Runs the Claude Code adapter that ships next to the app's executable.
final class AdapterProcess {
    private var process: Process?
    private var stopping = false

    func start() {
        guard let folder = Bundle.main.executableURL?.deletingLastPathComponent() else { return }
        let process = Process()
        process.executableURL = folder.appendingPathComponent("handsup-claude-adapter")
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                guard let self, !self.stopping else { return }
                self.start()
            }
        }
        do {
            try process.run()
            self.process = process
        } catch {
            NSLog("HandsUp: could not start the Claude Code adapter: \(error.localizedDescription)")
        }
    }

    func stop() {
        stopping = true
        process?.terminate()
    }
}
