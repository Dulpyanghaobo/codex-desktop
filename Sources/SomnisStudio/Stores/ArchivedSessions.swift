import Foundation
import StudioCore

extension StudioStore {
    func canArchive(_ session: ChatSession) -> Bool {
        canReadAccount && session.threadID != nil && !session.busy && !session.loading && !session.archiving &&
        session.goal?.active != true && !session.preparingImage && session.draft.isEmpty &&
        session.attachments.isEmpty && session.referenceImage == nil && session.skill == nil &&
        session.goalDraft.isEmpty && session.approvals.isEmpty
    }

    /// Recheck account, directory and server activity immediately before changing a
    /// history entry. An imported thread can be running in another client.
    func archive(_ session: ChatSession) async {
        guard canArchive(session), let id = session.threadID, sessionsByThread[id] === session,
              let space = projects.first(where: { $0.root == session.root }) else { return }
        let version = usage.version
        session.archiving = true
        defer { session.archiving = false }
        do {
            let item = try await archivedTarget(id, in: space, archived: false)
            guard version == usage.version, sessionsByThread[id] === session, !session.busy,
                  session.draft.isEmpty, session.attachments.isEmpty, !item.active else {
                throw StudioError("当前会话在使用中，无法归档。")
            }
            try await client.archive(thread: id)
            guard version == usage.version, sessionsByThread[id] === session else { return }
            sessionsByThread[id] = nil
            space.sessions.removeAll { $0 === session }
            if selected === session { newTask(in: space) }
            refreshBadge()
        } catch { banner = "归档失败，请刷新会话并确认它没有在其他客户端运行。" }
    }

    func restoreArchived(_ id: String, in space: ProjectSpace) async throws {
        let version = usage.version
        let target = try await archivedTarget(id, in: space, archived: true)
        guard version == usage.version, !target.active, sessionsByThread[id] == nil else {
            throw StudioError("无法恢复此会话，请刷新归档列表。")
        }
        let restored = try await client.unarchive(thread: id, in: space.root)
        guard version == usage.version, projects.contains(where: { $0 === space }) else { return }
        if sessionsByThread[id] == nil {
            let session = ChatSession(root: space.root, summary: restored)
            normalizeModel(session)
            sessionsByThread[id] = session
            space.sessions.append(session)
            space.sessions.sort { $0.updated > $1.updated }
        }
        space.expanded = true
    }

    private func archivedTarget(_ id: String, in space: ProjectSpace, archived: Bool) async throws -> ThreadSummary {
        guard canReadAccount, try ProjectScope.directory(space.root).path == space.id,
              projects.contains(where: { $0 === space }),
              let target = try await client.threads(in: space.root, only: id, archived: archived)
                .data.first(where: { $0.id == id }) else {
            throw StudioError("会话不在当前账户的项目列表中。")
        }
        return target
    }
}
