import SwiftUI
import StudioCore

struct AccountList: View {
    @Environment(StudioStore.self) private var studio
    let kind: AccountDetail
    let title: String
    let empty: String
    @State private var rows = AccountReading<[AccountRow]>()
    @State private var query = ""

    var body: some View {
        SettingsSection("") {
            HStack {
                Text(title).font(.system(size: 15, weight: .semibold))
                if let total = rows.value?.count, total > 1 { Text(total.formatted()).foregroundStyle(.secondary) }
                Spacer()
                if rows.loading { ProgressView().controlSize(.small) }
                else if studio.canReadAccount {
                    IconAction(icon: "arrow.clockwise", title: "刷新", action: reload)
                }
            }
            if !studio.canReadAccount {
                AccountReconnect()
            } else {
                if rows.failed {
                    ProblemBanner(message: "本次读取失败。请检查账户和本机 Codex 是否支持此功能。", action: "重试", perform: reload)
                }
                if let all = rows.value {
                    if all.isEmpty { SettingsNote(empty) }
                    else {
                        if all.count > 5 {
                            TextField("筛选" + title, text: $query).textFieldStyle(.roundedBorder)
                        }
                        let results = all.filter { row in
                            query.isEmpty || [row.name, row.detail, row.badge].contains { $0.localizedCaseInsensitiveContains(query) }
                        }
                        if results.isEmpty { SettingsNote("没有匹配项。") }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(results) { row in
                                HStack(alignment: .firstTextBaseline, spacing: 16) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(row.name).fontWeight(.medium)
                                        if !row.detail.isEmpty { SettingsNote(row.detail) }
                                    }
                                    .textSelection(.enabled)
                                    Spacer(minLength: 0)
                                    if !row.badge.isEmpty { Text(row.badge).font(.callout).foregroundStyle(.secondary).fixedSize() }
                                }.padding(.vertical, 11)
                                if row.id != results.last?.id { Divider() }
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: studio.usage.version, initial: true) { _, _ in
            rows.clear()
            reload()
        }
        .onChange(of: studio.canReadAccount) { _, canRead in
            if canRead { reload() } else { rows.clear() }
        }
        .onDisappear { rows.clear() }
    }

    private func reload() {
        guard studio.canReadAccount else { return }
        rows.load { [client = studio.client, kind] in try await client.accountDetails(kind) }
    }
}
