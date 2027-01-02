import SwiftUI

struct UsageTabView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var usageStore = UsageStore.shared
    @State private var showResetConfirm = false

    private var last7Days: [(label: String, count: Int)] {
        let cal = Calendar.current
        let today = Date()
        let keyFmt = DateFormatter()
        keyFmt.dateFormat = "yyyy-MM-dd"
        let shortFmt = DateFormatter()
        shortFmt.dateFormat = "MM/dd"

        return (0..<7).reversed().map { offset in
            let date = cal.date(byAdding: .day, value: -offset, to: today) ?? today
            let key = keyFmt.string(from: date)
            let label = offset == 0 ? "今天" : shortFmt.string(from: date)
            return (label, usageStore.usage.dailyCounts[key] ?? 0)
        }
    }

    private var topApps: [UsageStats.AppUsageEntry] {
        usageStore.usage.appCounts.values
            .sorted { $0.count > $1.count }
            .prefix(8)
            .map { $0 }
    }

    private var topTriggers: [(String, Int)] {
        usageStore.usage.triggerCounts.sorted { $0.value > $1.value }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // KPI Summary Cards
                HStack(spacing: 12) {
                    UsageMetricCard(
                        title: "累计瞬切次数",
                        value: "\(usageStore.usage.totalSwitches)",
                        icon: "bolt.fill",
                        tint: .blue
                    )
                    UsageMetricCard(
                        title: "今日切换",
                        value: "\(usageStore.usage.todayCount)",
                        icon: "sun.max.fill",
                        tint: .orange
                    )
                    UsageMetricCard(
                        title: "最常用触发",
                        value: topTriggers.first?.0 ?? "—",
                        icon: "keyboard",
                        tint: .purple
                    )
                }

                // 7-Day Activity Chart
                KDSettingsCard("最近 7 天使用趋势") {
                    let maxCount = max(1, last7Days.map(\.count).max() ?? 1)
                    HStack(alignment: .bottom, spacing: 14) {
                        ForEach(Array(last7Days.enumerated()), id: \.offset) { _, day in
                            VStack(spacing: 6) {
                                Text("\(day.count)")
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Color.accentColor, Color.accentColor.opacity(0.65)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .frame(
                                        height: max(6, CGFloat(day.count) / CGFloat(maxCount) * 86)
                                    )
                                Text(day.label)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(16)
                    .frame(height: 142)
                }

                // Top Switched Apps
                KDSettingsCard("最常切换的应用") {
                    if topApps.isEmpty {
                        Text("开始使用瞬切 KeyDeck 后，这里将记录你的高频应用排行。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .padding(16)
                    } else {
                        let maxVal = max(1, topApps.first?.count ?? 1)
                        ForEach(Array(topApps.enumerated()), id: \.element.id) { idx, entry in
                            HStack(spacing: 12) {
                                Image(nsImage: IconCache.shared.icon(for: entry.path))
                                    .resizable()
                                    .frame(width: 26, height: 26)
                                Text(entry.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .frame(width: 130, alignment: .leading)
                                    .lineLimit(1)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.06))
                                        Capsule()
                                            .fill(Color.accentColor.opacity(0.82))
                                            .frame(width: max(8, geo.size.width * CGFloat(entry.count) / CGFloat(maxVal)))
                                    }
                                }
                                .frame(height: 8)
                                Text("\(entry.count) 次")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 56, alignment: .trailing)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            if idx + 1 < topApps.count {
                                KDCardDivider()
                            }
                        }
                    }
                }

                // Trigger Breakdown + Reset
                HStack {
                    if !topTriggers.isEmpty {
                        Text("触发统计：" + topTriggers.prefix(4).map { "\($0.0) (\($0.1))" }.joined(separator: "  ·  "))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("清空用量统计", role: .destructive) {
                        showResetConfirm = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .confirmationDialog("确定清空所有切换用量统计吗？", isPresented: $showResetConfirm) {
            Button("清空用量统计", role: .destructive) {
                store.resetUsage()
            }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct UsageMetricCard: View {
    let title: String
    let value: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
