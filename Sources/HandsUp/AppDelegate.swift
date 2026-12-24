import AppKit
import HandsUpCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = AgentStore()
    private let preferences = AgentPreferences()
    private let adapter = AdapterProcess()
    private var panel: PanelController!
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = PanelController(store: store, preferences: preferences)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clickedStatusItem)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        store.onChange = { [weak self] in
            guard let self else { return }
            preferences.assign(to: store.groups)
            preferences.unfoldChanged(store.agents)
            updateStatusItem()
            panel.agentsChanged()
        }
        preferences.onChange = { [weak self] in self?.panel.updateLayout() }
        adapter.start()
        store.start()
        updateStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) { adapter.stop() }

    private func updateStatusItem() {
        let waiting = store.agents.filter(\.state.needsYou).count
        let symbol = waiting > 0 ? "hand.raised.fill" : "hand.raised"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "HandsUp")
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.title = waiting > 0 ? " \(waiting)" : ""
    }

    @objc private func foldFinished() { preferences.foldFinished(store.agents) }

    @objc private func clickedStatusItem() {
        guard NSApp.currentEvent?.type == .rightMouseUp else { return panel.toggle() }
        let menu = NSMenu()
        menu.addItem(withTitle: "Fold Finished Agents", action: #selector(foldFinished), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit HandsUp", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }
}
