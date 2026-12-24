import Foundation
import HandsUpCore
import SwiftUI

/// What the user changed (the creature of a project, the title and colour of an agent) and the automatic colour of each agent. Kept
/// by the app only; the conversation itself is not modified.
final class AgentPreferences: ObservableObject {
    @Published private var titles: [String: String]
    @Published private(set) var folding: Folding
    var onChange: () -> Void = {}
    private static let foldingKey = "folding"
    private static let titlesKey = "titles"

    @Published private var chosen: [String: String]
    private var automatic: [String: String] = [:]
    private var colors: [String: Int] = [:]
    @Published private var chosenColors: [String: Int]
    private static let colorsKey = "colors"
    private static let key = "creatures"

    init() {
        folding = UserDefaults.standard.data(forKey: Self.foldingKey)
            .flatMap { try? JSONDecoder().decode(Folding.self, from: $0) } ?? Folding()
        chosen = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        titles = UserDefaults.standard.dictionary(forKey: Self.titlesKey) as? [String: String] ?? [:]
        chosenColors = UserDefaults.standard.dictionary(forKey: Self.colorsKey) as? [String: Int] ?? [:]
    }

    func toggleFold(_ agent: AgentRecord) {
        folding.toggle(agent)
        saveFolding()
        onChange()
    }

    func toggleFold(_ group: AgentGroup) {
        folding.toggle(project: group.id, agents: group.agents)
        saveFolding()
        onChange()
    }

    func foldFinished(_ agents: [AgentRecord]) {
        folding.foldFinished(agents)
        saveFolding()
        onChange()
    }

    /// Called when the agents change, before the window is laid out again.
    func unfoldChanged(_ agents: [AgentRecord]) {
        var updated = folding
        updated.update(agents)
        guard updated != folding else { return }
        folding = updated
        saveFolding()
    }

    private func saveFolding() {
        UserDefaults.standard.set(try? JSONEncoder().encode(folding), forKey: Self.foldingKey)
    }

    func title(for agent: AgentRecord) -> String { titles[agent.key] ?? agent.title }

    /// An empty title goes back to the original one.
    func rename(_ agent: AgentRecord, to text: String) {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        titles[agent.key] = title.isEmpty || title == agent.title ? nil : title
        UserDefaults.standard.set(titles, forKey: Self.titlesKey)
        onChange()
    }

    /// The creature chosen for the project, else one that no other project on screen is using.
    func creature(for folder: String?) -> Creature {
        let project = folder ?? ""
        return Creature.named(chosen[project]) ?? Creature.named(automatic[project]) ?? Creature.all[0]
    }

    /// The colour chosen for the conversation, else one that differs from the others of its project, as
    /// long as there are enough colours.
    func color(for agent: AgentRecord) -> Color { AgentColor.all[colorIndex(agent.key) ?? 0] }

    private func colorIndex(_ key: String) -> Int? {
        chosenColors[key].flatMap { AgentColor.all.indices.contains($0) ? $0 : nil } ?? colors[key]
    }

    /// nil goes back to automatic.
    func chooseColor(_ index: Int?, for agent: AgentRecord) {
        chosenColors[agent.key] = index
        UserDefaults.standard.set(chosenColors, forKey: Self.colorsKey)
    }

    /// nil goes back to automatic.
    func choose(_ creature: Creature?, for folder: String?) {
        chosen[folder ?? ""] = creature?.id
        UserDefaults.standard.set(chosen, forKey: Self.key)
    }

    func assign(to groups: [AgentGroup]) {
        automatic = automatic.filter { entry in groups.contains { $0.id == entry.key } }
        for group in groups where automatic[group.id] == nil {
            let used = Set(groups.compactMap { chosen[$0.id] ?? automatic[$0.id] })
            let free = Set(Creature.all.indices.filter { !used.contains(Creature.all[$0].id) })
            automatic[group.id] = Creature.all[Self.pick(for: group.id, among: Creature.all.count, free: free)].id
        }
        let agents = groups.flatMap(\.agents)
        colors = colors.filter { entry in agents.contains { $0.key == entry.key } }
        for group in groups {
            for agent in group.agents where colors[agent.key] == nil {
                let used = group.agents.compactMap { colorIndex($0.key) }
                let free = Set(AgentColor.all.indices).subtracting(used)
                colors[agent.key] = Self.pick(for: agent.key, among: AgentColor.all.count, free: free)
            }
        }
    }

    /// Starting from a number computed from the key gives the same result at each launch, unless it
    /// is taken.
    private static func pick(for key: String, among count: Int, free: Set<Int>) -> Int {
        let start = Int(key.utf8.reduce(UInt32(5381)) { $0 &* 33 &+ UInt32($1) } % UInt32(count))
        return (0..<count).map { (start + $0) % count }.first(where: free.contains) ?? start
    }
}
