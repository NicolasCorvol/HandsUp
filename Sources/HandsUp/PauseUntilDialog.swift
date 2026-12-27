import AppKit

/// Asks for a time of day and pauses pop-ups until then. Opened from the moon's menu and from the
/// menu bar's Pause submenu.
enum PauseUntilDialog {
    /// Shows the dialog and pauses `quiet` if the user accepts. Call from the main thread once the
    /// menu that led here has closed.
    static func show(quiet: Quiet, now: Date = Date()) {
        let field = NSTextField(frame: NSRect(x: 0, y: 34, width: 110, height: 24))
        field.placeholderString = "14h30"
        field.font = .systemFont(ofSize: 13)
        field.alignment = .center
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true

        let preview = NSTextField(labelWithString: "")
        preview.frame = NSRect(x: 0, y: 4, width: 260, height: 18)
        preview.font = .systemFont(ofSize: 11)
        preview.textColor = .secondaryLabelColor
        preview.lineBreakMode = .byTruncatingTail

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 62))
        accessory.addSubview(field)
        accessory.addSubview(preview)

        let alert = NSAlert()
        alert.messageText = "Pause Until"
        alert.informativeText = "Type a time, for example 14:30 or 14h30. Today if it is still to come, otherwise tomorrow."
        alert.addButton(withTitle: "Pause")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = accessory
        alert.layout()
        alert.window.level = .modalPanel

        let controller = Controller(field: field, preview: preview, button: alert.buttons[0], now: now)
        field.delegate = controller
        field.target = controller
        field.action = #selector(Controller.submit)
        alert.window.initialFirstResponder = field
        controller.update()

        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            _ = previous.activate(options: [])
        }
        if response == .alertFirstButtonReturn,
           let date = Quiet.nextTime(from: field.stringValue, after: Date()) {
            quiet.pause(until: date)
        }
    }

    /// Keeps the preview and the Pause button in step with the field while the alert is open.
    private final class Controller: NSObject, NSTextFieldDelegate {
        let field: NSTextField
        let preview: NSTextField
        let button: NSButton
        let now: Date
        private(set) var date: Date?

        init(field: NSTextField, preview: NSTextField, button: NSButton, now: Date) {
            self.field = field
            self.preview = preview
            self.button = button
            self.now = now
        }

        func controlTextDidChange(_ notification: Notification) {
            update()
        }

        func update() {
            let text = field.stringValue
            if let date = Quiet.nextTime(from: text, after: now) {
                self.date = date
                preview.stringValue = "Paused until \(Quiet.describe(date, now: now))"
                preview.textColor = .secondaryLabelColor
                button.isEnabled = true
            } else {
                self.date = nil
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    preview.stringValue = "For example 14:30 or 14h30"
                    preview.textColor = .secondaryLabelColor
                } else {
                    preview.stringValue = "Not a time — try 14:30 or 14h30"
                    preview.textColor = .systemRed
                }
                button.isEnabled = false
            }
        }

        @objc func submit() {
            if date != nil { button.performClick(nil) }
        }
    }
}
