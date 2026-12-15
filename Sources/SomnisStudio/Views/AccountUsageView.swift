import SwiftUI
import StudioCore

private func percent(_ value: Double) -> String {
    (value / 100).formatted(.percent.precision(.fractionLength(0...2)))
}

private func quotaDate(_ date: Date) -> String {
    date.formatted(.dateTime.year().month(.defaultDigits).day().hour().minute())
}

/// Compact, always accessible from an empty workspace as well as a conversation.
struct QuotaShortcut: View {
    @Environment(StudioStore.self) private var studio
    @AppStorage("hideUsage") private var hidden = false
    @State private var hovered = false

    var body: some View {
        let reading = studio.usage.quota
        Button { studio.openSettings() } label: {
            HStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.67percent").frame(width: 14)
                if !hidden, let main = reading.value?.main, !main.windows.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(main.windows.enumerated()), id: \.offset) { _, window in
                            HStack(spacing: 3) {
                                Text(window.label + "剩余").lineLimit(1)
                                Spacer(minLength: 0)
                                Text(percent(window.remaining)).monospacedDigit().fontWeight(.semibold)
                                    .foregroundStyle(window.remaining <= 10 ? Color.orange : .primary)
                            }
                        }
                    }
                } else {
                    Text(!hidden && reading.loading ? "正在读取用量…" : "用量与额度")
                    Spacer(minLength: 0)
                }
                if !hidden && reading.failed {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                } else {
                    Image(systemName: "chevron.right").font(.caption2.weight(.medium)).foregroundStyle(.tertiary)
                }
            }
            .font(.callout).padding(.horizontal, 7).padding(.vertical, 8).contentShape(Rectangle())
            .background(.primary.opacity(hovered ? 0.065 : 0), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .help(reading.failed ? "刷新失败，点按查看上次更新或重试" : "查看账户用量、重置时间和积分  ⇧⌘U")
    }
}

struct UsageActions: View {
    @Environment(StudioStore.self) private var studio
    @AppStorage("hideUsage") private var hidden = false

    var body: some View {
        let reading = studio.usage.quota
        let busy = reading.loading || studio.usage.activity.loading
        HStack(spacing: 6) {
            if let date = reading.value?.fetchedAt, !hidden {
                Text("额度更新于 \(date.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .help(quotaDate(date))
            }
            IconAction(icon: hidden ? "eye.slash" : "eye", title: hidden ? "显示用量" : "隐藏用量", size: 28) {
                hidden.toggle()
            }
            if busy {
                ProgressView().controlSize(.small).frame(width: 28, height: 28).help("正在更新")
            } else {
                IconAction(icon: "arrow.clockwise", title: "刷新额度和用量  ⌘R", size: 28) {
                    studio.refreshUsage(activity: true)
                }.disabled(!studio.canReadAccount)
            }
        }
    }
}

struct AccountUsageView: View {
    @Environment(StudioStore.self) private var studio
    @AppStorage("hideUsage") private var hidden = false

