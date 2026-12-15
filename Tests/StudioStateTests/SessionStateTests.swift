import AppKit
import XCTest
import StudioCore
@testable import SomnisStudio

/// In-memory state changes only. These tests never launch an App Server,
/// submit an unrestricted task, access the general clipboard or load user projects.
@MainActor final class SessionStateTests: XCTestCase {
    private func isolated(_ test: (StudioStore, ChatSession, UserDefaults) throws -> Void) throws {
        let suite = "studio.somnis.tests.\(UUID().uuidString)"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { prefs.removePersistentDomain(forName: suite) }
        let store = StudioStore(directory: directory, preferences: prefs)
        store.state = .ready
        store.capabilitiesLoaded = true
        store.features = ServerFeatures(plans: true, goals: true, images: true, fullAccess: true)
        let project = ProjectSpace(directory)
        store.projects = [project]
        store.newTask(in: project)
        try test(store, XCTUnwrap(store.selected), prefs)
    }

    private func model(_ name: String, preferred: Bool = false) throws -> CodexModel {
        try XCTUnwrap(CodexModel(["model": .string(name), "isDefault": .bool(preferred),
            "supportedReasoningEfforts": [["reasoningEffort": "low"]]]))
    }

    func testGrantRequiresConfirmationAndIsNeverStoredOrInherited() throws {
        try isolated { store, session, prefs in
            XCTAssertEqual(session.access, .workspace)
            store.selectAccess(.fullAccess, in: session)
            XCTAssertTrue(store.fullAccessRequest === session)
            XCTAssertEqual(session.access, .workspace)
            store.fullAccessRequest = nil // Cancel
            XCTAssertEqual(session.access, .workspace)
            store.selectAccess(.fullAccess, in: session)
            store.confirmFullAccess(session)
            store.fullAccessRequest = nil
            XCTAssertEqual(session.access, .fullAccess)
            store.newTask()
            XCTAssertFalse(store.selected === session)
            XCTAssertEqual(store.selected?.access, .workspace)
            session.threadID = "test"
            store.rememberAccess(session)
            XCTAssertEqual(prefs.string(forKey: "access.test"), AccessMode.readOnly.rawValue)
            session.resetConnection()
            XCTAssertEqual(session.access, .readOnly)
        }
    }

    func testPolicyChangeOrSessionSwitchWhileAlertVisibleDoesNotGrantAccess() throws {
        try isolated { store, session, _ in
            store.selectAccess(.fullAccess, in: session)
            store.features.fullAccess = false
            store.confirmFullAccess(session)
            XCTAssertEqual(session.access, .workspace)
            store.features.fullAccess = true
            session.starting = true
            store.confirmFullAccess(session)
            XCTAssertEqual(session.access, .workspace)
            session.starting = false
            session.draft = "retain"
            store.newTask()
            store.confirmFullAccess(session)
            XCTAssertEqual(session.access, .workspace)
            XCTAssertEqual(store.selected?.access, .workspace)
        }
    }

    func testQuickActionsOnBlankThreadDoNotSubmitAndPreserveDraft() throws {
        try isolated { store, session, _ in
            session.draft = "一个可以运行的例子"
            store.perform(.image, in: session)
            XCTAssertEqual(session.mode, .image)
            store.perform(.plan, in: session)
            XCTAssertEqual(session.mode, .plan)
            store.perform(.goal, in: session)
            XCTAssertTrue(store.goalEditor === session)
            XCTAssertEqual(session.goalDraft, session.draft)
            XCTAssertNil(session.threadID)
            XCTAssertFalse(session.active)
            store.features.images = false
            store.perform(.image, in: session)
            XCTAssertEqual(session.mode, .plan)
            XCTAssertNotNil(session.error)
        }
    }

    func testPlanActionPreparesEditableDraftAndLeavesConversationIdle() throws {
        try isolated { store, session, _ in
            store.perform(.plan, in: session)
            session.transcript.prepend([["id": "turn", "items": [["id": "p", "type": "plan", "text": "first"]]]])
            session.draft = "保留我的额外要求"
            store.implementPlan(in: session, turn: "turn")
            let prepared = session.draft
            XCTAssertTrue(prepared.hasSuffix("保留我的额外要求"))
            XCTAssertEqual(session.mode, .standard)
            store.implementPlan(in: session, turn: "turn")
            XCTAssertEqual(session.draft, prepared)
            XCTAssertFalse(session.active)
        }
    }

    func testUpdatedCatalogAdoptsDefaultWithoutOverwritingExplicitOrRunningSelections() throws {
        try isolated { store, session, _ in
            let first = try model("first")
            let next = try model("next", preferred: true)
            store.installCatalog([first])
            XCTAssertEqual(session.modelID, "first")
            store.installCatalog([first, next])
            XCTAssertEqual(session.modelID, "next")
            store.choose(model: first, in: session)
            store.installCatalog([next, first])
            XCTAssertEqual(session.modelID, "first")
            session.turnID = "busy"
            store.installCatalog([next])
            XCTAssertEqual(session.modelID, "first")
            XCTAssertFalse(store.canSend)
            session.turnID = nil
            store.installCatalog([next])
            XCTAssertEqual(session.modelID, "next")
            store.installCatalog([])
            XCTAssertEqual(store.models.map(\.id), ["next"])
        }
    }

    func testGoalAndProjectFileSearchBeforeAnyThread() throws {
        try isolated { store, session, _ in
            store.perform(.files, in: session, remainder: "Clock")
            XCTAssertTrue(store.fileSearch === session)
            XCTAssertEqual(store.fileQuery, "Clock")
            store.fileSearch = nil
            session.draft = "/goal 写两个测试"
            store.installCatalog([try model("from-server")])
            store.submit()
            XCTAssertTrue(store.goalEditor === session)
            XCTAssertEqual(session.goalDraft, "写两个测试")
            XCTAssertNil(session.threadID)
            XCTAssertFalse(session.active)
        }
    }
}
