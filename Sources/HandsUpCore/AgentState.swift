import Foundation

/// What an agent is doing. See docs/state-format.md.
public enum AgentStatus: String, Codable, CaseIterable, Sendable {
    case needsApproval = "needs_approval"
    case asking
    case working
    case done
    case idle
    case unknown

    /// A value added by a newer source must not make the whole file unreadable.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AgentStatus(rawValue: raw) ?? .unknown
    }

    public var needsYou: Bool { self == .needsApproval || self == .asking }
}

/// One step of what a click does. Data only: there is deliberately no way to express a command.
public struct OpenStep: Codable, Equatable, Sendable {
    /// Bundle identifier of an application to bring forward.
    public var app: String?
    /// Folder (or .code-workspace file) to open with `app`.
    public var path: String?
    /// Link to open.
    public var url: String?
    /// Terminal device of the tab of `app` to select, such as /dev/ttys003.
    public var tty: String?

    public init(app: String? = nil, path: String? = nil, url: String? = nil, tty: String? = nil) {
        self.app = app
        self.path = path
        self.url = url
        self.tty = tty
    }
}

public struct AgentRecord: Codable, Equatable, Identifiable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var source: String
    public var id: String
    public var title: String
    public var folder: String?
    public var state: AgentStatus
    /// Unix time, in seconds, at which `state` was entered.
    public var since: Double
    /// If present, the record is ignored once this process is gone.
    public var pid: Int32?
    public var open: [OpenStep]?
    /// Tasks still running in the background when `state` was entered.
    public var background: Int?
    /// How many of those are agents.
    public var backgroundAgents: Int?
    /// The source is still at work although `state` is done, as with a background subagent.
    public var busy: Bool?

    public init(source: String, id: String, title: String, folder: String?, state: AgentStatus,
                since: Double, pid: Int32?, open: [OpenStep]?, background: Int? = nil, backgroundAgents: Int? = nil,
                busy: Bool? = nil) {
        self.version = Self.currentVersion
        self.source = source
        self.id = id
        self.title = title
        self.folder = folder
        self.state = state
        self.since = since
        self.pid = pid
        self.open = open
        self.background = background
        self.backgroundAgents = backgroundAgents
        self.busy = busy
    }

    /// It has answered, but will come back when a task ends.
    public var isAwaitingTasks: Bool { state == .done && (background ?? 0) > 0 }

    /// Something is running that the Mac should stay awake for.
    public var isActive: Bool { state == .working || busy == true }

    /// Unique across sources.
    public var key: String { source + "/" + id }
}
