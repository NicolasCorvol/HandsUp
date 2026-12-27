import AppKit
import HandsUpCore
import SwiftUI

/// The bottom of the window: the pause button and, when there are figures, a small wheel which on a
/// click shows every allowance in detail.
struct UsageFooter: View {
    private static let summaryHeight: CGFloat = 24
    private static let limitHeight: CGFloat = 40

    static func height(_ limits: [UsageLimit], expanded: Bool) -> CGFloat {
        return 1 + summaryHeight + (expanded ? CGFloat(limits.count) * limitHeight : 0)
    }

    var limits: [UsageLimit]
    @Binding var expanded: Bool
    @ObservedObject var quiet: Quiet
    @State private var anchor = AnchorBox()

    /// The first allowance, unless another one is close to running out.
    private var headline: UsageLimit {
        let fullest = limits.max { $0.percent < $1.percent }!
        return fullest.percent >= 80 ? fullest : limits[0]
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider().frame(height: 1).padding(.horizontal, 10)
            HStack(spacing: 6) {
                if !limits.isEmpty { summary }
                Spacer(minLength: 0)
                pauseButton
            }
            .foregroundStyle(.secondary)
            .padding(.leading, 14).padding(.trailing, 10)
            .frame(height: Self.summaryHeight)
            if expanded {
                ForEach(limits, id: \.name) { limit in row(limit) }
            }
        }
    }

    private var summary: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing: 6) {
                wheel(headline)
                Text("\(headline.percent)% used").font(.caption).monospacedDigit()
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .frame(height: Self.summaryHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(headline.name): \(headline.percent)% used")
        .accessibilityLabel("Usage, \(headline.name), \(headline.percent) percent used")
    }

    private var pauseButton: some View {
        // A plain button with our own label and a native menu popped up from AppKit: a SwiftUI
        // `Menu` always draws its own monochrome label (white moon) under ours, whatever the
        // label's opacity.
        Button {
            if let view = anchor.view { PauseMenu.show(from: view, quiet: quiet) }
        } label: {
            pauseLabel
        }
        .buttonStyle(.plain)
        .help(quiet.pauseHelp)
        .accessibilityLabel("Pause pop-ups")
        .accessibilityValue(quiet.isPaused ? "On" : "Off")
        .background(AnchorView(box: anchor))
    }

    private var pauseLabel: some View {
        HStack(spacing: 4) {
            if quiet.isPaused {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    if let label = quiet.pauseLabel(at: context.date) {
                        Text(label).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            // Like a Control Center button: grey when off, violet when on.
            Image(systemName: "moon.fill").font(.system(size: 10))
                .foregroundStyle(quiet.isPaused ? AnyShapeStyle(Color.indigo) : AnyShapeStyle(.secondary))
                .frame(width: 20, height: 20)
                .background(quiet.isPaused ? AnyShapeStyle(Color.indigo.opacity(0.18)) : AnyShapeStyle(.quaternary), in: Circle())
        }
        .frame(height: Self.summaryHeight)
        .contentShape(Rectangle())
    }

    private func wheel(_ limit: UsageLimit) -> some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 2.5)
            Circle().trim(from: 0, to: CGFloat(limit.percent) / 100)
                .stroke(color(limit.percent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 11, height: 11)
    }

    private func row(_ limit: UsageLimit) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(limit.name).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(limit.percent)%").monospacedDigit()
            }
            .font(.caption)
            GeometryReader { area in
                Capsule().fill(.quaternary)
                Capsule().fill(color(limit.percent)).frame(width: area.size.width * CGFloat(limit.percent) / 100)
            }
            .frame(height: 4)
            Text(limit.resets.map { "Resets \($0)" } ?? " ").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: Self.limitHeight, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private func color(_ percent: Int) -> Color {
        percent >= 95 ? .red : percent >= 80 ? .orange : .accentColor
    }
}

/// Holds the AppKit view under the pause button, to anchor the pop-up menu on it.
final class AnchorBox {
    weak var view: NSView?
}

private struct AnchorView: NSViewRepresentable {
    let box: AnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }
}

/// The pause choices as a native menu, so it behaves like the one in the menu bar.
private enum PauseMenu {
    private final class Target: NSObject {
        let action: () -> Void

        init(_ action: @escaping () -> Void) { self.action = action }

        @objc func run() { action() }
    }

    static func show(from view: NSView, quiet: Quiet) {
        let menu = NSMenu()
        var targets: [Target] = []
        var afterMenu: (() -> Void)?

        func add(_ title: String, _ action: @escaping () -> Void) {
            let target = Target(action)
            targets.append(target)
            let item = NSMenuItem(title: title, action: #selector(Target.run), keyEquivalent: "")
            item.target = target
            menu.addItem(item)
        }

        if quiet.isPaused {
            add("Resume Pop-ups") { quiet.resume() }
            menu.addItem(.separator())
        }
        add("Pause for 30 Minutes") { quiet.pause(for: 30 * 60) }
        add("Pause for 1 Hour") { quiet.pause(for: 60 * 60) }
        add("Pause for 2 Hours") { quiet.pause(for: 2 * 60 * 60) }
        add("Pause Until 9:00") { quiet.pauseUntilNine() }
        add("Pause Until…") { afterMenu = { PauseUntilDialog.show(quiet: quiet) } }
        add("Pause Until I Resume") { quiet.pauseIndefinitely() }

        // popUp runs its own tracking loop; the targets must stay alive until it returns.
        withExtendedLifetime(targets) {
            _ = menu.popUp(positioning: nil,
                           at: NSPoint(x: view.bounds.midX, y: view.bounds.minY - 4),
                           in: view)
        }
        // A dialog can only open once the menu has closed.
        afterMenu?()
    }
}
