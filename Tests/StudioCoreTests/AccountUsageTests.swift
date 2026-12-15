import Foundation
import XCTest
@testable import StudioCore

final class AccountUsageTests: XCTestCase {
    func testRetryPolicyIsLimitedToTransientAccountReads() {
        XCTAssertTrue(CodexClient.canRetryUsage(StudioError("network timeout")))
        XCTAssertTrue(CodexClient.canRetryUsage(StudioError("account/usage/read 超时")))
        XCTAssertFalse(CodexClient.canRetryUsage(StudioError("HTTP 429 network")))
        XCTAssertFalse(CodexClient.canRetryUsage(StudioError("timeout", code: -32601)))
        XCTAssertFalse(CodexClient.canRetryUsage(StudioError("HTTP 401 unauthorized")))
        XCTAssertFalse(CodexClient.canRetryUsage(StudioError("unsupported account")))
    }

    func testWeeklyOnlyHasNoInventedShortWindowOrZeroBalance() throws {
        let fetchedAt = Date(timeIntervalSince1970: 100)
        let result = try AccountQuota([
            "rateLimits": ["limitId": "codex", "planType": "pro",
                           "primary": ["usedPercent": .double(23.5), "windowDurationMins": 10_080, "resetsAt": 1_900_000_000],
                           "secondary": .null, "credits": .null]
        ], fetchedAt: fetchedAt)
        XCTAssertEqual(result.fetchedAt, fetchedAt)
        XCTAssertEqual(result.pools.count, 1)
        XCTAssertEqual(result.main?.windows.count, 1)
        let window = try XCTUnwrap(result.main?.windows.first)
        XCTAssertEqual(window.label, "周额度")
        XCTAssertEqual(window.remaining, 76.5)
        XCTAssertEqual(window.resetDate?.timeIntervalSince1970, 1_900_000_000)
        XCTAssertEqual(result.plan, "pro")
        XCTAssertNil(result.balance)
        XCTAssertNil(result.resetCredits)
        XCTAssertNil(result.ordinaryUsageAllowed)
    }

    func testMultipleBucketsPreferPrimaryAndRetainNonNullMetadata() throws {
        let quota = try AccountQuota([
            "ordinaryUsageAllowed": false,
            "rateLimitResetCredits": ["availableCount": 0],
            "rateLimits": ["primary": ["usedPercent": 0], "credits": ["unlimited": false, "hasCredits": true, "balance": "1234.560007"]],
            "rateLimitsByLimitId": [
                "codex": ["limitName": "Main", "credits": .null,
                          "primary": ["usedPercent": 15, "windowDurationMins": 300],
                          "secondary": ["usedPercent": 101, "windowDurationMins": 10_080]],
                "aux": ["limitName": "Other", "normalModelSlug": "model", "primary": ["usedPercent": 2, "windowDurationMins": 1_440]],
                "alias": ["limitId": "codex", "primary": ["usedPercent": 60]]
            ]
        ])
        XCTAssertEqual(quota.pools.map(\.id), ["codex", "aux"])
        XCTAssertEqual(quota.main?.title, "Main")
        XCTAssertEqual(quota.pools[1].model, "model")
        XCTAssertEqual(quota.pools[1].windows.first?.label, "每日额度")
        XCTAssertEqual(quota.main?.windows.map(\.remaining), [85, 0])
        XCTAssertEqual(quota.main?.windows.first?.label, "5 小时额度")
        XCTAssertEqual(quota.balance?.balance, Decimal(1_234_560_007) / 1_000_000)
        XCTAssertEqual(quota.resetCredits, 0)
        XCTAssertEqual(quota.ordinaryUsageAllowed, false)
    }

    func testCreditShapesAndSpendUnitStayDistinctFromQuota() throws {
        let unlimited = try AccountQuota(["rateLimits": ["credits": ["hasCredits": true, "unlimited": true]]])
        XCTAssertEqual(unlimited.balance?.unlimited, true)
        XCTAssertNil(unlimited.balance?.balance)
        XCTAssertTrue(unlimited.main?.windows.isEmpty == true)
        let quota = try AccountQuota(["rateLimits": [
            "spendControlReached": true, "rateLimitReachedType": "workspace_member_usage_limit_reached",
            "individualLimit": ["limit": "10", "used": "10.000003", "unit": "usd", "remainingPercent": 0, "resetsAt": 600],
            "credits": ["hasCredits": false, "unlimited": false, "balance": "0.00"]
        ]])
        XCTAssertEqual(quota.balance?.balance, Decimal.zero)
        XCTAssertEqual(quota.main?.spendReached, true)
        XCTAssertEqual(quota.main?.individual?.unit, "usd")
        XCTAssertEqual(quota.main?.individual?.remaining, 0)
        XCTAssertEqual(quota.main?.individual?.resetDate, Date(timeIntervalSince1970: 600))
        XCTAssertNil(quota.ordinaryUsageAllowed)
    }

