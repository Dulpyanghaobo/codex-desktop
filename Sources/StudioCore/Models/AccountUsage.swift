import Foundation

/// A duration and percentage supplied by Codex. Do not assume every plan has
/// both a five-hour and a weekly window, or infer entitlement from the clock.
public struct UsageWindow: Equatable, Sendable {
    public let usedPercent: Double
    public let minutes: Int?
    public let resetDate: Date?
    public var remaining: Double { min(100, max(0, 100 - usedPercent)) }

    init?(_ value: JSON) {
        guard let used = value["usedPercent"].numeric, used.isFinite, used >= 0 else { return nil }
        usedPercent = used
        minutes = value["windowDurationMins"].int.flatMap { $0 > 0 ? $0 : nil }
        resetDate = value["resetsAt"].timestamp
    }

    public var label: String {
        guard let minutes else { return "当前额度" }
        if minutes == 10_080 { return "周额度" }
        if minutes == 1_440 { return "每日额度" }
        if minutes.isMultiple(of: 1_440) { return "\(minutes / 1440) 天额度" }
        if minutes.isMultiple(of: 60) { return "\(minutes / 60) 小时额度" }
        return "\(minutes) 分钟额度"
    }
}

public struct CreditBalance: Equatable, Sendable {
    public let unlimited: Bool
    public let hasCredits: Bool
    public let balance: Decimal?
    init?(_ json: JSON) {
        guard let unlimited = json["unlimited"].bool, let hasCredits = json["hasCredits"].bool else { return nil }
        self.unlimited = unlimited
        self.hasCredits = hasCredits
        balance = json["balance"].decimal
    }
}

public struct SpendLimit: Equatable, Sendable {
    public let limit: Decimal
    public let used: Decimal
    public let remaining: Double
    public let resetDate: Date?
    public let unit: String?
    init?(_ json: JSON) {
        guard let limit = json["limit"].decimal, let used = json["used"].decimal,
              let remaining = json["remainingPercent"].numeric, remaining.isFinite else { return nil }
        self.limit = limit
        self.used = used
        unit = json["unit"].nonEmpty
        self.remaining = max(0, min(100, remaining))
        resetDate = json["resetsAt"].timestamp
    }
}

public struct QuotaPool: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let model: String?
    public let plan: String?
    public let windows: [UsageWindow]
    public let credits: CreditBalance?
    public let individual: SpendLimit?
    public let reached: String?
    public let spendReached: Bool?

    init?(_ raw: JSON, fallbackID: String) {
        guard !raw.object.isEmpty else { return nil }
        let limit = raw["limitId"].nonEmpty ?? fallbackID
        id = limit
        title = raw["limitName"].nonEmpty ?? (limit == "codex" ? "Codex" : limit)
        model = raw["normalModelSlug"].nonEmpty
        plan = raw["planType"].nonEmpty
        windows = [raw["primary"], raw["secondary"]].compactMap(UsageWindow.init)
        credits = CreditBalance(raw["credits"])
        individual = SpendLimit(raw["individualLimit"])
        reached = raw["rateLimitReachedType"].nonEmpty
        spendReached = raw["spendControlReached"].bool
        guard !windows.isEmpty || credits != nil || individual != nil || reached != nil ||
                spendReached != nil || plan != nil || raw["limitId"].nonEmpty != nil else { return nil }
    }
}

public struct AccountQuota: Equatable, Sendable {
    public let pools: [QuotaPool]
    public let ordinaryUsageAllowed: Bool?
    public let resetCredits: Int?
    public let fetchedAt: Date
    public var main: QuotaPool? { pools.first }
    public var balance: CreditBalance? { pools.lazy.compactMap(\.credits).first }
    public var plan: String? { pools.lazy.compactMap(\.plan).first }

