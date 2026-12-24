import HandsUpCore
import SwiftUI

/// Under an agent that asks for something: one line of small buttons, and on a click what it wants
/// to do or the questions it asks.
struct ApprovalBox: View {
    /// Width once unfolded. Folded, it takes the width of the window.
    static let width: CGFloat = 264
    private static let barHeight: CGFloat = 20
    private static let maxDetail: CGFloat = 240

    var request: ApprovalRequest
    var expanded: Bool
    var toggle: () -> Void
    var answer: (ApprovalDecision) -> Void
    /// A box that has just appeared under the pointer must not catch a click meant for something else.
    @State private var ready = false
    @State private var chosen: [Int: Set<Int>] = [:]

    static func height(_ request: ApprovalRequest, expanded: Bool) -> CGFloat {
        expanded ? barHeight + 4 + min(detailHeight(request), maxDetail) : barHeight
    }

    /// Sizes are only asked for while drawing or placing the window, on the main thread.
    private static func detailHeight(_ request: ApprovalRequest) -> CGFloat {
        MainActor.assumeIsolated {
            let view = Detail(request: request, chosen: [:], pick: { _, _ in }, send: {}).frame(width: width)
            return ceil(NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 10_000)).height)
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            bar.frame(height: Self.barHeight)
            if expanded {
                let height = Self.detailHeight(request)
                if height > Self.maxDetail {
                    ScrollView { detail }.frame(height: Self.maxDetail)
                } else {
                    detail.frame(height: height)
                }
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            ready = true
        }
    }

    private var bar: some View {
        HStack(spacing: 4) {
            Button(action: toggle) {
                HStack(spacing: 3) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 7, weight: .bold))
                    Text(request.questions == nil ? request.tool : "Answer…").lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: request.questions == nil ? .leading : .center)
            }
            .buttonStyle(Pill(fill: request.questions == nil ? .clear : Color.primary.opacity(0.08)))
            if request.questions == nil {
                Group {
                    Button("Deny") { answer(.deny) }.buttonStyle(Pill(fill: Color.primary.opacity(0.08)))
                    Button("Allow") { answer(.allow) }.buttonStyle(Pill(fill: .orange, ink: .white))
                }
                .disabled(!ready)
            }
        }
    }

    private var detail: some View {
        Detail(request: request, chosen: chosen, pick: pick, send: send).disabled(!ready)
    }

    /// One question with one answer is sent at once; otherwise a button sends them all.
    private func pick(_ question: Int, _ option: Int) {
        guard let questions = request.questions else { return }
        if questions.count == 1, !questions[0].multiSelect { return answer(.answer([[option]])) }
        if !questions[question].multiSelect {
            chosen[question] = [option]
        } else {
            chosen[question, default: []].formSymmetricDifference([option])
        }
    }

    private func send() {
        guard let questions = request.questions else { return }
        answer(.answer(questions.indices.map { (chosen[$0] ?? []).sorted() }))
    }

    private struct Detail: View {
        var request: ApprovalRequest
        var chosen: [Int: Set<Int>]
        var pick: (Int, Int) -> Void
        var send: () -> Void

        var body: some View {
            if let questions = request.questions {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(questions.indices, id: \.self) { index in question(index, questions[index]) }
                    if questions.count > 1 || questions[0].multiSelect {
                        Button(action: send) { Text("Send").frame(maxWidth: .infinity) }
                            .buttonStyle(Pill(fill: .orange, ink: .white))
                            .frame(height: ApprovalBox.barHeight)
                            .disabled(questions.indices.contains { chosen[$0]?.isEmpty ?? true })
                    }
                }
            } else {
                Text(verbatim: request.text).font(.system(size: 10, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }
        }

        private func question(_ index: Int, _ question: ApprovalRequest.Question) -> some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: question.question).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                ForEach(question.options.indices, id: \.self) { option in
                    let selected = chosen[index]?.contains(option) ?? false
                    Button { pick(index, option) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: question.options[option].label).font(.system(size: 11, weight: .medium))
                            if let text = question.options[option].description, !text.isEmpty {
                                Text(verbatim: text).font(.system(size: 10)).opacity(0.7)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(selected ? Color.orange.opacity(0.35) : Color.primary.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private struct Pill: ButtonStyle {
        var fill: Color
        var ink: Color = .primary
        @Environment(\.isEnabled) private var enabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.system(size: 11, weight: .medium)).foregroundStyle(ink)
                .padding(.horizontal, 9).frame(maxHeight: .infinity)
                .background(fill, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
        }
    }
}
