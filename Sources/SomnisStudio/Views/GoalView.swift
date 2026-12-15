import SwiftUI
import StudioCore

struct GoalButton: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession
    var body: some View {
        Button { studio.perform(.goal, in: session) } label: {
            Label("目标", systemImage: session.goal == nil ? "target" : "flag.fill")
        }.help(session.goal == nil ? "创建目标  /goal" : "查看或管理目标")
        .disabled(session.starting)
    }
}

struct GoalSummary: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession
    let goal: Goal

    var body: some View {
        Button { studio.perform(.goal, in: session) } label: {
            HStack(spacing: 9) {
                Image(systemName: "target").foregroundStyle(goal.active ? Color.accentColor : .secondary)
                Text(goal.objective).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 3)
                Text(goal.statusTitle)
                if let budget = goal.budget, budget > 0 {
                    ProgressView(value: min(Double(goal.used) / Double(budget), 1)).frame(width: 56)
                }
                Image(systemName: "chevron.right").font(.caption2)
            }.font(.callout).padding(.horizontal, 12).frame(height: 35)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("管理目标 · " + goal.objective)
    }
}

struct GoalEditor: View {
    @Environment(StudioStore.self) private var studio
    @Environment(\.dismiss) private var dismiss
    @Bindable var session: ChatSession
    @FocusState private var focused: Bool
    private var trimmed: String { session.goalDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var budget: String { session.goalBudget.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
        !trimmed.isEmpty && trimmed.unicodeScalars.count <= 4000 && (budget.isEmpty || (Int(budget) ?? 0) > 0)
    }
    private var canStart: Bool {
        session.loaded && !session.busy && !session.loading && !studio.changingRepository &&
            studio.connected && studio.model(for: session) != nil && studio.auth?.needsLogin != true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(session.goal == nil ? "创建目标" : "会话目标", systemImage: "target").font(.title2.weight(.semibold))
                Spacer()
                IconAction(icon: "xmark", title: "关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let goal = session.goal {
                ScrollView {
                    Text(goal.objective).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                }.frame(maxHeight: 140)
                HStack {
                    Text(goal.statusTitle).fontWeight(.medium)
                    Spacer()
                    Text("\(goal.used) " + (goal.budget.map { "/ \($0) " } ?? "") + "tokens").monospacedDigit()
                }.font(.callout).foregroundStyle(.secondary)
                if let budget = goal.budget, budget > 0 {
                    ProgressView(value: min(Double(goal.used) / Double(budget), 1))
                }
                if goal.active {
                    Text("暂停目标会保留本轮执行。如需同时中断，请使用输入框的停止按钮。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Divider()
                HStack {
                    if goal.active {
                        Spacer()
                        Button("暂停目标") { update("paused") }
                    } else {
                        Button("清除目标", role: .destructive) { update("clear") }
                        Spacer()
                        if goal.status != "complete" && goal.status != "budgetLimited" {
                            Button("继续目标") { update("active") }.buttonStyle(.borderedProminent).disabled(!canStart)
                        }
                    }
                }.disabled(session.loading)
            } else {
                Text("描述要达成的结果和验收条件。Codex 可自动推进多轮任务。预算用于跟踪用量，单轮消耗可能超过预算。")
                    .font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                TextField("希望 Codex 完成什么？", text: $session.goalDraft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 14)).lineSpacing(4).lineLimit(4...7)
                    .focused($focused)
                    .padding(12)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.13)))
                    .onAppear { focused = true }
                HStack {
                    Text("Token 预算").fontWeight(.medium)
                    Spacer()
                    TextField("可选，输入正整数", text: $session.goalBudget).frame(width: 170)
                }
                if trimmed.unicodeScalars.count > 4000 || (!budget.isEmpty && (Int(budget) ?? 0) <= 0) {
                    Text("目标最多 4,000 个字符，预算需为正整数。").foregroundStyle(.orange).font(.callout)
                }
                if !session.attachments.isEmpty || session.skill != nil || session.referenceImage != nil {
                    Text("目标只使用此处的文字。附件和 Skill 会留在输入框。").font(.callout).foregroundStyle(.secondary)
                }
                Divider()
                HStack(spacing: 10) {
                    Text(studio.model(for: session)?.name ?? "未选择模型").lineLimit(1)
                    Text(session.access.title).foregroundStyle(session.access == .fullAccess ? Color.red : .secondary)
                    Spacer()
                    Button("取消") { dismiss() }
                    Button("启动目标") { update("active", new: true) }
                        .buttonStyle(.borderedProminent).disabled(!valid || !canStart)
                        .keyboardShortcut(.return, modifiers: .command)
                }
                if session.busy { Text("请等待当前任务完成后再启动目标。").font(.callout).foregroundStyle(.secondary) }
            }
        }.padding(24).frame(width: 500)
    }

    private func update(_ status: String, new: Bool = false) {
        let objective = new ? trimmed : nil
        let limit = new ? Int(budget) : nil
        dismiss()
        Task { await studio.changeGoal(session, status: status, objective: objective, budget: limit) }
    }
}

extension Goal {
    var statusTitle: String {
        ["active": "进行中", "blocked": "受阻", "usageLimited": "达到用量限制", "budgetLimited": "预算已用尽",
         "paused": "已暂停", "complete": "已完成"][status] ?? status
    }
}
