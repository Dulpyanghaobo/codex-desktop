import SwiftUI
import StudioCore

struct NewTaskHeader: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession

    var body: some View {
        VStack(spacing: 10) {
            Text("接下来想做什么？").font(.system(size: 26, weight: .semibold)).tracking(-0.45)
            Menu {
                ForEach(studio.projects) { project in
                    Button { studio.newTask(in: project) } label: {
                        if project.root == session.root { Label(project.name, systemImage: "checkmark") }
                        else { Text(project.name) }
                    }
                }
                Divider()
                Button("添加项目…", systemImage: "folder.badge.plus") { studio.pickProject() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                    Text(session.root.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }.foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("切换项目 · " + session.root.path)
        }
    }
}

struct QuickActions: View {
    @Environment(StudioStore.self) private var studio
    let session: ChatSession

    var body: some View {
        HStack(spacing: 9) {
            ForEach([ComposerAction.image, .goal, .plan]) { action in
                let selected = action == .image && session.mode == .image || action == .plan && session.mode == .plan
                Button {
                    if selected { session.mode = .standard; studio.focusRequest += 1 }
                    else { studio.perform(action, in: session) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: action.symbol)
                        Text(action.title).lineLimit(1)
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.75))
                    .padding(.horizontal, 12).frame(height: 32)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(.primary.opacity(0.10)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(ComposerButtonStyle(selected: selected))
                .help(studio.unavailable(action, in: session) ?? action.title + "  " + action.shortcut)
            }
        }
    }
}
