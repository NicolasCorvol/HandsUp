import AppKit

/// Selects the tab of Terminal that has a given terminal device. The script is fixed: the device
/// goes in as an argument and is only compared.
enum TerminalTabs {
    enum Outcome: Equatable { case selected, notFound, refused, failed }

    static let script = """
    on run argv
        set wanted to item 1 of argv
        tell application id "com.apple.Terminal"
            repeat with i from 1 to count of windows
                set w to window i
                try
                    repeat with t in tabs of w
                        if tty of t is wanted then
                            if miniaturized of w then set miniaturized of w to false
                            set selected of t to true
                            set frontmost of w to true
                            return "selected"
                        end if
                    end repeat
                on error message number code
                    -- Some windows, such as the settings, have no tabs.
                    if code is -1743 then error message number code
                end try
            end repeat
        end tell
        return "not found"
    end run
    """

    /// Long enough to answer macOS's question, asked the first time.
    static let patience: TimeInterval = 120
    private static let toldKey = "toldAboutTerminalPermission"
    private static var running: Set<String> = []

    static func outcome(status: Int32, output: String, error: String) -> Outcome {
        if status == 0 { return output.hasPrefix("selected") ? .selected : .notFound }
        // errAEEventNotPermitted
        return error.contains("-1743") ? .refused : .failed
    }

    /// Calls back on the main thread, whatever the outcome. A second click on the same tab while
    /// the first is under way does nothing.
    static func select(tty: String, app: String, then next: @escaping () -> Void) {
        // The script would otherwise start Terminal.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty else { return next() }
        guard running.insert(tty).inserted else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = ask(tty)
            DispatchQueue.main.async {
                running.remove(tty)
                next()
                if outcome == .selected { UserDefaults.standard.removeObject(forKey: toldKey) }
                if outcome == .refused { tell() }
            }
        }
    }

    private static func ask(_ tty: String) -> Outcome {
        let process = Process(), output = Pipe(), error = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, tty]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = error
        guard (try? process.run()) != nil else { return .failed }
        DispatchQueue.global().asyncAfter(deadline: .now() + patience) { if process.isRunning { process.terminate() } }
        // Both are a line at most, so neither pipe can fill up.
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let complaint = String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return outcome(status: process.terminationStatus, output: printed, error: complaint)
    }

    /// Said once: after that, a click simply brings Terminal forward.
    private static func tell() {
        guard !UserDefaults.standard.bool(forKey: toldKey) else { return }
        UserDefaults.standard.set(true, forKey: toldKey)
        let alert = NSAlert()
        alert.messageText = "HandsUp may not select Terminal tabs"
        alert.informativeText = "A click will only bring Terminal forward. To change this, allow HandsUp to control Terminal in System Settings, Privacy & Security, Automation."
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }
}
