import HandsUpCore
import SwiftUI

/// A creature in the pose that matches the agent's state.
struct Face: View {
    static let size: CGFloat = 35 // 14 cells of 2.5 points: whole pixels on a Retina screen

    var creature: Creature
    var color: Color
    var status: AgentStatus
    /// Done answering, with tasks still running: one hand up.
    var awaiting = false

    var body: some View {
        Canvas { context, _ in
            draw(creature.pixels(for: awaiting ? .working : status), in: context)
            draw(pose, in: context)
        }
        .frame(width: Self.size, height: Self.size)
        .opacity(status == .idle || status == .unknown ? 0.55 : 1)
        .accessibilityHidden(true)
    }

    private func draw(_ pixels: [String], in context: GraphicsContext) {
        let cell = Self.size / 14
        for (y, row) in pixels.enumerated() {
            for (x, character) in row.enumerated() {
                guard let color = color(of: character) else { continue }
                let square = CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)
                context.fill(Path(square), with: .color(color), style: FillStyle(antialiased: false))
            }
        }
    }

    private func color(of character: Character) -> Color? {
        switch character {
        case "#": return color
        case "L": return Color(red: 0.40, green: 0.70, blue: 0.30)
        case "R": return Color(red: 0.94, green: 0.38, blue: 0.48)
        case "Y": return Color(red: 1, green: 0.83, blue: 0.30)
        case "o": return Color(white: 0.12)
        case "M": return .orange
        default: return nil
        }
    }

    /// Arms (`#`), eyes and mouth (`o`), cheeks (`R`) and mark (`M`), drawn over the body.
    private var pose: [String] {
        if awaiting { return [
            "", "", "",
            ".............#",
            ".............#",
            "............##",
            "....o....o....",
            "....o....o....",
            ".#............",
            "#....o..o.....",
            "......oo......",
        ] }
        switch status {
        case .working: return [
            "", "", "", "", "", "", "",
            ".#..o....o..#.",
            "#...o....o...#",
        ]
        case .needsApproval: return [
            "M.............",
            "M.............",
            "M.............",
            ".............#",
            "M............#",
            "............##",
            "....oo..oo....",
            "....oo..oo....",
            "",
            "......oo......",
            "......oo......",
        ]
        case .asking: return [
            "MM............",
            "..M...........",
            ".M............",
            ".............#",
            "M............#",
            ".........o..##",
            "....o....o....",
            "....o.........",
            "",
            "......oo......",
        ]
        case .done: return [
            "", "", "",
            "#............#",
            "#............#",
            "##..........##",
            "....o....o....",
            "...o.o..o.o...",
            "...R......R...",
            ".....oooo.....",
            "......oo......",
        ]
        case .idle, .unknown: return [
            "", "", "", "", "", "", "",
            "...ooo..ooo...",
            ".#..........#.",
            "#............#",
        ]
        }
    }
}