    var body: some View {
        let quota = studio.usage.quota
        VStack(alignment: .leading, spacing: 25) {
            if !studio.canReadAccount {
                AccountReconnect()
            } else {
                if quota.failed {
                    ProblemBanner(message: quota.value == nil ? "暂时无法读取账户额度，请检查登录或稍后重试。" :
                                    "本次刷新失败。下方保留上次读取的额度。", action: "重试") {
                        studio.refreshUsage()
                    }
                }
                if let data = quota.value {
                    QuotaDetails(data: data)
                } else if !quota.failed {
                    ProgressView("正在读取账户额度…").controlSize(.small).padding(.vertical, 16)
                }
                Divider()
                if hidden {
                    SettingsNote("已隐藏账户用量、积分和历史趋势。点击右上角的眼睛图标即可显示。")
                } else {
                    ActivityView()
                }
            }
            Divider()
            HStack {
                Link("在官网查看用量 ↗", destination: OfficialDestination.usage)
                Spacer()
                Button("查看账单", systemImage: "creditcard") { studio.settingsPage = .billing }.buttonStyle(.link)
            }.font(.callout)
            SettingsNote("显示当前登录账户由 Codex 返回的额度周期。重置时间使用本机时区，Token 统计与剩余额度分别计算。")
        }
        .onAppear { studio.refreshUsage(ifOlderThan: 30, activity: true) }
    }
}

private struct QuotaDetails: View {
    @Environment(StudioStore.self) private var studio
    @AppStorage("hideUsage") private var hidden = false
    let data: AccountQuota

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack(spacing: 7) {
                Text([studio.accountTitle, studio.planName].compactMap { $0 }.joined(separator: " "))
                    .font(.system(size: 16, weight: .semibold))
                if !hidden, let allowed = data.ordinaryUsageAllowed {
                    Image(systemName: allowed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(allowed ? Color.green : .orange)
                    Text(allowed ? "套餐额度可用" : "套餐额度暂不可用").font(.callout).foregroundStyle(.secondary)
                }
            }
            ForEach(data.pools) { pool in
                if data.pools.count > 1 || pool.id != "codex" {
                    Text([pool.title, pool.model].compactMap { $0 }.joined(separator: " · ")).font(.headline)
                }
                if pool.windows.isEmpty && pool.individual == nil {
                    SettingsNote("Codex 尚未提供这个额度池的剩余比例。")
                }
                ForEach(Array(pool.windows.enumerated()), id: \.offset) { _, window in
                    QuotaMeter(title: window.label, remaining: window.remaining, reset: window.resetDate,
                               detail: "已用 " + percent(window.usedPercent))
                }
                if let personal = pool.individual {
                    QuotaMeter(title: personal.unit.map { "个人用量上限 · " + ($0 == "usd" ? "USD" : $0) } ?? "个人用量上限",
                               remaining: personal.remaining, reset: personal.resetDate,
                               detail: "已用 \(personal.used.formatted()) / \(personal.limit.formatted())")
                }
                if !hidden && (pool.reached != nil || pool.spendReached == true) {
                    Label(pool.spendReached == true ? "已达到支出上限" : "已达到用量限制", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        if data.balance != nil || data.resetCredits != nil {
            Divider()
            HStack(alignment: .top, spacing: 25) {
                if let credit = data.balance {
                    CreditSummary(credit: credit)
                }
                if let count = data.resetCredits {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("可用重置次数").font(.callout).foregroundStyle(.secondary)
                        Text(hidden ? "•••" : "\(count) 次").font(.title2.weight(.semibold)).monospacedDigit()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

struct CreditSummary: View {
    @AppStorage("hideUsage") private var hidden = false
    let credit: CreditBalance

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("积分余额 · Credits").font(.callout).foregroundStyle(.secondary)
            Text(label).font(.title2.weight(.semibold)).monospacedDigit().textSelection(.enabled)
                .help(hidden ? "已隐藏" : credit.balance?.description ?? label)
            if !hidden && !credit.hasCredits && !credit.unlimited && credit.balance != nil {
                SettingsNote("当前无可用积分")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var label: String {
        if hidden { return "••••" }
        if credit.unlimited { return "不限量" }
        if let balance = credit.balance { return balance.formatted(.number.precision(.fractionLength(2))) }
        return credit.hasCredits ? "有可用积分，余额未提供" : "无可用积分"
    }
}

private struct QuotaMeter: View {
    @AppStorage("hideUsage") private var hidden = false
    let title: String
    let remaining: Double
    let reset: Date?
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.body.weight(.medium))
                Spacer()
                Text("剩余").font(.callout).foregroundStyle(.secondary)
                Text(hidden ? "•••" : percent(remaining))
                    .font(.system(size: 23, weight: .semibold)).monospacedDigit()
            }
            if hidden {
                Capsule().fill(.primary.opacity(0.08)).frame(height: 7)
            } else {
                Capsule().fill(.primary.opacity(0.09)).frame(height: 7)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule().fill(remaining <= 10 ? Color.orange : .accentColor)
                                .frame(width: geo.size.width * remaining / 100)
                        }
                    }
                    .accessibilityElement().accessibilityLabel(title + "剩余比例").accessibilityValue(percent(remaining))
                HStack {
                    Text(detail)
                    Spacer()
                    if let reset {
                        Text("\(quotaDate(reset)) 重置").help(reset.formatted(date: .complete, time: .complete))
                    } else { Text("重置时间未提供") }
                }.monospacedDigit().font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct AccountReconnect: View {
    @Environment(StudioStore.self) private var studio
    var body: some View {
        if studio.connecting {
            ProgressView("正在连接 Codex…").controlSize(.small)
        } else {
            SettingsNote(studio.auth?.needsLogin == true ? "请在终端运行 codex login 登录，然后重新连接。" : "尚未连接本机 Codex。")
            Button("重新连接") { Task { await studio.connect() } }.disabled(!studio.running.isEmpty)
        }
    }
}

struct ThreadCostView: View {
    @Environment(StudioStore.self) private var studio
    @AppStorage("hideUsage") private var hidden = false
    let thread: String
    @State private var cost = AccountReading<ThreadCost?>()

    var body: some View {
        if !hidden {
            HStack {
                Text("会话预估积分")
                Spacer()
                if cost.loading { ProgressView().controlSize(.mini) }
                else {
                    if cost.failed { Text("查询失败").foregroundStyle(.secondary) }
                    else if let result = cost.value {
                        Text(result?.credits.formatted() ?? "未提供").foregroundStyle(.secondary)
                    }
                    Button(cost.value == nil && !cost.failed ? "查询" : "刷新") {
                        cost.load { [client = studio.client] in try await client.cost(thread: thread) }
                    }.disabled(!studio.canReadAccount)
                }
            }.onDisappear { cost.clear() }
            if let result = cost.value, let result, !result.groups.isEmpty {
                DisclosureGroup("积分明细") {
                    ForEach(Array(result.groups.enumerated()), id: \.offset) { _, group in
                        LabeledContent([group.model, group.effort.map(effortLabel), group.speed].compactMap { $0 }
                            .joined(separator: " · "), value: group.credits.formatted())
                    }
                }.font(.callout)
            }
        }
    }
}
