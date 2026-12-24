import Foundation
import HandsUpCore

/// The fields HandsUp reads from ~/.claude/sessions/<pid>.json. That format is undocumented, so
/// everything beyond the identifiers is optional.
struct ClaudeSession: Decodable {
    var pid: Int32
    var sessionId: String
    var cwd: String?
    var kind: String?
    var entrypoint: String?
    var name: String?
    var startedAt: Double?
    var status: String?
    var statusUpdatedAt: Double?
    var waitingFor: String?
    var promptedAt: Double?

    var agentStatus: AgentStatus {
        switch status {
        case "busy": return .working
        case "waiting":
            switch waitingFor {
            case "permission prompt", "sandbox request", "worker request": return .needsApproval
            default: return .asking
            }
        case "idle": return promptedAt == nil ? .idle : .done
        default: return .unknown
        }
    }
}
