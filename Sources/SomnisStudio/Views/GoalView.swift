import SwiftUI
import StudioCore

struct GoalButton: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession
    @State private var editing = false
    var body: some View {
        Button { editing = true } label: {
            Label("目标", systemImage: session.goal == nil ? "target" : "flag.fill")
        }.help("管理此会话的 Codex Goal")
        .popover(isPresented: $editing) { GoalEditor(session: session).environment(studio) }
    }
}

private struct GoalEditor: View {
    @Environment(StudioStore.self) private var studio
    @Environment(\.dismiss) private var dismiss
    let session: ChatSession
    @State private var objective = ""
    @State private var budget = ""
    private var trimmed: String { objective.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
        !trimmed.isEmpty && trimmed.unicodeScalars.count <= 4000 && (budget.isEmpty || (Int(budget) ?? 0) > 0)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label("会话目标", systemImage: "target").font(.headline)
                Spacer()
                IconAction(icon: "xmark", title: "关闭") { dismiss() }
            }
            if let goal = session.goal {
                Text(goal.objective).textSelection(.enabled).lineLimit(7).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(goal.statusTitle).fontWeight(.medium)
                    Spacer()
                    Text("\(goal.used) " + (goal.budget.map { "/ \($0) " } ?? "") + "tokens").monospacedDigit()
                }.font(.callout).foregroundStyle(.secondary)
                if let budget = goal.budget, budget > 0 {
                    ProgressView(value: min(Double(goal.used) / Double(budget), 1))
                }
                HStack {
                    if goal.active {
                        Button("暂停目标") { update("paused") }
                    } else {
                        Button("清除目标", role: .destructive) { update("clear") }
                        Spacer()
                        if goal.status != "complete" && goal.status != "budgetLimited" {
                            Button("继续目标") { update("active") }.buttonStyle(.borderedProminent).disabled(session.busy)
                        }
                    }
                }.disabled(session.loading)
                if goal.active {
                    Text("暂停目标会保留本轮执行。如需同时中断，请使用输入框的停止按钮。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                TextField("说明要达成的结果和验收条件", text: $objective, axis: .vertical)
                    .lineLimit(3...7)
                TextField("Token 预算，可留空", text: $budget)
                Text("目标由 Codex 保存。启动后可能自动继续多个回合并消耗额度。")
                    .foregroundStyle(.secondary).font(.callout)
                HStack {
                    Spacer()
                    Button("启动目标") { update("active", new: true) }
                        .buttonStyle(.borderedProminent).disabled(!valid || session.busy || session.loading)
                }
            }
        }.padding(17).frame(width: 350)
    }

    private func update(_ status: String, new: Bool = false) {
        Task { await studio.changeGoal(session, status: status, objective: new ? trimmed : nil, budget: new ? Int(budget) : nil) }
        dismiss()
    }
}

extension Goal {
    var statusTitle: String {
        ["active": "进行中", "blocked": "受阻", "usageLimited": "达到用量限制", "budgetLimited": "预算已用尽",
         "paused": "已暂停", "complete": "已完成"][status] ?? status
    }
}
