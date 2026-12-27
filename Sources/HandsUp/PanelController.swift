import AppKit
import HandsUpCore
import SwiftUI

/// The small floating window. Unfolded, it has one row per agent. Tucked away, it is a strip of
/// heads against the nearest edge of the screen. It never takes the keyboard.
///
/// It handles dragging itself and puts itself back when anything else moves it: macOS and window
/// managers such as Rectangle otherwise snap it to half of the screen when it nears an edge.
final class PanelController: NSObject, NSWindowDelegate {
    private static let positionKey = "windowFrame"

    private let store: AgentStore
    private let preferences: AgentPreferences
    private let quiet: Quiet
    private let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let layout = PanelLayout()
    /// The unfolded window as the user last placed it. Its size follows the content.
    private var placed: NSRect
    /// Where the strip was before unfolding, so that folding again puts it back there.
    private var stripOrigin: NSPoint?
    private var signalled: Set<String>?
    private var reminded: Set<String>?
    private static let alertedKey = "alertedLimits"
    /// The only place where the window may be.
    private var expected = NSRect.zero
    /// Mouse and window positions when the current drag began.
    private var dragStart: (mouse: NSPoint, window: NSPoint)?

    init(store: AgentStore, preferences: AgentPreferences, quiet: Quiet) {
        self.store = store
        self.preferences = preferences
        self.quiet = quiet
        let screen = NSScreen.main?.visibleFrame ?? .zero
        placed = UserDefaults.standard.string(forKey: Self.positionKey).map(NSRectFromString)
            ?? NSRect(x: screen.maxX - 212, y: screen.maxY - 112, width: 200, height: 100)
        super.init()
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        let list = AgentList(store: store, preferences: preferences, layout: layout, quiet: quiet) { [weak self] in self?.toggle() }
        panel.contentView = PanelView(rootView: DraggableContent(
            layout: layout, content: list, drag: { [weak self] in self?.drag() }, drop: { [weak self] in self?.drop() }))
        layout.renamingChanged = { [weak self] in self?.renamingChanged() }
        layout.usageToggled = { [weak self] in self?.updateLayout() }
        layout.expandedChanged = { [weak self] in self?.updateLayout() }
        placeUnfolded()
        panel.delegate = self
        panel.orderFrontRegardless()
    }

    func toggle() { layout.tucked ? unfold() : tuck() }

    func agentsChanged() {
        // `since` is part of the key, so a second question from the same agent is a new signal.
        let signals = Set(store.agents.filter { !quiet.isSnoozed($0) && ($0.state.needsYou || $0.state == .done) }
            .map { "\($0.key) \($0.since)" })
        let overdue = store.overdue
        // What was already there when the app started is not news.
        let isNews = signalled.map { !signals.isSubset(of: $0) } ?? false
        let isReminder = reminded.map { !overdue.isSubset(of: $0) } ?? false
        if quiet.isPaused {
            // What happened during the pause is kept for when it ends.
            if signalled == nil { signalled = signals }
            if reminded == nil { reminded = overdue }
            if isDragging { return }
            updateLayout()
            return
        }
        signalled = signals
        reminded = overdue
        let isLow = newLowAllowance()
        if isDragging { return }
        if layout.tucked, isNews || isLow || isReminder {
            unfold()
        } else {
            updateLayout()
            // Each new answer or request shows, also in a window that is already open.
            if isNews || isReminder { blink() }
        }
    }

