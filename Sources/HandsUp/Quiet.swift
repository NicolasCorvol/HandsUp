import Combine
import Foundation
import HandsUpCore

/// Pauses pop-ups for a while and snoozes single agents or whole projects. While paused or
/// snoozed, an agent stays in the list but no longer opens the window, blinks or reminds. What
/// happened meanwhile is kept and shown as soon as the pause or the snooze ends.
final class Quiet: ObservableObject {
    enum Pause: Equatable {
        case off
        case timed(until: Date)
        case indefinite
    }

    /// One duration offered for a snooze.
    struct SnoozeChoice: Identifiable {
        let id: String
        let title: String
        let end: (Date) -> Date

        static let all: [SnoozeChoice] = [
            SnoozeChoice(id: "10m", title: "10 Minutes") { $0.addingTimeInterval(10 * 60) },
            SnoozeChoice(id: "30m", title: "30 Minutes") { $0.addingTimeInterval(30 * 60) },
            SnoozeChoice(id: "1h", title: "1 Hour") { $0.addingTimeInterval(60 * 60) },
            SnoozeChoice(id: "2h", title: "2 Hours") { $0.addingTimeInterval(2 * 60 * 60) },
            SnoozeChoice(id: "tomorrow", title: "Until 9:00") { Quiet.nextNineOClock(after: $0) },
        ]
    }

    @Published private(set) var pause: Pause
    @Published private(set) var snoozedAgents: [String: Double]
    @Published private(set) var snoozedProjects: [String: Double]

    /// Called after every change: pause set or ended, snooze added, removed or expired.
    var onChange: () -> Void = {}

