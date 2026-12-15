import Charts
import SwiftUI
import StudioCore

struct ActivityView: View {
    @Environment(StudioStore.self) private var studio
    @State private var period = 30

    var body: some View {
        let reading = studio.usage.activity
        SettingsSection("") {
            HStack {
                Text("Token 用量").font(.system(size: 15, weight: .semibold))
                Spacer()
                if reading.value?.days.isEmpty == false {
                    Picker("显示天数", selection: $period) {
                        ForEach([7, 30, 90], id: \.self) { Text("\($0) 天").tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 191)
                }
            }
            if reading.failed {
                ProblemBanner(message: reading.value == nil ? "历史统计暂不可用。" : "更新失败，显示上次统计。", action: "重试") {
                    studio.refreshUsage(activity: true)
                }
            }
            if let data = reading.value {
                if !data.days.isEmpty {
                    UsageBars(days: data.recentDays(period)).id(period)
                } else {
                    SettingsNote("账户没有返回每日统计。")
                }
                HStack(alignment: .top, spacing: 20) {
                    if let total = data.total { metric("累计 Token", total.formatted()) }
                    if let peak = data.peak { metric("单日最高", peak.formatted()) }
                    if let streak = data.streak { metric("已连续使用", "\(streak) 天") }
                }.padding(.top, 5)
                let caption = [data.longestStreak.map { "最长连续使用 \($0) 天" },
                               data.longestTurn.map { "最长任务 " + Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes, .seconds], maximumUnitCount: 2)) }]
                    .compactMap { $0 }.joined(separator: "   ·   ")
                if !caption.isEmpty { SettingsNote(caption) }
            } else if !reading.failed {
                ProgressView("正在读取每日统计…").controlSize(.small)
            }
        }
    }

    private func metric(_ label: String, _ amount: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(amount).font(.system(size: 17, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct UsageBars: View {
    let days: [AccountActivity.Day]
    @State private var active: AccountActivity.Day?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                if let day = active ?? days.last {
                    Text(active == nil ? "统计截至 " + day.id : day.id).foregroundStyle(.secondary)
                    Text("当日 " + day.tokens.formatted() + " tokens").fontWeight(.medium)
                }
            }.font(.callout).monospacedDigit()
            Chart(days) { day in
                BarMark(x: .value("日期", day.date, unit: .day), y: .value("Token", day.tokens))
                    .cornerRadius(2)
                    .foregroundStyle(Color.accentColor.opacity(active == nil || day == active ? 0.88 : 0.36))
                    .accessibilityLabel(day.id)
                    .accessibilityValue(day.tokens.formatted() + " tokens")
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                    AxisGridLine()
                    AxisValueLabel(format: Decimal.FormatStyle.number.notation(.compactName).precision(.significantDigits(1...3)))
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) {
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        guard case .active(let point) = phase, let frame = proxy.plotFrame,
                              geo[frame].contains(point),
                              let date = proxy.value(atX: point.x - geo[frame].minX, as: Date.self) else {
                            active = nil
                            return
                        }
                        let calendar = Calendar(identifier: .gregorian)
                        active = days.first { calendar.isDate($0.date, inSameDayAs: date) }
                    }
                }
            }
            .frame(height: 154)
        }
    }
}