    public init(_ json: JSON, fetchedAt: Date = Date()) throws {
        let single = json["rateLimits"]
        let mainID = single["limitId"].nonEmpty ?? "codex"
        let buckets = json["rateLimitsByLimitId"].object
        var results = [QuotaPool](), seen = Set<String>()
        func append(_ id: String, _ raw: JSON) {
            guard let pool = QuotaPool(raw, fallbackID: id), seen.insert(pool.id).inserted else { return }
            results.append(pool)
        }
        // Some installations provide credit info only on the compatibility snapshot.
        let primary = single.object.merging(buckets[mainID]?.object ?? [:]) { a, b in b == .null ? a : b }
        append(mainID, .object(primary))
        for key in buckets.keys.sorted() where key != mainID { append(key, buckets[key] ?? .null) }
        guard !results.isEmpty else { throw StudioError("Codex 没有返回账户额度。") }
        pools = results
        ordinaryUsageAllowed = json["ordinaryUsageAllowed"].bool
        resetCredits = json["rateLimitResetCredits"]["availableCount"].int.flatMap { $0 >= 0 ? $0 : nil }
        self.fetchedAt = fetchedAt
    }
}

public struct AccountActivity: Equatable, Sendable {
    public struct Day: Identifiable, Equatable, Sendable {
        public let id: String
        public let tokens: Int
        public let date: Date
        init?(_ json: JSON) {
            guard let key = json["startDate"].string, key.utf8.count == 10,
                  key.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}/) != nil,
                  let tokens = json["tokens"].int, tokens >= 0 else { return nil }
            let parts = key.split(separator: "-").compactMap { Int($0) }
            let calendar = Calendar(identifier: .gregorian)
            let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
            guard components.isValidDate(in: calendar), let value = calendar.date(from: components) else { return nil }
            id = key
            date = value
            self.tokens = tokens
        }
    }

    public let total: Int?
    public let peak: Int?
    public let longestTurn: Int?
    public let streak: Int?
    public let longestStreak: Int?
    public let days: [Day]
    public let fetchedAt: Date

    public func recentDays(_ count: Int) -> [Day] {
        guard count > 0, let last = days.last,
              let from = Calendar(identifier: .gregorian).date(byAdding: .day, value: 1 - count, to: last.date) else { return [] }
        return days.filter { $0.date >= from }
    }

    public init(_ json: JSON, fetchedAt: Date = Date()) {
        let summary = json["summary"]
        total = summary["lifetimeTokens"].int
        peak = summary["peakDailyTokens"].int
        longestTurn = summary["longestRunningTurnSec"].int
        streak = summary["currentStreakDays"].int
        longestStreak = summary["longestStreakDays"].int
        var seen = Set<String>()
        days = json["dailyUsageBuckets"].array.compactMap(Day.init)
            .filter { seen.insert($0.id).inserted }.sorted { $0.id < $1.id }
        self.fetchedAt = fetchedAt
    }
}

public struct ThreadCost: Sendable, Equatable {
    public struct Group: Sendable, Equatable {
        public let model: String?
        public let effort: String?
        public let speed: String?
        public let credits: Decimal
        public let tokens: Int?
        init?(_ raw: JSON) {
            guard let amount = raw["estimatedUsageCreditsMicros"].int else { return nil }
            model = raw["model"].nonEmpty
            effort = raw["reasoningEffort"].nonEmpty
            speed = raw["speed"].nonEmpty
            credits = Decimal(amount) / 1_000_000
            tokens = raw["totalTokens"].int
        }
    }

    public let credits: Decimal
    public let groups: [Group]
    init?(_ raw: JSON, thread: String) {
        guard raw["threadId"].string == thread, let amount = raw["estimatedUsageCreditsMicros"].int else { return nil }
        credits = Decimal(amount) / 1_000_000
        groups = raw["groups"].array.compactMap(Group.init)
    }
}

extension JSON {
    var nonEmpty: String? { string.flatMap { $0.isEmpty ? nil : $0 } }
    fileprivate var numeric: Double? {
        switch self {
        case .double(let n): n
        case .int(let n): Double(n)
        default: nil
        }
    }
    fileprivate var timestamp: Date? {
        guard let value = int, value > 0, value < 253_402_300_800 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(value))
    }
    fileprivate var decimal: Decimal? {
        guard let value = nonEmpty, value.utf8.count <= 64,
              value.wholeMatch(of: /-?[0-9]+(?:\.[0-9]+)?/) != nil else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }
}
