import SwiftUI
import StudioCore

struct RepositoryView: View {
    @Environment(StudioStore.self) private var studio
    @Environment(\.dismiss) private var dismiss
    let session: ChatSession
    @State private var gitStatus: GitStatus?
    @State private var branches: [String] = []
    @State private var trees: [GitWorktree] = []
    @State private var proposedBranch = ""
    @State private var destination = ""
    @State private var error: String?
    @State private var loading = false
    @State private var action: Operation?

    private enum Operation: String {
        case create = "新建并切换", switchTo = "切换分支", worktree = "创建独立 Worktree"
    }
    private var repo: GitService { GitService(root: session.root) }
    private var dirty: Bool { gitStatus?.files.isEmpty != true }
    private var occupied: Bool { studio.running.contains { GitService.overlap($0.root, session.root) } }
    private var locked: Bool { loading || studio.changingRepository || gitStatus?.hasCommit != true }
    private var name: String { proposedBranch.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(session.root.lastPathComponent, systemImage: "arrow.triangle.branch").font(.headline)
                Spacer()
                if loading || studio.changingRepository { ProgressView().controlSize(.small) }
                IconAction(icon: "arrow.clockwise", title: "刷新 Git") { Task { await load() } }.disabled(locked)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).disabled(studio.changingRepository)
            }.padding(16)
            Divider()
            if let error { ProblemBanner(message: error, action: "重试") { Task { await load() } } }
            Form {
                if let status = gitStatus {
                    Section("当前工作目录") {
                        LabeledContent("分支", value: status.branch)
                        Text(session.root.path).font(.caption).textSelection(.enabled).foregroundStyle(.secondary)
                        if !status.hasCommit { Text("仓库暂无提交。创建分支或 Worktree 需要至少一次提交。") }
                        else if occupied || dirty {
                            Label(occupied ? "该目录有活动任务，请使用独立 Worktree。" : "目录有 \(status.files.count) 个文件变动，暂不切换分支。",
                                  systemImage: "info.circle").foregroundStyle(.secondary)
                        }
                        HStack {
                            Picker("本地分支", selection: $destination) {
                                if !branches.contains(destination) { Text("选择分支").tag("") }
                                ForEach(branches, id: \.self) { branch in Text(branch).tag(branch) }
                            }
                            Button("切换…") { action = .switchTo }
                                .disabled(locked || occupied || dirty || destination.isEmpty || destination == status.branch)
                        }
                    }
                    Section("从 HEAD 创建新分支") {
                        TextField("分支名称", text: $proposedBranch, prompt: Text("studio/feature"))
                        HStack {
                            Button("新建并切换…") { action = .create }.disabled(locked || occupied || dirty || name.isEmpty)
                            Spacer()
                            Button("创建独立 Worktree…") { action = .worktree }.disabled(locked || name.isEmpty)
                        }
                    }
                    Section("Worktree") {
                        ForEach(trees) { tree in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(tree.branch).fontWeight(.medium)
                                    Text(tree.root.path).lineLimit(2).truncationMode(.middle)
                                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                                Spacer()
                                if ProjectScope.matches(tree.root.path, session.root) {
                                    Text("当前").foregroundStyle(.secondary)
                                } else {
                                    Button("打开") { studio.addProject(tree.root); dismiss() }
                                }
                            }
                        }
                    }
                }
            }.formStyle(.grouped)
        }.frame(width: 595, height: 600)
        .task { await load() }
        .interactiveDismissDisabled(studio.changingRepository)
        .alert(action?.rawValue ?? "Git", isPresented: Binding(get: { action != nil },
            set: { if !$0 { action = nil } }), presenting: action) { operation in
            Button("取消", role: .cancel) {}
            Button(operation.rawValue) { Task { await run(operation) } }
        } message: { operation in
            if operation == .worktree {
                Text("将从 HEAD 创建分支 \(name)，自动打开独立目录。当前目录中的未提交修改不会复制。")
            } else {
                Text("切换到 \(operation == .switchTo ? destination : name) 会更新当前目录的文件。")
            }
        }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            async let active = repo.status()
            async let refs = repo.branches()
            async let worktrees = repo.worktrees()
            (gitStatus, branches, trees) = try await (active, refs, worktrees)
            destination = branches.first(where: { $0 == gitStatus?.branch }) ?? ""
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func run(_ operation: Operation) async {
        guard !locked else { return }
        studio.changingRepository = true
        defer { studio.changingRepository = false }
        do {
            if operation == .worktree {
                let tree = try await repo.createWorktree(branch: name, under: studio.worktreeBase)
                studio.addProject(tree)
                dismiss()
            } else {
                guard !occupied else { throw StudioError("有任务正在使用该目录。") }
                try await repo.switchBranch(operation == .switchTo ? destination : name, create: operation == .create)
                studio.refreshRequest += 1
                proposedBranch = ""
                await load()
            }
        } catch { self.error = error.localizedDescription }
    }
}
