import Foundation
import Observation
import StudioCore

/// Single-flight read. A failed refresh keeps the timestamped, last good value.
/// Account changes invalidate pending work even when its transport can't cancel.
@MainActor @Observable final class AccountReading<Value: Sendable> {
    private(set) var value: Value?
    private(set) var loading = false
    private(set) var failed = false
    @ObservationIgnored private var lastSuccess: Date?
    @ObservationIgnored private var work: Task<Void, Never>?

    func load(ifOlderThan age: TimeInterval = 0, fetch: @escaping @MainActor () async throws -> Value) {
        guard !loading else { return }
        if age > 0, !failed, let lastSuccess, Date().timeIntervalSince(lastSuccess) < age { return }
        loading = true
        failed = false
        work = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.loading = false
                    self?.work = nil
                }
            }
            do {
                let fresh = try await fetch()
                guard !Task.isCancelled else { return }
                self?.value = fresh
                self?.lastSuccess = Date()
            } catch {
                // Transport errors can contain private server or account details.
                if !Task.isCancelled { self?.failed = true }
            }
        }
    }

    func clear() {
        work?.cancel()
        work = nil
        value = nil
        loading = false
        failed = false
        lastSuccess = nil
    }
}

@MainActor @Observable final class AccountStore {
    let quota = AccountReading<AccountQuota>()
    let activity = AccountReading<AccountActivity>()
    private(set) var version = 0
    @ObservationIgnored private var scheduledRefresh: Task<Void, Never>?

    func clear() {
        scheduledRefresh?.cancel()
        scheduledRefresh = nil
        quota.clear()
        activity.clear()
        version += 1
    }

    /// The rolling event is sparse and can omit credits, plans and other pools.
    /// Coalesce bursts into a full read instead of replacing good data with null.
    func scheduleRefresh(_ refresh: @escaping @MainActor () -> Void) {
        guard scheduledRefresh == nil else { return }
        let elapsed = quota.value.map { Date().timeIntervalSince($0.fetchedAt) } ?? 0
        let delay = max(2, 15 - max(0, elapsed))
        scheduledRefresh = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                while self?.quota.loading == true { try await Task.sleep(for: .seconds(1)) }
                try Task.checkCancellation()
                self?.scheduledRefresh = nil
                refresh()
            } catch { return }
        }
    }
}

extension StudioStore {
    var accountTitle: String {
        if auth?.needsLogin == true { return "等待登录" }
        switch auth?.type {
        case "chatgpt", "chatgptAuthTokens": return "ChatGPT"
        case "apiKey": return "API Key"
        default: return auth?.type ?? (connected ? "Codex 账户" : "未连接")
        }
    }

    var planName: String? { (usage.quota.value?.plan ?? auth?.plan)?.capitalized }

    var canReadAccount: Bool { connected && !closing && auth?.needsLogin != true }

    func refreshUsage(ifOlderThan age: TimeInterval = 0, activity: Bool = false) {
        guard canReadAccount else { return }
        usage.quota.load(ifOlderThan: age) { [client] in try await client.quota() }
        if activity { usage.activity.load(ifOlderThan: age) { [client] in try await client.activity() } }
    }

    func usageChanged() {
        guard canReadAccount else { return }
        usage.scheduleRefresh { [weak self] in
            guard let self else { return }
            refreshUsage(ifOlderThan: 10, activity: settingsOpen && settingsPage == .usage)
        }
    }

    func openSettings(_ page: SettingsPage = .usage) {
        selected?.popover = nil
        settingsPage = page
        settingsOpen = true
    }

    func closeSettings() {
        settingsOpen = false
        selected?.unread = false
        refreshBadge()
        focusRequest += 1
    }
}
