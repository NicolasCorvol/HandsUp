import HandsUpCore
import SwiftUI

struct AgentList: View {
    private static let headerHeight: CGFloat = 20
    private static let rowHeight: CGFloat = 38
    private static let foldedRowHeight: CGFloat = 22
    /// Room at the right of each row for its fold arrow.
    fileprivate static let arrowWidth: CGFloat = 16
    private static let padding: CGFloat = 6
    private static let gap: CGFloat = 9
    /// Around the card of an agent that asks for something: its margin, its padding and, below, the gap.
    private static let cardMargin: CGFloat = 4
    private static let cardPadding: CGFloat = 6
    private static let cardExtra: CGFloat = cardPadding + 4
    /// How far the round button sticks out of the top left corner.
    private static let overhang: CGFloat = 6
    /// The window is as wide as its longest title, within these limits.
    private static let textWidth: ClosedRange<CGFloat> = 132...180

    static func size(_ groups: [AgentGroup], approvals: Approvals = Approvals(), branches: [String: String] = [:], limits: [UsageLimit], preferences: AgentPreferences, layout: PanelLayout, quiet: Quiet) -> CGSize {
        let agents = groups.flatMap(\.agents)
        let count = CGFloat(max(agents.count, 1))
        let groupCount = CGFloat(max(groups.count, 1))
        if layout.tucked {
            let length = count * rowHeight + (groupCount - 1) * gap + padding
            let thickness = Face.size + 2 * padding
            return layout.edge.isHorizontal ? CGSize(width: length, height: thickness) : CGSize(width: thickness, height: length)
        }
        let folding = preferences.folding
        let visible = agents.filter { !folding.isHidden($0) }
        let rows = agents.isEmpty ? rowHeight
            : visible.reduce(0) { $0 + (folding.isFolded($1) ? foldedRowHeight : rowHeight) }

        func width(_ text: String, _ style: NSFont.TextStyle) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: NSFont.preferredFont(forTextStyle: style)]).width
        }
        let titles = visible.map { agent -> CGFloat in
            // A snoozed row has a small moon before its fold arrow.
            let badge: CGFloat = quiet.isSnoozed(agent) ? 16 : 0
            guard folding.isFolded(agent) else {
                // The number of tasks makes the state longer than a short title.
                let state = agent.isAwaitingTasks ? [agent.label, agent.duration(at: Date())].compactMap { $0 }.joined(separator: " · ") : ""
                return max(width(preferences.title(for: agent), .callout), width(state, .caption1)) + badge
            }
            // A folded row has its title and state side by side, and no character.
            let state = [agent.shortLabel, agent.duration(at: Date())].compactMap { $0 }.joined(separator: " · ")
            return width(preferences.title(for: agent), .caption1) + width(state, .caption1) + 20 - Face.size + badge
        }
        // A folded project's header also has to fit; it starts left of the titles.
        let headers = groups.map { group in
            let branch = group.folder.flatMap { branches[$0] } ?? ""
            let folded = folding.isFolded(project: group.id) ? summary(of: group, folding) : ""
            let badge: CGFloat = quiet.projectSnoozeEnd(group.folder) != nil ? 12 : 0
            return width(group.name + branch + folded, .headline) - Face.size + badge
        }
        let longest = (titles + headers).max() ?? 0
        var text = layout.renaming != nil ? textWidth.upperBound : min(max(ceil(longest) + 2, textWidth.lowerBound), textWidth.upperBound)
        let asked = visible.filter { !folding.isFolded($0) }.compactMap { approvals.of($0) }
        let boxes = asked.reduce(0) {
            $0 + ApprovalBox.height($1.request, expanded: layout.expanded.contains($1.ticket)) + cardExtra
        }
        // A command or a question needs more room than a title.
        if asked.contains(where: { layout.expanded.contains($0.ticket) }) {
            let narrowest = ApprovalBox.width + 2 * (cardMargin + cardPadding) - (3 * padding + Face.size + 8 + arrowWidth)
            text = max(text, narrowest)
        }
        return CGSize(width: 2 * overhang + 3 * padding + Face.size + 8 + text + arrowWidth,
                      height: overhang + groupCount * headerHeight + rows + boxes + padding
                          + UsageFooter.height(limits, expanded: layout.showingUsage))
    }

    /// What a folded project says about its hidden agents, such as "2 working, 1 done".
    static func summary(of group: AgentGroup, _ folding: Folding) -> String {
        let hidden = group.agents.filter(folding.isHidden)
        let counts = AgentStatus.allCases.flatMap { status -> [(Int, String)] in
            let all = hidden.filter { $0.state == status }
            let awaiting = all.filter(\.isAwaitingTasks).count
            return [(awaiting, "replied"), (all.count - awaiting, status.label.lowercased())]
        }
        return counts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }

    @ObservedObject var store: AgentStore
    @ObservedObject var preferences: AgentPreferences
    @ObservedObject var layout: PanelLayout
    @ObservedObject var quiet: Quiet
    var toggle: () -> Void

    var body: some View {
        Group {
            if layout.tucked { strip } else { list }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: layout.tucked ? .center : .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding([.top, .horizontal], layout.tucked ? 0 : Self.overhang)
        .overlay(alignment: .topLeading) { if !layout.tucked { tuckButton } }
        .overlay(alignment: .topTrailing) { if !layout.tucked { quitButton } }
    }

    // MARK: Strip of heads

    private var strip: some View {
        let horizontal = layout.edge.isHorizontal
        let stack = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        // The window handles the mouse itself, to tell a click from a drag. The button is here for
        // VoiceOver.
        return Button(action: toggle) {
            stack {
                if store.agents.isEmpty { Face(creature: .all[0], color: AgentColor.all[0], status: .idle) }
                ForEach(Array(store.groups.enumerated()), id: \.element.id) { index, group in
                    if index > 0 {
                        Rectangle().fill(.quaternary)
                            .frame(width: horizontal ? 1 : 26, height: horizontal ? 26 : 1)
                            .frame(width: horizontal ? Self.gap : nil, height: horizontal ? nil : Self.gap)
                    }
                    ForEach(group.agents) { agent in
                        Face(creature: preferences.creature(for: group.folder), color: preferences.color(for: agent),
                             status: agent.state, awaiting: agent.isAwaitingTasks, since: agent.since,
                             animated: !quiet.isSnoozed(agent))
                            .frame(width: horizontal ? Self.rowHeight : nil, height: horizontal ? nil : Self.rowHeight)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show agents")
    }

    // MARK: Rows

    private var list: some View {
        VStack(spacing: 0) {
            if store.agents.isEmpty {
                Color.clear.frame(height: Self.headerHeight)
                Text("No agent running").font(.callout).foregroundStyle(.secondary).frame(height: Self.rowHeight)
            }
            ForEach(store.groups) { group in
                header(group)
                ForEach(group.agents.filter { !preferences.folding.isHidden($0) }) { agent in
                    if preferences.folding.isFolded(agent) {
                        FoldedRow(agent: agent, title: preferences.title(for: agent), quiet: quiet, open: { store.open(agent) },
                                  unfold: { preferences.toggleFold(agent) })
                            .frame(height: Self.foldedRowHeight)
                            .overlay(alignment: .trailing) {
                                FoldArrow(symbol: "chevron.right", label: "Unfold") { preferences.toggleFold(agent) }
                            }
                            .contextMenu {
                                Button("Unfold") { preferences.toggleFold(agent) }
                                // A folded row has no room for the text field.
                                Button("Rename…") {
                                    preferences.toggleFold(agent)
                                    layout.renaming = agent.key
                                }
                                Divider()
                                SnoozeMenu(agent: agent, quiet: quiet)
                                if agent.pid != nil {
                                    Divider()
                                    Button("End Session") { store.end(agent) }
                                }
                            }
                    } else {
                        if let approval = store.approvals.of(agent) {
                            card(agent, approval)
                        } else {
                            row(agent)
                        }
                    }
                }
            }
            UsageFooter(limits: store.limits, expanded: $layout.showingUsage, quiet: quiet)
        }
    }

    /// A click folds or unfolds the project.
    private func header(_ group: AgentGroup) -> some View {
        let folded = preferences.folding.isFolded(project: group.id)
        // The second click of a double click would undo the first.
        return Button { if (NSApp.currentEvent?.clickCount ?? 1) < 2 { preferences.toggleFold(group) } } label: {
            HStack(spacing: 4) {
                Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 7, weight: .bold)).frame(width: 8)
                Text(group.name).fontWeight(.semibold).layoutPriority(1)
                if let branch = group.folder.flatMap({ store.branches[$0] }) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 8))
                    Text(branch).truncationMode(.middle)
                }
                if folded { Text(Self.summary(of: group, preferences.folding)).foregroundStyle(.tertiary) }
                if let help = quiet.projectSnoozeHelp(group.folder) {
                    Image(systemName: "moon.fill").font(.system(size: 8)).foregroundStyle(.indigo).help(help)
                }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            .padding(.leading, 8).padding(.trailing, 26)
            .frame(maxWidth: .infinity, minHeight: Self.headerHeight, maxHeight: Self.headerHeight, alignment: .bottomLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(group.folder ?? "")
        .contextMenu {
            CreatureMenu(folder: group.folder, preferences: preferences)
            Divider()
            ProjectSnoozeMenu(folder: group.folder, quiet: quiet)
        }
    }

    private func card(_ agent: AgentRecord, _ approval: PendingApproval) -> some View {
        let expanded = layout.expanded.contains(approval.ticket)
        return VStack(spacing: 0) {
            row(agent)
            ApprovalBox(request: approval.request, expanded: expanded,
                        toggle: { layout.expanded.formSymmetricDifference([approval.ticket]) },
                        answer: { store.answer(approval, $0) })
                // A new request starts again with its buttons off.
                .id(approval.ticket)
                .frame(height: ApprovalBox.height(approval.request, expanded: expanded), alignment: .top)
                .padding(.horizontal, Self.cardPadding)
        }
        .padding(.bottom, Self.cardPadding)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
        .padding(.horizontal, Self.cardMargin)
        .padding(.bottom, Self.cardExtra - Self.cardPadding)
    }

    private func row(_ agent: AgentRecord) -> some View {
        AgentRow(agent: agent, preferences: preferences, layout: layout, quiet: quiet, open: { store.open(agent) },
                 foldFinished: { preferences.foldFinished(store.agents) },
                 end: { store.end(agent) })
            .frame(height: Self.rowHeight)
            // Over the row rather than inside it, so that it does not also open the conversation.
            .overlay(alignment: .topTrailing) {
                FoldArrow(symbol: "chevron.down", label: "Fold") { preferences.toggleFold(agent) }
            }
    }

    private var quitButton: some View {
        CornerButton(symbol: "xmark", label: "Quit HandsUp", help: "Quit HandsUp") { NSApp.terminate(nil) }
    }

    private var tuckButton: some View {
        CornerButton(symbol: layout.edge.arrow, label: "Tuck away",
                     help: "Tuck away. Comes back when an agent finishes or needs you.", action: toggle)
    }
}

/// Sits on a corner of the window, like the close button of a macOS notification.
private struct CornerButton: View {
    var symbol: String
    var label: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold))
                .frame(width: 18, height: 18)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.quaternary))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(label)
    }
}

