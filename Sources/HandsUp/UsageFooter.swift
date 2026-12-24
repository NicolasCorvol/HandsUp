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
    @AppStorage(PanelController.pausedKey) private var paused = false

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
        Button { paused.toggle() } label: {
            // Like a Control Center button: grey when off, violet when on.
            Image(systemName: "moon.fill").font(.system(size: 10))
                .foregroundStyle(paused ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: 20, height: 20)
                .background(paused ? AnyShapeStyle(Color.indigo) : AnyShapeStyle(.quaternary), in: Circle())
            .frame(height: Self.summaryHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(paused ? "Paused: the window no longer opens by itself." : "Pause pop-ups")
        .accessibilityLabel("Pause pop-ups")
        .accessibilityValue(paused ? "On" : "Off")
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
