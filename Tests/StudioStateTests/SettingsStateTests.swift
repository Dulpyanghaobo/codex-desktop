import XCTest
import StudioCore
@testable import SomnisStudio

@MainActor final class SettingsStateTests: XCTestCase {
    private func settle(_ reading: AccountReading<Int>) async throws {
        for _ in 0..<200 where reading.loading { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(reading.loading)
    }

    func testSingleFlightCachingManualRetryAndStaleResults() async throws {
        let reading = AccountReading<Int>()
        reading.load { 71 }
        reading.load { 22 }
        try await settle(reading)
        XCTAssertEqual(reading.value, 71)
        reading.load(ifOlderThan: 300) { 12 }
        XCTAssertFalse(reading.loading)
        reading.load { throw StudioError("temporary network error") }
        try await settle(reading)
        XCTAssertTrue(reading.failed)
        XCTAssertEqual(reading.value, 71)
        reading.load(ifOlderThan: 300) { 50 }
        try await settle(reading)
        XCTAssertFalse(reading.failed)
        XCTAssertEqual(reading.value, 50)
    }

    func testAccountChangeDropsInFlightResultEvenWhenProducerDoesNotCancel() async throws {
        let reading = AccountReading<Int>()
        reading.load {
            try? await Task.sleep(for: .seconds(30))
            return 500
        }
        await Task.yield()
        reading.clear()
        reading.load { 10 }
        try await settle(reading)
        for _ in 0..<3 { await Task.yield() }
        XCTAssertEqual(reading.value, 10)
        reading.clear()
        XCTAssertNil(reading.value)
        XCTAssertFalse(reading.failed)
    }

    func testSettingsSearchAndUsageCommand() async throws {
        XCTAssertEqual(SettingsPage.allCases.count, 22)
        for page in SettingsPage.allCases {
            XCTAssertTrue(page.matches(page.info.title))
            XCTAssertEqual(OfficialDestination.guide(for: page).scheme, "https")
        }
        for word in ["USAGE", "额度", "账户 剩余", "credits", "用量", "Token"] {
            XCTAssertTrue(SettingsPage.usage.matches(word))
        }
        XCTAssertFalse(SettingsPage.passwords.matches("credits"))
        XCTAssertEqual(ComposerAction.parse("/usage")?.action, .usage)
    }

    func testAccountEventOutsideThreadAndDraftPreservation() async throws {
        let suite = "studio.somnis.tests.\(UUID().uuidString)"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let studio = StudioStore(directory: folder, preferences: prefs)
        let session = ChatSession(root: folder)
        studio.selected = session
        session.draft = "keep me"
        session.popover = .actions
        studio.openSettings()
        XCTAssertTrue(studio.settingsOpen)
        XCTAssertNil(session.popover)
        studio.closeSettings()
        XCTAssertTrue(studio.selected === session)
        XCTAssertEqual(session.draft, "keep me")
        studio.receive(CodexEvent("account/updated", params: ["reason": "workspaceRoutingReady"]))
        XCTAssertEqual(studio.usage.version, 0)
        studio.receive(CodexEvent("account/updated", params: ["reason": .null]))
        XCTAssertEqual(studio.usage.version, 1)
        XCTAssertFalse(studio.canArchive(session))
        studio.state = .ready
        session.threadID = "sample"
        XCTAssertFalse(studio.canArchive(session))
        session.draft = ""
        XCTAssertTrue(studio.canArchive(session))
        session.turnID = "active"
        XCTAssertFalse(studio.canArchive(session))
    }
}