private extension ScreenEdge {
    var arrow: String {
        switch self {
        case .left: return "chevron.left"
        case .right: return "chevron.right"
        case .top: return "chevron.up"
        case .bottom: return "chevron.down"
        }
    }
}

private struct AgentRow: View {
    var agent: AgentRecord
    @ObservedObject var preferences: AgentPreferences
    @ObservedObject var layout: PanelLayout
    @ObservedObject var quiet: Quiet
    var open: () -> Void
    var foldFinished: () -> Void
    var end: () -> Void
    @State private var hovered = false

    var body: some View {
        if layout.renaming == agent.key {
            content { TitleField(agent: agent, preferences: preferences) { layout.renaming = nil } }
        } else {
            Button(action: open) {
                content { Text(preferences.title(for: agent)).lineLimit(1) }
                    .background(hovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help(preferences.title(for: agent))
            .contextMenu {
                Button("Fold") { preferences.toggleFold(agent) }
                Button("Fold All Finished") { foldFinished() }
                Button("Rename…") { layout.renaming = agent.key }
                Divider()
                Menu("Colour") { ColorMenu(agent: agent, preferences: preferences) }
                Menu("Character for the Whole Project") {
                    CreatureMenu(folder: agent.folder, preferences: preferences)
                }
                Divider()
                SnoozeMenu(agent: agent, quiet: quiet)
                if agent.pid != nil {
                    Divider()
                    Button("End Session", action: end)
                }
            }
        }
    }

    private func content(@ViewBuilder title: () -> some View) -> some View {
        HStack(spacing: 8) {
            Face(creature: preferences.creature(for: agent.folder), color: preferences.color(for: agent),
                 status: agent.state, awaiting: agent.isAwaitingTasks, since: agent.since,
                 animated: !quiet.isSnoozed(agent))
            VStack(alignment: .leading, spacing: 1) {
                title().font(.callout)
                StatusLine(agent: agent)
            }
            Spacer(minLength: 0)
            if quiet.isSnoozed(agent) {
                Image(systemName: "moon.fill").font(.system(size: 8)).foregroundStyle(.indigo)
                    .help(quiet.snoozeHelp(for: agent) ?? "Snoozed")
                    .accessibilityLabel("Snoozed")
            }
        }
        .padding(.leading, 6).padding(.trailing, 6 + AgentList.arrowWidth)
        .frame(maxHeight: .infinity)
    }
}

private struct FoldArrow: View {
    var symbol: String
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold))
                .frame(width: AgentList.arrowWidth, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tertiary)
        .padding(.trailing, 6)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A folded agent: title and state on one line, no character. A click opens the conversation, a
/// double click unfolds.
private struct FoldedRow: View {
    var agent: AgentRecord
    var title: String
    @ObservedObject var quiet: Quiet
    var open: () -> Void
    var unfold: () -> Void
    @State private var hovered = false
    @State private var pending: DispatchWorkItem?

