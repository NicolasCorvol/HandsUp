import AppKit
import HandsUpCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = AgentStore()
    private let preferences = AgentPreferences()
    private let quiet = Quiet()
    private let adapter = AdapterProcess()
    private let keepAwake = KeepAwake()
    private static let sleepAllowedKey = "sleepAllowed"
    private var panel: PanelController!
    private var statusItem: NSStatusItem!
    /// Set by the "Until…" entry, acted on once the menu bar menu has closed.
    private var wantsPauseTime = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = PanelController(store: store, preferences: preferences, quiet: quiet)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clickedStatusItem)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        store.silenced = { [weak self] agent in self?.quiet.isSnoozed(agent) ?? false }
        store.onChange = { [weak self] in
            guard let self else { return }
            preferences.assign(to: store.groups)
            preferences.unfoldChanged(store.agents)
            updateStatusItem()
            updateKeepAwake()
            panel.agentsChanged()
        }
        preferences.onChange = { [weak self] in self?.panel.updateLayout() }
        quiet.onChange = { [weak self] in
            guard let self else { return }
            updateStatusItem()
            store.refreshNow()
            panel.agentsChanged()
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updateStatusItem()
        }
        quiet.start()
        adapter.start()
        store.start()
        updateStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) { adapter.stop() }

    private func updateStatusItem() {
        let waiting = store.agents.filter { $0.state.needsYou && !quiet.isSnoozed($0) }.count
        let paused = quiet.isPaused
        let symbol = paused ? "hand.raised.slash" : waiting > 0 ? "hand.raised.fill" : "hand.raised"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "HandsUp")
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.title = waiting > 0 ? " \(waiting)" : ""
    }

    private func updateKeepAwake() {
        keepAwake.set(!UserDefaults.standard.bool(forKey: Self.sleepAllowedKey) && store.agents.contains(where: \.isActive))
    }

    @objc private func resumePopups(_ sender: Any?) { quiet.resume() }

    @objc private func pauseFor(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? Double else { return }
        quiet.pause(for: seconds)
    }

    @objc private func pauseUntilNine(_ sender: Any?) { quiet.pauseUntilNine() }
    @objc private func pauseUntilCustom(_ sender: Any?) { wantsPauseTime = true }
    @objc private func pauseIndefinitely(_ sender: Any?) { quiet.pauseIndefinitely() }

    /// The pause entries, shared by the menu bar.
    private func pauseItem() -> NSMenuItem {
        let item = NSMenuItem(title: quiet.isPaused ? "Pause Pop-ups (\(quiet.pauseStatus))" : "Pause Pop-ups",
                              action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        if quiet.isPaused {
            let resume = submenu.addItem(withTitle: "Resume Pop-ups", action: #selector(resumePopups(_:)), keyEquivalent: "")
            resume.target = self
            submenu.addItem(.separator())
        }
        for (title, seconds) in [("For 30 Minutes", 30.0 * 60), ("For 1 Hour", 60.0 * 60), ("For 2 Hours", 2 * 60.0 * 60)] {
            let entry = submenu.addItem(withTitle: title, action: #selector(pauseFor(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = seconds
        }
        let morning = submenu.addItem(withTitle: "Until 9:00", action: #selector(pauseUntilNine(_:)), keyEquivalent: "")
        morning.target = self
        let typed = submenu.addItem(withTitle: "Until…", action: #selector(pauseUntilCustom(_:)), keyEquivalent: "")
        typed.target = self
        let forever = submenu.addItem(withTitle: "Until I Resume", action: #selector(pauseIndefinitely(_:)), keyEquivalent: "")
        forever.target = self
        item.submenu = submenu
        return item
    }

    @objc private func toggleKeepAwake() {
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: Self.sleepAllowedKey), forKey: Self.sleepAllowedKey)
        updateKeepAwake()
    }

    @objc private func foldFinished() { preferences.foldFinished(store.agents) }

    @objc private func clickedStatusItem() {
        guard NSApp.currentEvent?.type == .rightMouseUp else { return panel.toggle() }
        let menu = NSMenu()
        menu.addItem(withTitle: "Fold Finished Agents", action: #selector(foldFinished), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(pauseItem())
        let awake = menu.addItem(withTitle: "Keep Mac Awake While Agents Work", action: #selector(toggleKeepAwake), keyEquivalent: "")
        awake.target = self
        awake.state = UserDefaults.standard.bool(forKey: Self.sleepAllowedKey) ? .off : .on
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit HandsUp", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
        if wantsPauseTime {
            wantsPauseTime = false
            PauseUntilDialog.show(quiet: quiet)
        }
    }
}
