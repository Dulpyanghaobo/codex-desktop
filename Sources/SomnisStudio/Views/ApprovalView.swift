import SwiftUI
import StudioCore

struct ApprovalView: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession
    let request: Approval
    @State private var answers = [String: String]()

    private var proposedChange: TranscriptItem? {
        session.transcript.items.last { item in
            item.kind == .patch && item.itemID == request.itemID &&
                (request.params["turnId"].string == nil || item.turnID == request.params["turnId"].string)
        }
    }
    private var patchAvailable: Bool {
        guard request.isPatch, request.params["fileChanges"].object.isEmpty else { return true }
        guard let item = proposedChange, !item.paths.isEmpty, !item.detail.isEmpty else { return false }
        return !item.detail.hasPrefix("… 较早的输出已折叠")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                Text(request.title).font(.headline)
                Spacer()
                if session.approvals.count > 1 { Text("另有 \(session.approvals.count - 1) 项").foregroundStyle(.secondary) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !request.details.isEmpty {
                        Text(verbatim: request.details).font(.callout.monospaced()).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !patchAvailable {
                        Text("没有可完整核对的文件变更，无法批准。可拒绝后让 Codex 重新提交更小的修改。")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else if request.isPatch, let change = proposedChange {
                        Text(verbatim: change.detail).font(.callout.monospaced()).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if request.isInput && !request.containsSecret {
                        ForEach(request.questions, id: \.self) { question in
                            if let id = question["id"].string {
                                Text(question["question"].string ?? "").fontWeight(.medium)
                                ForEach(question["options"].array, id: \.self) { option in
                                    let label = option["label"].string ?? ""
                                    Button {
                                        answers[id] = label
                                    } label: {
                                        Label(label, systemImage: answers[id] == label ? "largecircle.fill.circle" : "circle")
                                    }.buttonStyle(.plain).help(option["description"].string ?? "")
                                }
                                if question["isOther"].bool == true || question["options"].array.isEmpty {
                                    TextField("回答", text: Binding(get: { answers[id] ?? "" }, set: { answers[id] = $0 }))
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 170).fixedSize(horizontal: false, vertical: true)
            if !request.isInput && !request.isMCP {
                Text("批准可能临时扩大沙箱权限。请核对执行目录和完整内容。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if request.canCancel {
                    Button("取消") { respond(.cancel) }
                }
                Spacer()
                if request.canDecline { Button("拒绝") { respond(.decline) } }
                if request.canAllow && patchAvailable {
                    Button(request.isInput ? "提交回答" : request.isPermission ? "本轮允许" : "仅允许这次") {
                        respond(request.isInput ? .input(answers) : .allowOnce)
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(14)
        .background(.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(.orange.opacity(0.48)) }
    }

    private func respond(_ answer: Approval.Answer) {
        studio.respond(request, in: session, answer: answer)
    }
}