    /// Opening waits long enough to know that no second click is coming.
    private func clicked() {
        pending?.cancel()
        if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { return unfold() }
        let work = DispatchWorkItem(block: open)
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }

    var body: some View {
        Button(action: clicked) {
            HStack(spacing: 6) {
                Text(title).font(.caption).lineLimit(1)
                Spacer(minLength: 0)
                if quiet.isSnoozed(agent) {
                    Image(systemName: "moon.fill").font(.system(size: 8)).foregroundStyle(.indigo)
                        .help(quiet.snoozeHelp(for: agent) ?? "Snoozed")
                        .accessibilityLabel("Snoozed")
                }
                StatusLine(agent: agent, short: true).fixedSize()
            }
            .padding(.leading, 20).padding(.trailing, 8 + AgentList.arrowWidth)
            .frame(maxHeight: .infinity)
            .background(hovered ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(title)
    }
}

/// The state and for how long it has lasted.
private struct StatusLine: View {
    var agent: AgentRecord
    var short = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            Text([short ? agent.shortLabel : agent.label, agent.duration(at: context.date)].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).lineLimit(1)
                .foregroundStyle(agent.state.needsYou ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
    }
}

/// Return or a click elsewhere keeps the new title, Escape does not.
private struct TitleField: View {
    var agent: AgentRecord
    var preferences: AgentPreferences
    var close: () -> Void
    @State private var text = ""
    @State private var cancelled = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField(agent.title, text: $text)
            .textFieldStyle(.plain)
            .focused($focused)
            .onAppear {
                text = preferences.title(for: agent)
                DispatchQueue.main.async { focused = true }
            }
            .onSubmit(save)
            // Closing takes the keyboard away, which would otherwise save.
            .onExitCommand {
                cancelled = true
                close()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in save() }
    }

    private func save() {
        guard !cancelled else { return }
        preferences.rename(agent, to: text)
        close()
    }
}

/// Right-click on a project's name or on an agent: choose the project's creature.
private struct CreatureMenu: View {
    var folder: String?
    var preferences: AgentPreferences

