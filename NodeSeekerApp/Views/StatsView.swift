import Charts
import SwiftUI

struct StatsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var categoryChartStyle: CategoryChartStyle = .bar

    private enum CategoryChartStyle: String, CaseIterable, Identifiable {
        case bar = "条形图"
        case donut = "环形图"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    kpiGrid

                    Picker("统计周期", selection: Binding(
                        get: { store.statsTimeframe },
                        set: { store.changeStatsTimeframe($0) }
                    )) {
                        ForEach(StatsTimeframe.allCases) { tf in
                            Text(tf.label).tag(tf)
                        }
                    }
                    .pickerStyle(.segmented)

                    hourlyActivityCard
                    categoryBreakdownCard

                    if let lastUpdate = store.stats?.lastUpdate {
                        HStack {
                            Image(systemName: "clock")
                            Text("最近入库：\(NodeSeekerDateParser.fullString(from: lastUpdate))")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("统计")
            .refreshable {
                await store.refreshStats(showErrorToast: true)
            }
            .overlay {
                if store.isLoadingStats && store.stats == nil && store.charts == nil {
                    ProgressView("正在加载统计图表…")
                }
            }
        }
    }

    // MARK: - KPI Cards

    private var kpiGrid: some View {
        let s = store.stats
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            kpiCard(
                title: "总收录帖数",
                value: formatNumber(s?.totalPosts),
                icon: "tray.full.fill",
                tint: .blue
            )
            kpiCard(
                title: "今日新帖",
                value: formatNumber(s?.todayPosts),
                icon: "flame.fill",
                tint: .orange
            )
            kpiCard(
                title: "今日命中",
                value: formatNumber(s?.todayPushed),
                icon: "sparkles",
                tint: .green
            )
            kpiCard(
                title: "订阅规则",
                value: formatNumber(s?.totalSubscriptions ?? store.subscriptions.count),
                icon: "bell.badge.fill",
                tint: .purple
            )
        }
    }

    private func kpiCard(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Spacer()
            }
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    // MARK: - 24h Posting Activity Chart

    private var hourlyActivityCard: some View {
        let hourly = store.charts?.hourly ?? []
        let total24h = hourly.reduce(0) { $0 + $1.count }
        let peak = hourly.max(by: { $0.count < $1.count })
        let referenceNow = Date()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("近 24 小时发帖趋势")
                        .font(.headline)
                    Text("共 \(total24h) 帖" + (peak.map { " · 峰值 \($0.count) 帖/时" } ?? ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if hourly.isEmpty {
                Text("暂无 24 小时数据")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Chart(hourly) { point in
                    AreaMark(
                        x: .value("小时", point.hour),
                        y: .value("发帖数", point.count)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.32), Color.accentColor.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)

                    LineMark(
                        x: .value("小时", point.hour),
                        y: .value("发帖数", point.count)
                    )
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 2.2))
                    .interpolationMethod(.catmullRom)

                    BarMark(
                        x: .value("小时", point.hour),
                        y: .value("发帖数", point.count)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.22))
                    .cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let idx = value.as(Int.self) {
                                let label = HourlyStatPoint(hour: idx, count: 0, customLabel: nil)
                                    .displayHourLabel(referenceNow: referenceNow)
                                Text(label)
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(height: 190)
            }
        }
        .padding(16)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    // MARK: - Category Breakdown Chart

    private var categoryBreakdownCard: some View {
        let categories = Array((store.charts?.category ?? []).prefix(8))
        let totalCount = max(1, categories.reduce(0) { $0 + $1.count })

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("板块分布")
                        .font(.headline)
                    Text("周期：\(store.statsTimeframe.label) · Top \(categories.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("样式", selection: $categoryChartStyle) {
                    ForEach(CategoryChartStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 132)
            }

            if categories.isEmpty {
                Text("暂无板块分布数据")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if categoryChartStyle == .bar {
                Chart(categories) { item in
                    BarMark(
                        x: .value("帖子数", item.count),
                        y: .value("板块", item.meta.label)
                    )
                    .foregroundStyle(item.meta.color)
                    .cornerRadius(5)
                    .annotation(position: .trailing, alignment: .leading, spacing: 6) {
                        Text("\(item.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisValueLabel()
                            .font(.caption)
                    }
                }
                .frame(height: CGFloat(max(160, categories.count * 32)))
            } else {
                VStack(spacing: 14) {
                    Chart(categories) { item in
                        SectorMark(
                            angle: .value("帖子数", item.count),
                            innerRadius: .ratio(0.58),
                            angularInset: 1.5
                        )
                        .cornerRadius(4)
                        .foregroundStyle(item.meta.color)
                    }
                    .frame(height: 210)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(categories) { item in
                            let pct = Int((Double(item.count) / Double(totalCount) * 100.0).rounded())
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(item.meta.color)
                                    .frame(width: 9, height: 9)
                                Text(item.meta.label)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(item.count) (\(pct)%)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private func formatNumber(_ value: Int?) -> String {
        guard let value else { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