    /// Draws the eye to a window that is already open.
    private func blink(_ times: Int = 4) {
        guard times > 0 else { return }
        panel.alphaValue = times % 2 == 0 ? 0.35 : 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.panel.alphaValue = 1
            self?.blink(times - 1)
        }
    }

    /// True once for each allowance and period that reaches 80 %, also across launches.
    private func newLowAllowance() -> Bool {
        let low = store.limits.filter { $0.percent >= 80 }.map { "\($0.name) \($0.resets ?? "")" }
        var alerted = Set(UserDefaults.standard.stringArray(forKey: Self.alertedKey) ?? [])
        guard !alerted.isSuperset(of: low) else { return false }
        alerted.formUnion(low)
        UserDefaults.standard.set(Array(alerted), forKey: Self.alertedKey)
        return true
    }

    func updateLayout() {
        if isDragging { return }
        layout.tucked ? placeStrip(at: panel.frame.origin) : placeUnfolded()
    }

    /// The keyboard is only needed to type a title. Leaving the screen for an instant is what gives
    /// it back to the application in front.
    private func renamingChanged() {
        placeUnfolded()
        if layout.renaming != nil {
            panel.makeKey()
        } else if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    private var area: NSRect {
        (NSScreen.screens.first { $0.frame.contains(NSPoint(x: placed.midX, y: placed.maxY - 1)) } ?? NSScreen.main)?.visibleFrame ?? .zero
    }

    private func setFrame(_ frame: NSRect) {
        panel.setFrame(frame, display: true)
        expected = panel.frame // rounded to whole pixels
        // The outline changes with the content, which is drawn just after.
        DispatchQueue.main.async { [panel] in panel.invalidateShadow() }
    }

    func windowDidMove(_ notification: Notification) { putBack() }
    func windowDidResize(_ notification: Notification) { putBack() }

    private func putBack() {
        guard panel.frame != expected else { return }
        DispatchQueue.main.async { [self] in
            if panel.frame != expected { panel.setFrame(expected, display: true) }
        }
    }

    // MARK: Dragging

    /// Checks the button as well, in case the end of a drag was never reported.
    private var isDragging: Bool {
        if dragStart != nil, NSEvent.pressedMouseButtons == 0 { drop() }
        return dragStart != nil
    }

    private func drag() {
        let mouse = NSEvent.mouseLocation
        let start = dragStart ?? (mouse, panel.frame.origin)
        dragStart = start
        panel.setFrameOrigin(NSPoint(x: start.window.x + mouse.x - start.mouse.x, y: start.window.y + mouse.y - start.mouse.y))
        expected = panel.frame
    }

    private func drop() {
        guard dragStart != nil else { return }
        dragStart = nil
        let mouse = NSEvent.mouseLocation
        guard let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame else { return }
        if layout.tucked {
            dropStrip(at: mouse, in: area)
        } else {
            stripOrigin = nil
            remember(expected.kept(in: area))
            placeUnfolded()
        }
    }

    // MARK: Unfolded

    private var contentSize: NSSize { AgentList.size(store.groups, approvals: store.approvals, branches: store.branches, limits: store.limits, preferences: preferences, layout: layout, quiet: quiet) }

    private func placeUnfolded() {
        let size = contentSize
        // The top stays in place, and so does the side nearest to the edge of the screen.
        let x = placed.midX > area.midX ? placed.maxX - size.width : placed.minX
        setFrame(NSRect(origin: NSPoint(x: x, y: placed.maxY - size.height), size: size).kept(in: area))
        chooseEdge()
    }

    /// Where the window will fold, which its arrow shows: back where the strip was, else nearest.
    private func chooseEdge() {
        if stripOrigin == nil { layout.edge = .nearest(to: panel.frame, in: area) }
    }

    private func unfold() {
        stripOrigin = panel.frame.origin
        layout.tucked = false
        placeUnfolded()
    }

    private func remember(_ frame: NSRect) {
        placed = frame
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.positionKey)
    }

    // MARK: Strip

    private func tuck() {
        let window = panel.frame
        layout.renaming = nil
        layout.tucked = true
        placeStrip(at: stripOrigin ?? NSPoint(x: window.minX, y: window.maxY - contentSize.height))
    }

    private func placeStrip(at origin: NSPoint) {
        var frame = NSRect(origin: origin, size: contentSize)
        // When agents come and go, a vertical strip grows downwards.
        if panel.frame.origin == origin { frame.origin.y = panel.frame.maxY - frame.height }
        setFrame(layout.edge.attach(frame, in: area))
    }

    private func dropStrip(at mouse: NSPoint, in area: NSRect) {
        layout.edge = .nearest(to: NSRect(origin: mouse, size: .zero), in: area)
        // The strip may have turned, so it is centred on the mouse again.
        let size = contentSize
        let dropped = NSRect(x: mouse.x - size.width / 2, y: mouse.y - size.height / 2, width: size.width, height: size.height)
        let strip = layout.edge.attach(dropped, in: area)
        setFrame(strip)
        // Unfolding happens next to the strip.
        remember(layout.edge.attach(strip, in: area, gap: 12))
    }
}

/// Borderless windows normally refuse the keyboard.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class PanelLayout: ObservableObject {
    @Published var tucked = false
    @Published var edge = ScreenEdge.right
    /// Key of the agent whose title is being edited.
    @Published var renaming: String? {
        didSet { if renaming != oldValue { renamingChanged() } }
    }
    var renamingChanged: () -> Void = {}
    @Published var showingUsage = false {
        didSet { usageToggled() }
    }
    var usageToggled: () -> Void = {}
    /// Requests whose content is shown.
    @Published var expanded: Set<UUID> = [] {
        didSet { expandedChanged() }
    }
    var expandedChanged: () -> Void = {}
}

/// Moves the window from anywhere in it. A click that does not move still reaches the buttons.
private struct DraggableContent<Content: View>: View {
    @ObservedObject var layout: PanelLayout
    var content: Content
    var drag: () -> Void
    var drop: () -> Void

    var body: some View {
        content.highPriorityGesture(
            DragGesture(minimumDistance: 4).onChanged { _ in drag() }.onEnded { _ in drop() },
            // While a title is edited, dragging selects text.
            including: layout.renaming == nil ? .all : .subviews)
    }
}

private final class PanelView<Content: View>: NSHostingView<Content> {
    /// Lets a click on a row work even though the app is in the background.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