    var body: some View {
        Button("Automatic") { preferences.choose(nil, for: folder) }
        Divider()
        ForEach(Creature.all) { creature in
            Button { preferences.choose(creature, for: folder) } label: {
                Label { Text(creature.id) } icon: { Image(nsImage: Self.icons[creature.id] ?? NSImage()) }
            }
            .labelStyle(.titleAndIcon)
        }
    }

    @MainActor private static let icons: [String: NSImage] = Dictionary(uniqueKeysWithValues: Creature.all.compactMap { creature in
        let renderer = ImageRenderer(content: Face(creature: creature, color: AgentColor.all[0], status: .done))
        renderer.scale = 2
        return renderer.nsImage.map { (creature.id, $0) }
    })
}

/// Right-click on an agent: silence it for a while.
private struct SnoozeMenu: View {
    var agent: AgentRecord
    @ObservedObject var quiet: Quiet

    var body: some View {
        Menu("Snooze") {
            if quiet.agentSnoozeEnd(agent) != nil {
                Button("Cancel Snooze") { quiet.unsnooze(agent) }
                Divider()
            } else if let until = quiet.projectSnoozeEnd(agent.folder) {
                Button("Snoozed with project until \(Quiet.describe(until))") {}.disabled(true)
                Divider()
            }
            ForEach(Quiet.SnoozeChoice.all) { choice in
                Button(choice.title) { quiet.snooze(agent, until: choice.end(Date())) }
            }
        }
    }
}

/// Right-click on a project's name: silence all its agents for a while.
private struct ProjectSnoozeMenu: View {
    var folder: String?
    @ObservedObject var quiet: Quiet

