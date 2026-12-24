import Foundation
import HandsUpCore

struct PendingApproval: Equatable, Identifiable {
    /// The connection to answer on.
    var id: Int32
    var request: ApprovalRequest
    var received: Date
    /// Whether the agent has been listed as waiting since the request came.
    var confirmed = false
    /// Unlike the connection's number, never used again.
    let ticket = UUID()
}

/// The requests that still wait for an answer.
struct Approvals: Equatable {
    /// The list of agents is a moment behind the hook.
    static let grace: TimeInterval = 3

    private(set) var pending: [PendingApproval] = []

    /// The latest request of an agent: an earlier one may already have been answered elsewhere.
    func of(_ agent: AgentRecord) -> PendingApproval? { pending.last { $0.request.key == agent.key } }

    mutating func add(_ approval: PendingApproval) { pending.append(approval) }

    mutating func remove(_ id: Int32) { pending.removeAll { $0.id == id } }

    /// Forgets what was answered elsewhere: the agent no longer waits for you.
    /// Returns the connections of what was forgotten.
    @discardableResult
    mutating func update(_ agents: [AgentRecord], now: Date) -> [Int32] {
        let before = pending.map(\.id)
        let waiting = Set(agents.filter(\.state.needsYou).map(\.key))
        pending = pending.compactMap { approval in
            var approval = approval
            if waiting.contains(approval.request.key) {
                approval.confirmed = true
            } else if approval.confirmed || now.timeIntervalSince(approval.received) > Self.grace {
                return nil
            }
            return approval
        }
        let kept = Set(pending.map(\.id))
        return before.filter { !kept.contains($0) }
    }
}

/// Receives the requests of the hooks and sends them the answers.
final class ApprovalServer {
    private let url: URL
    /// Both are called on the main thread.
    var received: (Int32, ApprovalRequest) -> Void = { _, _ in }
    var closed: (Int32) -> Void = { _ in }
    private var open: Set<Int32> = []

    init(url: URL = ApprovalSocket.defaultURL) { self.url = url }

    func start() {
        guard let listener = ApprovalSocket.listen(at: url) else { return NSLog("HandsUp: cannot receive approval requests") }
        Thread.detachNewThread { [weak self] in
            while true {
                let connection = accept(listener, nil, nil)
                if connection < 0 { break }
                Thread.detachNewThread { self?.serve(connection) }
            }
        }
    }

    private func serve(_ connection: Int32) {
        if let request = ApprovalSocket.receive(ApprovalRequest.self, from: connection) {
            DispatchQueue.main.async {
                self.open.insert(connection)
                self.received(connection, request)
            }
            // Returns when the hook goes away, answered or not.
            var byte: UInt8 = 0
            while read(connection, &byte, 1) > 0 {}
            // Before closing, so that the number is not reused while it can still be answered.
            DispatchQueue.main.sync {
                self.open.remove(connection)
                self.closed(connection)
            }
        }
        close(connection)
    }

    /// Lets a hook go without an answer: the request is then only in Claude Code's own dialog. A
    /// hook never waits for buttons that are no longer shown.
    func release(_ connection: Int32) {
        guard open.remove(connection) != nil else { return }
        shutdown(connection, SHUT_WR)
    }

    func answer(_ connection: Int32, _ decision: ApprovalDecision) {
        guard open.remove(connection) != nil else { return }
        ApprovalSocket.send(decision, to: connection)
        shutdown(connection, SHUT_WR)
    }
}
