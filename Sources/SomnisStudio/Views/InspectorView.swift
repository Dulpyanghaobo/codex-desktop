import SwiftUI
import StudioCore

struct InspectorView: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession
    var body: some View {
        @Bindable var studio = studio
        VStack(spacing: 0) {
            HStack {
                Picker("开发详情", selection: $studio.inspectorSection) {
                    ForEach(InspectorSection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }.labelsHidden().pickerStyle(.segmented)
                if studio.inspectorSection == .files || studio.inspectorSection == .changes {
                    IconAction(icon: "arrow.clockwise", title: "刷新  ⌘R") { studio.refreshRequest += 1 }
                }
            }.padding(12)
            Divider()
            switch studio.inspectorSection {
            case .files: ProjectBrowser(session: session)
            case .changes: GitChangesView(session: session)
            case .console: console
            case .activity: activity
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var console: some View {
        let commands = session.transcript.items.filter { $0.kind == .command }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 17) {
                if commands.isEmpty {
                    Label("命令执行后，输出会显示在这里。", systemImage: "terminal")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(commands.reversed()) { item in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            if item.running { ProgressView().controlSize(.mini) }
                            else {
                                Image(systemName: item.failed ? "xmark.circle" : "checkmark.circle")
                                    .foregroundStyle(item.failed ? Color.red : .green)
                            }
                            if let exit = item.exitCode { Text("退出码 \(exit)") }
                            if let ms = item.duration { Text("\(ms) ms") }
                            Spacer()
                            CopyButton(text: item.text + "\n" + item.detail, title: "复制命令及输出")
                        }.font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: item.text).font(.callout.monospaced().weight(.medium))
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if !item.detail.isEmpty {
                            Text(verbatim: item.detail).font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    if item.id != commands.first?.id { Divider() }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
    }

    private var activity: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LabeledContent("任务状态", value: session.status)
                LabeledContent("操作范围", value: session.access.title)
                LabeledContent("命令审批", value: session.access == .fullAccess ? "已跳过 · YOLO" : "用户确认")
                LabeledContent("任务模式", value: (session.active ? session.runningMode : session.mode).title)
                LabeledContent("所选模型", value: session.modelID)
                if let model = session.transcript.routedModel {
                    LabeledContent("本轮切换至", value: model)
                }
                if !session.effort.isEmpty { LabeledContent("推理强度", value: effortLabel(session.effort)) }
                Button("查看账户额度", systemImage: "gauge.with.dots.needle.67percent") { studio.openSettings() }
                    .buttonStyle(.link)
                if let thread = session.threadID {
                    ThreadCostView(thread: thread).id(thread + String(studio.usage.version))
                }
                if let usage = session.transcript.usage {
                    Divider()
                    Text("Token 用量").font(.callout.weight(.medium))
                    LabeledContent("会话累计", value: usage.total.formatted())
                    LabeledContent("最近一次", value: usage.last.formatted())
                    if let window = usage.window { LabeledContent("上下文窗口", value: window.formatted()) }
                }
                if let goal = session.goal {
                    Divider()
                    HStack {
                        GoalButton(session: session).buttonStyle(.link)
                        Spacer()
                        Text(goal.statusTitle).foregroundStyle(.secondary)
                    }
                    Text(goal.objective).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Text("\(goal.used) " + (goal.budget.map { "/ \($0) " } ?? "") + "tokens")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Divider()
                LabeledContent("命令记录", value: "\(session.transcript.items.filter { $0.kind == .command }.count)")
                let changes = session.transcript.items.filter { $0.kind == .patch }
                LabeledContent("修改记录", value: "\(changes.count)")
                ForEach(changes) { item in ToolRow(item: item) }
                if !session.transcript.plan.isEmpty {
                    Divider()
                    ForEach(session.transcript.plan, id: \.self) { step in
                        Label(step["step"].string ?? "", systemImage: step["status"] == "completed" ? "checkmark.circle" : "circle")
                    }
                }
                if let id = session.threadID {
                    Divider()
                    HStack {
                        Text("会话 ID").foregroundStyle(.secondary)
                        Spacer()
                        Text(id.count > 18 ? "\(id.prefix(8))…\(id.suffix(6))" : id)
                            .font(.caption.monospaced()).help(id)
                        CopyButton(text: id, title: "复制会话 ID")
                    }
                }
                Text(session.root.path).font(.caption).textSelection(.enabled).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .labeledContentStyle(StatusLabelStyle())
        }
    }
}

private struct StatusLabelStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline) {
            configuration.label.foregroundStyle(.secondary)
            Spacer(minLength: 12)
            configuration.content.monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }
}