    var body: some View {
        Menu("Snooze Project") {
            if quiet.projectSnoozeEnd(folder) != nil {
                Button("Cancel Snooze") { quiet.unsnooze(project: folder) }
                Divider()
            }
            ForEach(Quiet.SnoozeChoice.all) { choice in
                Button(choice.title) { quiet.snooze(project: folder, until: choice.end(Date())) }
            }
        }
    }
}

/// Right-click on an agent: choose the colour of its conversation.
private struct ColorMenu: View {
    var agent: AgentRecord
    var preferences: AgentPreferences

    var body: some View {
        Button("Automatic") { preferences.chooseColor(nil, for: agent) }
        Divider()
        ForEach(AgentColor.all.indices, id: \.self) { index in
            Button { preferences.chooseColor(index, for: agent) } label: {
                Label { Text(AgentColor.names[index]) } icon: { Image(nsImage: Self.dots[index]) }
            }
            .labelStyle(.titleAndIcon)
        }
    }

    @MainActor private static let dots: [NSImage] = AgentColor.all.map { color in
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(color).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }
}

extension AgentRecord {
    /// Such as "Replied · 1 agent · 2 tasks".
    var label: String {
        guard isAwaitingTasks else { return state.label }
        let total = background ?? 0
        let agents = min(max(backgroundAgents ?? 0, 0), total)
        let parts = [(agents, "agent"), (total - agents, "task")].filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        return (["Replied"] + parts).joined(separator: " · ")
    }
    var shortLabel: String { isAwaitingTasks ? label : state.shortLabel }

    /// "4 min" or "2 h 05". Nothing under a minute, or when there is nothing to time.
    func duration(at date: Date) -> String? {
        guard state != .idle, state != .unknown, since > 0 else { return nil }
        let minutes = Int(date.timeIntervalSince1970 - since) / 60
        if minutes < 1 { return nil }
        return minutes < 60 ? "\(minutes) min" : String(format: "%d h %02d", minutes / 60, minutes % 60)
    }
}

private extension AgentStatus {
    var shortLabel: String {
        switch self {
        case .needsApproval: return "Approval"
        case .asking: return "Question"
        default: return label
        }
    }

    var label: String {
        switch self {
        case .needsApproval: return "Needs approval"
        case .asking: return "Has a question"
        case .working: return "Working"
        case .done: return "Done"
        case .idle: return "Ready"
        case .unknown: return "Unknown state"
        }
    }
}