    func testDiscardMalformedAndDoNotInferRecoveryFromDate() throws {
        XCTAssertThrowsError(try AccountQuota(["rateLimits": .null]))
        XCTAssertThrowsError(try AccountQuota(["rateLimits": ["primary": ["usedPercent": -5]]]))
        let result = try AccountQuota([
            "ordinaryUsageAllowed": false,
            "rateLimits": ["primary": ["usedPercent": 0, "windowDurationMins": 90, "resetsAt": 3],
                           "secondary": ["usedPercent": "40"],
                           "credits": ["hasCredits": true, "unlimited": false, "balance": "3.5x"]],
            "rateLimitResetCredits": ["availableCount": -1]
        ])
        XCTAssertNil(result.balance?.balance)
        XCTAssertNil(result.resetCredits)
        XCTAssertEqual(result.main?.windows.map(\.label), ["90 分钟额度"])
        XCTAssertEqual(result.main?.windows.first?.remaining, 100)
        XCTAssertEqual(result.ordinaryUsageAllowed, false)
    }

    func testDailyStatsAreSortedDeduplicatedAndRespectCalendarGaps() {
        let summary = AccountActivity([
            "summary": ["lifetimeTokens": 12_345_678_912, "peakDailyTokens": 123, "currentStreakDays": 10, "longestStreakDays": 20],
            "dailyUsageBuckets": [["startDate": "2024-03-01", "tokens": 0],
                                  ["startDate": "2024-02-29", "tokens": 7],
                                  ["startDate": "2024-02-29", "tokens": 99],
                                  ["startDate": "2024-02-30", "tokens": 11],
                                  ["startDate": "2024-02-09", "tokens": 8],
                                  ["startDate": "2024-02-28", "tokens": -1],
                                  ["startDate": "----------", "tokens": 1]]
        ])
        XCTAssertEqual(summary.total, 12_345_678_912)
        XCTAssertEqual(summary.days.map(\.tokens), [8, 7, 0])
        XCTAssertEqual(summary.recentDays(7).map(\.tokens), [7, 0])
        XCTAssertEqual(summary.recentDays(1).map(\.tokens), [0])
        XCTAssertTrue(summary.recentDays(0).isEmpty)
        XCTAssertNil(summary.longestTurn)
        XCTAssertNil(AccountActivity([:]).total)
    }

    func testThreadEstimatesRemainScopedAndPreserveMicrounits() throws {
        let json: JSON = ["threadId": "alpha", "estimatedUsageCreditsMicros": 345_678,
                          "groups": [["estimatedUsageCreditsMicros": 1, "model": "sample", "totalTokens": 3]]]
        let cost = try XCTUnwrap(ThreadCost(json, thread: "alpha"))
        XCTAssertEqual(cost.credits, Decimal(345_678) / 1_000_000)
        XCTAssertEqual(cost.groups.first?.credits, Decimal(1) / 1_000_000)
        XCTAssertNil(ThreadCost(json, thread: "beta"))
        XCTAssertNil(ThreadCost(.null, thread: "alpha"))
        XCTAssertNil(ThreadCost(["threadId": "alpha"], thread: "alpha"))
    }

    func testOnlyDisplayableMetadataIsExtractedForAccountPages() throws {
        let voices = try AccountDetail.voices.rows(["selected": "b",
            "voices": [["voice": "a", "name": "First"], ["voice": "b", "name": "Second"]]])
        XCTAssertEqual(voices.first?.name, "Second")
        XCTAssertEqual(voices.first?.badge, "当前语音")
        let plugin: JSON = ["id": "test", "installed": true, "enabled": true,
                            "name": "fallback", "interface": ["displayName": "Tool"], "localVersion": "1"]
        let plugins = try AccountDetail.plugins.rows(["marketplaces": [["name": "Example", "plugins": [
            plugin, plugin, ["id": "other", "name": "Disabled", "installed": false]
        ]]]])
        XCTAssertEqual(plugins.map(\.name), ["Tool"])
        XCTAssertEqual(plugins.first?.detail, "Example · 1")
        let connections = try AccountDetail.connections.rows(["apps": [["id": "test", "runtimeName": "Name",
                                                                         "enabled": false, "callable": true]]])
        XCTAssertEqual(connections.first?.badge, "已停用")
        XCTAssertTrue(try AccountDetail.security.rows(["notice": .null]).isEmpty)
        XCTAssertThrowsError(try AccountDetail.memory.rows([:]))
        XCTAssertEqual(try AccountDetail.memory.rows(["v2Ready": true, "v2ConsolidatedThreads": 0]).first?.badge, "已就绪")
    }
}
