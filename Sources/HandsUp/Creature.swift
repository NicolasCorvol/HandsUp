import HandsUpCore
import SwiftUI

/// The built-in characters: one per project. The plant on their head reacts to the agent's state.
/// Each is a head and a body, together 14 × 14 cells; `Face` adds the arms, the eyes and the mouth.
/// To add one, keep columns 3 to 10 filled on rows 5 to 9 (that is where the face goes) and leave
/// the top left corner empty (that is where `!` and `?` go).
///
/// `#` the agent's colour, `L` leaf, `R` petal, `Y` heart of a flower, `.` nothing.
struct Creature: Identifiable {
    var id: String
    var plant: Plant
    /// Rows 3 to 13.
    var body: [String]

    /// Rows 0 to 2.
    struct Plant {
        var growing: [String]
        var flowering: [String]
        var wilted: [String]
        var swaying: [String]
        var bud: [String]
        var opening: [String]
    }

    static func named(_ id: String?) -> Creature? { all.first { $0.id == id } }

    func pixels(for status: AgentStatus) -> [String] {
        switch status {
        case .working, .needsApproval, .asking: return plant.growing + body
        case .done: return plant.flowering + body
        case .idle, .unknown: return plant.wilted + body
        }
    }

    private static let sprout = Plant(
        growing: ["......LL......", ".....LL.......", "......L......."],
        flowering: [".....R.R......", "......Y.......", ".....RLR......"],
        wilted: ["..............", ".....LLL......", "......L.L....."],
        swaying: [".....LL.......", "......LL......", "......L......."],
        bud: ["..............", "......R.......", "......L......."],
        opening: ["......R.......", ".....RYR......", "......L......."])

    private static let leaves = Plant(
        growing: ["....L..L..L...", "....LL.L.LL...", ".....LLLL....."],
        flowering: ["...R.R..R.R...", "....Y.LL.Y....", "...RLRLLRLR..."],
        wilted: ["..............", "...LL....LL...", "....LLLLLL...."],
        swaying: ["...L..L..L....", "...LL.L.LL....", ".....LLLL....."],
        bud: ["..............", "....R....R....", "....LLLLLL...."],
        opening: ["....R....R....", "...RYR..RYR...", "....LLLLLL...."])

    static let all: [Creature] = [
        Creature(id: "Sprout Ghost", plant: sprout, body: [
            "....######....", "...########...", "..##########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "..##########..", "..##########..", "..##.####.##..", "..#...##...#.."]),
        Creature(id: "Sprout", plant: sprout, body: [
            "...########...", "..##########..", "..##########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "..##########..", "...########...", "...##....##...", ".............."]),
        Creature(id: "Plant Spirit", plant: sprout, body: [
            "....######....", "...########...", "..##########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "..#########...", "...#######....", ".....####.....", ".......##....."]),
        Creature(id: "Jelly", plant: sprout, body: [
            "....######....", "...########...", "..##########..", "..##########..", "..##########..", "..##########..",
            "..##########..", "..##########..", ".############.", ".############.", ".............."]),
        Creature(id: "Turnip", plant: leaves, body: [
            "...########...", "..##########..", "..##########..", "..##########..", "..##########..", "..##########..",
            "...########...", "....######....", ".....####.....", "......##......", "......#......."]),
    ]
}

/// The colours that tell apart the conversations of a project. No orange: it means "needs you".
enum AgentColor {
    static let all: [Color] = [
        Color(red: 0.36, green: 0.72, blue: 0.68), Color(red: 0.58, green: 0.55, blue: 0.90),
        Color(red: 0.93, green: 0.56, blue: 0.70), Color(red: 0.42, green: 0.66, blue: 0.92),
        Color(red: 0.90, green: 0.80, blue: 0.50), Color(red: 0.68, green: 0.70, blue: 0.75),
    ]
    /// In the same order, for the menu.
    static let names = ["Teal", "Violet", "Pink", "Blue", "Sand", "Grey"]
}