    private let defaults: UserDefaults
    private let now: () -> Date
    private var timer: Timer?
    private static let pausedKey = "paused"
    private static let pausedUntilKey = "pausedUntil"
    private static let snoozedAgentsKey = "snoozedAgents"
    private static let snoozedProjectsKey = "snoozedProjects"

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.defaults = defaults
        self.now = now
        snoozedAgents = (defaults.dictionary(forKey: Self.snoozedAgentsKey) as? [String: Double]) ?? [:]
        snoozedProjects = (defaults.dictionary(forKey: Self.snoozedProjectsKey) as? [String: Double]) ?? [:]
        let until = defaults.double(forKey: Self.pausedUntilKey)
        if until > 0 {
            pause = until > now().timeIntervalSince1970 ? .timed(until: Date(timeIntervalSince1970: until)) : .off
        } else {
            // The earlier version of HandsUp kept a plain on/off flag under "paused".
            pause = defaults.bool(forKey: Self.pausedKey) ? .indefinite : .off
        }
    }

    /// Checks twice a second that timed pauses and snoozes have not ended.
    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.expire() }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Pause

    var isPaused: Bool { pause != .off }

    func pause(for interval: TimeInterval) { setPause(.timed(until: now().addingTimeInterval(interval))) }
    func pause(until date: Date) { setPause(.timed(until: date)) }
    func pauseUntilNine() { setPause(.timed(until: Self.nextNineOClock(after: now()))) }
    func pauseIndefinitely() { setPause(.indefinite) }
    func resume() { guard isPaused else { return }; setPause(.off) }

    private func setPause(_ new: Pause) {
        pause = new
        switch new {
        case .off:
            defaults.set(false, forKey: Self.pausedKey)
            defaults.removeObject(forKey: Self.pausedUntilKey)
        case .indefinite:
            defaults.set(true, forKey: Self.pausedKey)
            defaults.removeObject(forKey: Self.pausedUntilKey)
        case .timed(let until):
            defaults.set(false, forKey: Self.pausedKey)
            defaults.set(until.timeIntervalSince1970, forKey: Self.pausedUntilKey)
        }
        onChange()
    }

    /// "24 min", "1 h 05" or "Paused", for the moon at the bottom of the window.
    func pauseLabel(at date: Date? = nil) -> String? {
        switch pause {
        case .off:
            return nil
        case .indefinite:
            return "Paused"
        case .timed(let until):
            let minutes = max(1, Int((until.timeIntervalSince(date ?? now()) / 60).rounded(.up)))
            return minutes < 60 ? "\(minutes) min" : String(format: "%d h %02d", minutes / 60, minutes % 60)
        }
    }

    /// "24 min left" or "until resumed", for the menu in the menu bar.
    var pauseStatus: String {
        switch pause {
        case .off:
            return ""
        case .indefinite:
            return "until resumed"
        case .timed:
            return "\(pauseLabel() ?? "") left"
        }
    }

    var pauseHelp: String {
        switch pause {
        case .off:
            return "Pause pop-ups"
        case .indefinite:
            return "Paused until you resume. Click to resume or change."
        case .timed(let until):
            return "Paused until \(Self.describe(until, now: now())). Click to resume or change."
        }
    }

    // MARK: Snooze

    /// Until when the agent itself was snoozed, ignoring its project.
    func agentSnoozeEnd(_ agent: AgentRecord, at date: Date? = nil) -> Date? {
        let current = (date ?? now()).timeIntervalSince1970
        guard let time = snoozedAgents[agent.key], time > current else { return nil }
        return Date(timeIntervalSince1970: time)
    }

    /// Until when the project was snoozed, ignoring the agents themselves.
    func projectSnoozeEnd(_ folder: String?, at date: Date? = nil) -> Date? {
        let current = (date ?? now()).timeIntervalSince1970
        guard let time = snoozedProjects[folder ?? ""], time > current else { return nil }
        return Date(timeIntervalSince1970: time)
    }

    /// Until when the agent is silent, whether by itself or with its project.
    func snoozeEnd(for agent: AgentRecord, at date: Date? = nil) -> Date? {
        [agentSnoozeEnd(agent, at: date), projectSnoozeEnd(agent.folder, at: date)].compactMap { $0 }.max()
    }

    func isSnoozed(_ agent: AgentRecord, at date: Date? = nil) -> Bool {
        snoozeEnd(for: agent, at: date) != nil
    }

    func snooze(_ agent: AgentRecord, until date: Date) {
        snoozedAgents[agent.key] = date.timeIntervalSince1970
        saveSnoozes()
        onChange()
    }

    func unsnooze(_ agent: AgentRecord) {
        guard snoozedAgents[agent.key] != nil else { return }
        snoozedAgents[agent.key] = nil
        saveSnoozes()
        onChange()
    }

    func snooze(project folder: String?, until date: Date) {
        snoozedProjects[folder ?? ""] = date.timeIntervalSince1970
        saveSnoozes()
        onChange()
    }

    func unsnooze(project folder: String?) {
        guard snoozedProjects[folder ?? ""] != nil else { return }
        snoozedProjects[folder ?? ""] = nil
        saveSnoozes()
        onChange()
    }

    func snoozeHelp(for agent: AgentRecord) -> String? {
        guard let until = snoozeEnd(for: agent) else { return nil }
        return "Snoozed until \(Self.describe(until, now: now()))"
    }

    func projectSnoozeHelp(_ folder: String?) -> String? {
        guard let until = projectSnoozeEnd(folder) else { return nil }
        return "Project snoozed until \(Self.describe(until, now: now()))"
    }

    private func saveSnoozes() {
        defaults.set(snoozedAgents, forKey: Self.snoozedAgentsKey)
        defaults.set(snoozedProjects, forKey: Self.snoozedProjectsKey)
    }

    // MARK: Expiry

    /// Ends a timed pause and snoozes that are over. Called by the timer, and by the tests.
    func expire(at date: Date? = nil) {
        let current = (date ?? now()).timeIntervalSince1970
        var changed = false
        if case .timed(let until) = pause, until.timeIntervalSince1970 <= current {
            pause = .off
            defaults.set(false, forKey: Self.pausedKey)
            defaults.removeObject(forKey: Self.pausedUntilKey)
            changed = true
        }
        for (key, until) in snoozedAgents where until <= current {
            snoozedAgents[key] = nil
            changed = true
        }
        for (key, until) in snoozedProjects where until <= current {
            snoozedProjects[key] = nil
            changed = true
        }
        guard changed else { return }
        saveSnoozes()
        onChange()
    }

    // MARK: Dates

    /// The next 9:00 after `date`, in the current time zone: today if 9:00 has not passed yet,
    /// otherwise tomorrow.
    static func nextNineOClock(after date: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        if today > date { return today }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(24 * 60 * 60)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    /// Reads a time of day such as "14", "14h", "14h30", "14:30" or "1430" and returns the next
    /// time it occurs: today if it is still to come, otherwise tomorrow.
    static func nextTime(from text: String, after date: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let (hour, minute) = time(from: text) else { return nil }
        if let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date), today > date {
            return today
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(24 * 60 * 60)
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: tomorrow)
    }

    /// "14h30" -> (14, 30). Accepts "14", "14h", "14h30", "14 h 30", "14:30", "14.30", "14h5" and,
    /// without a separator, "1430" and "930". Hours go from 0 to 23, in 24-hour time.
    static func time(from text: String) -> (hour: Int, minute: Int)? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        cleaned.removeAll { $0 == " " || $0 == "\t" }
        if cleaned.hasSuffix("min") { cleaned.removeLast(3) }
        if cleaned.hasSuffix("m") { cleaned.removeLast() }
        guard !cleaned.isEmpty else { return nil }
        cleaned = cleaned.replacingOccurrences(of: "h", with: ":")
            .replacingOccurrences(of: ".", with: ":")
        let parts = cleaned.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        let hourText: String
        let minuteText: String
        switch parts.count {
        case 1:
            let digits = parts[0]
            guard digits.allSatisfy(isDigit) else { return nil }
            if digits.count <= 2 {
                hourText = digits
                minuteText = "0"
            } else if digits.count <= 4 {
                hourText = String(digits.dropLast(2))
                minuteText = String(digits.suffix(2))
            } else {
                return nil
            }
        case 2:
            hourText = parts[0]
            minuteText = parts[1]
            guard !hourText.isEmpty, hourText.count <= 2, minuteText.count <= 2,
                  hourText.allSatisfy(isDigit), minuteText.allSatisfy(isDigit) else { return nil }
        default:
            return nil
        }
        guard let hour = Int(hourText), let minute = Int(minuteText.isEmpty ? "0" : minuteText),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }

    private static func isDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }

    /// "14:30", "tomorrow at 09:00" or "25 Dec, 09:00".
    static func describe(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow at \(time)"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
