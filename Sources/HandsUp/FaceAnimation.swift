import Foundation
import HandsUpCore

/// Pixel frames shared by every creature. A frame is derived from the clock, so rebuilding a row
/// does not restart its gesture.
enum FaceAnimation {
    static let stepDuration = 0.25
    static let loopSteps = 16
    static let joySteps = 11

    struct Frame {
        var plant: (Creature.Plant) -> [String]
        var overlays: [[String]]
        var airborne = false

        func layers(for creature: Creature) -> [[String]] {
            let layers = [plant(creature.plant) + creature.body] + overlays
            return airborne ? layers.map { Array($0.dropFirst()) } : layers
        }
    }

    static func step(status: AgentStatus, awaiting: Bool, since: Double, at date: Date) -> Int? {
        let milliseconds = date.timeIntervalSince1970 * 1_000
        if awaiting && status == .done {
            return Int(milliseconds / (stepDuration * 1_000)) % loopSteps
        }
        switch status {
        case .working, .needsApproval, .asking:
            return Int(milliseconds / (stepDuration * 1_000)) % loopSteps
        case .done where !awaiting && since > 0:
            let elapsed = milliseconds - since * 1_000
            return (-1_000..<Double(joySteps) * stepDuration * 1_000).contains(elapsed)
                ? max(0, Int(elapsed / (stepDuration * 1_000))) : nil
        default:
            return nil
        }
    }

    private static func at(_ row: Int, _ rows: String...) -> [String] {
        Array(repeating: "", count: row) + rows
    }

    private static let resting = at(7, ".#..........#.", "#............#")
    private static let leftUp = at(6, "#.............", ".#..........#.", ".............#")
    private static let rightUp = at(6, ".............#", ".#..........#", "#.............")
    private static let open = at(7, "....o....o....", "....o....o....")
    private static let shut = at(8, "....o....o....")
    private static let lookingUp = at(6, "....o....o....", "....o....o....")
    private static let waveOut = at(3, ".............#", ".............#", "............##")
    private static let waveIn = at(2, "............#.", "............#.", "............#.", "............#.")
    private static let exclamation = at(0, "M.............", "M.............", "M.............", "", "M.............")
    private static let wide = at(6, "....oo..oo....", "....oo..oo....")
    private static let shouting = at(9, "......oo......", "......oo......")
    private static let question = at(0, "MM............", "..M...........", ".M............", "", "M.............")
    private static let ahead = at(5, ".........o....", "....o....o....", "....o.........")
    private static let aside = at(5, "........o.....", "...o....o.....", "...o..........")
    private static let mouth = at(9, "......oo......")
    private static let armsUp = at(3, "#............#", "#............#", "##..........##")
    private static let joy = at(6, "....o....o....", "...o.o..o.o...", "...R......R...", ".....oooo.....", "......oo......")

    static func frame(status: AgentStatus, step: Int) -> Frame {
        switch status {
        case .working:
            return Frame(plant: step / 2 % 2 == 0 ? { $0.growing } : { $0.swaying },
                         overlays: [step >= 12 ? resting : step % 2 == 0 ? leftUp : rightUp,
                                    step >= 12 ? lookingUp : step == 5 ? shut : open])
        case .needsApproval:
            return Frame(plant: { $0.growing }, overlays: [step % 2 == 0 ? waveOut : waveIn, wide,
                         step % 4 < 2 ? shouting : mouth] + (step % 4 < 3 ? [exclamation] : []))
        case .asking:
            return Frame(plant: { $0.growing }, overlays: [step / 2 % 2 == 0 ? waveOut : waveIn,
                         question, step / 4 % 2 == 0 ? ahead : aside, mouth])
        default:
            return Frame(plant: step < 7 ? { $0.bud } : step < 9 ? { $0.opening } : { $0.flowering },
                         overlays: [step < 6 && step % 2 == 0 ? resting : armsUp, joy],
                         airborne: step < 6 && step % 2 == 1)
        }
    }
}
