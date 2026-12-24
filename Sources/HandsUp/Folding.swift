import HandsUpCore

/// What the user folded away. An agent unfolds by itself as soon as its state changes, also inside
/// a folded project, whose other agents stay hidden.
struct Folding: Codable, Equatable {
    /// Folded agents: key, and the state it was in when folded.
    private var agents: [String: AgentStatus] = [:]
    /// Folded projects: folder, then the agents hidden in it, with their state when hidden.
    private var projects: [String: [String: AgentStatus]] = [:]

    func isFolded(_ agent: AgentRecord) -> Bool { agents[agent.key] != nil }
    func isFolded(project: String) -> Bool { projects[project] != nil }
    func isHidden(_ agent: AgentRecord) -> Bool { projects[agent.folder ?? ""]?[agent.key] != nil }

    mutating func toggle(_ agent: AgentRecord) {
        agents[agent.key] = isFolded(agent) ? nil : agent.state
    }

    mutating func foldFinished(_ current: [AgentRecord]) {
        for agent in current where agent.state == .done && !agent.isAwaitingTasks { agents[agent.key] = agent.state }
    }

    mutating func toggle(project: String, agents members: [AgentRecord]) {
        projects[project] = isFolded(project: project) ? nil
            : Dictionary(members.map { ($0.key, $0.state) }, uniquingKeysWith: { first, _ in first })
    }

    /// Unfolds whatever changed state. Agents that are absent for a moment are left as they were.
    mutating func update(_ current: [AgentRecord]) {
        for agent in current {
            if let state = agents[agent.key], state != agent.state { agents[agent.key] = nil }
            let project = agent.folder ?? ""
            if let state = projects[project]?[agent.key], state != agent.state { projects[project]?[agent.key] = nil }
        }
    }
}
