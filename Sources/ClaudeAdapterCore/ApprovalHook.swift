import EditorSupport
import Foundation
import HandsUpCore

/// Claude Code's PermissionRequest hook. It passes the request to the app and prints the answer. It
/// prints nothing when it has no answer, which leaves the request to Claude Code's own dialog.
public enum ApprovalHook {
    /// A plan asks for more than a yes or a no.
    static let ignoredTools: Set<String> = ["ExitPlanMode"]
    static let questionTool = "AskUserQuestion"

    static func request(from input: Data) -> ApprovalRequest? {
        guard let object = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              let session = object["session_id"] as? String,
              let tool = object["tool_name"] as? String, !ignoredTools.contains(tool),
              // A background subagent's dialog only appears once its hooks have returned.
              object["agent_id"] == nil,
              let fields = object["tool_input"] as? [String: Any]
        else { return nil }
        if tool == questionTool {
            guard let asked = questions(in: fields) else { return nil }
            return ApprovalRequest(source: ClaudeAdapter.source, id: session, tool: tool, text: "", questions: asked)
        }
        let text = describe(fields)
        guard !text.isEmpty, text.utf8.count <= ApprovalRequest.maxLength / 2 else { return nil }
        return ApprovalRequest(source: ClaudeAdapter.source, id: session, tool: tool, text: text)
    }

    private static func questions(in fields: [String: Any]) -> [ApprovalRequest.Question]? {
        guard let list = fields["questions"] as? [[String: Any]], !list.isEmpty else { return nil }
        let questions = list.compactMap { item -> ApprovalRequest.Question? in
            guard let text = item["question"] as? String, let options = item["options"] as? [[String: Any]] else { return nil }
            let choices = options.compactMap { option in
                (option["label"] as? String).map {
                    ApprovalRequest.Question.Option(label: visible($0), description: (option["description"] as? String).map(visible))
                }
            }
            guard !choices.isEmpty, choices.count == options.count else { return nil }
            return ApprovalRequest.Question(question: visible(text), options: choices, multiSelect: item["multiSelect"] as? Bool ?? false)
        }
        // All of them or none: a partial answer would look complete to the agent.
        return questions.count == list.count ? questions : nil
    }

    /// Every field, so that nothing is approved unseen. The command or the file comes first.
    static func describe(_ fields: [String: Any]) -> String {
        let first = ["command", "file_path"]
        let names = first.filter { fields[$0] != nil } + fields.keys.filter { !first.contains($0) }.sorted()
        return names.map { name in
            let value = fields[name]!
            var text = value as? String
                ?? (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "?"
            text = visible(text)
            if name == "command" { return text }
            return text.contains("\n") ? "\(visible(name)):\n\(text)" : "\(visible(name)): \(text)"
        }.joined(separator: "\n")
    }

    /// Characters that are invisible or reorder the text could disguise a command: spell them out.
    static func visible(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case _ where scalar == "\n": result.append(scalar)
            case _ where scalar == "\t": result.append(contentsOf: "    ".unicodeScalars)
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned:
                result.append(contentsOf: "\\u{\(String(scalar.value, radix: 16))}".unicodeScalars)
            default: result.append(scalar)
            }
        }
        return String(result)
    }

    /// Nil when the decision does not fit what was asked.
    static func output(_ decision: ApprovalDecision, for input: Data) -> String? {
        var answer: [String: Any] = ["behavior": "allow"]
        let object = try? JSONSerialization.jsonObject(with: input) as? [String: Any]
        let isQuestion = object?["tool_name"] as? String == questionTool
        switch decision {
        case .allow:
            if isQuestion { return nil }
        case .deny:
            answer = ["behavior": "deny", "message": "The user refused this in HandsUp."]
        case .answer(let chosen):
            // The answers go back in the tool's own input, in its own words.
            guard isQuestion, var fields = object?["tool_input"] as? [String: Any],
                  let list = fields["questions"] as? [[String: Any]], list.count == chosen.count else { return nil }
            var answers: [String: String] = [:]
            for (item, picked) in zip(list, chosen) {
                guard let text = item["question"] as? String, let options = item["options"] as? [[String: Any]],
                      !picked.isEmpty, picked.allSatisfy(options.indices.contains) else { return nil }
                answers[text] = picked.compactMap { options[$0]["label"] as? String }.joined(separator: ", ")
            }
            fields["answers"] = answers
            answer["updatedInput"] = fields
        }
        let result = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": answer] as [String: Any]]
        let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) }
    }

    /// What to print, after waiting for the user. `app` is the only program whose answer counts.
    public static func answer(to input: Data, socket: URL = ApprovalSocket.defaultURL, app: String) -> String? {
        guard let request = request(from: input), let connection = ApprovalSocket.connect(to: socket) else { return nil }
        defer { close(connection) }
        // Another program listening in the app's place could otherwise approve anything.
        guard let peer = ApprovalSocket.peer(of: connection), ProcessInspector().path(peer) == app,
              ApprovalSocket.send(request, to: connection),
              let decision = ApprovalSocket.receive(ApprovalDecision.self, from: connection)
        else { return nil }
        return output(decision, for: input)
    }
}
