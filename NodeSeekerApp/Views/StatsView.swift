import Charts
import SwiftUI

struct StatsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var categoryChartStyle: CategoryChartStyle = .bar

    private enum CategoryChartStyle: String, CaseIterable, Identifiable {
        case bar = "条形图"
        case donut = "环形图"
        var id: String { rawValue }
    }

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        NavigationStack {
            ZStack {
                StarfieldBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        kpiGrid(palette: palette)

                        Picker("统计周期", selection: Binding(
                            get: { store.statsTimeframe },
                            set: { store.changeStatsTimeframe($0) }
                        )) {
                            ForEach(StatsTimeframe.allCases) { tf in
                                Text(tf.label).tag(tf)
                            }
                        }
                        .pickerStyle(.segmented)

                        hourlyActivityCard(palette: palette)
                        categoryBreakdownCard(palette: palette)

                        if let lastUpdate = store.stats?.lastUpdate {
                            HStack {
                                Image(systemName: "clock")
                                Text("最近入库：\(NodeSeekerDateParser.fullString(from: lastUpdate))")
                            }
                            .font(.caption)
                            .foregroundStyle(palette.textMuted)
                            .padding(.top, 2)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .refreshable {
                    await store.refreshStats(showErrorToast: true)
                }
                .overlay {
                    if store.isLoadingStats && store.stats == nil && store.charts == nil {
                        ProgressView("正在加载统计图表…")
                    }
                }
            }
            .navigationTitle("统计")
            .toolbarBackground(palette.barBackground, for: .navigationBar)
        }
    }

    // MARK: - KPI Cards

    private func kpiGrid(palette: AppPalette) -> some View {
        let s = store.stats
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            kpiCard(
                title: "总收录帖数",
                value: formatNumber(s?.totalPosts),
                icon: "tray.full.fill",
                tint: palette.activeBlue,
                palette: palette
            )
            kpiCard(
                title: "今日新帖",
                value: formatNumber(s?.todayPosts),
                icon: "flame.fill",
                tint: Color(hex: 0xF59E0B),
                palette: palette
            )
            kpiCard(
                title: "今日命中",
                value: formatNumber(s?.todayPushed),
                icon: "sparkles",
                tint: palette.isDark ? Color(hex: 0x4ADE80) : Color(hex: 0x15803D),
                palette: palette
            )
            kpiCard(
                title: "订阅规则",
                value: formatNumber(s?.totalSubscriptions ?? store.subscriptions.count),
                icon: "bell.badge.fill",
                tint: palette.indigoGlow,
                palette: palette
            )
        }
    }

    private func kpiCard(
        title: String,
        value: String,
        icon: String,
        tint: Color,
        palette: AppPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Spacer()
            }
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .foregroundStyle(palette.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            palette.cardSurface,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 1)
        )
        .shadow(color: palette.cardShadow, radius: palette.isDark ? 6 : 3, y: 2)
    }

    // MARK: - 24h Posting Activity Chart

    private func hourlyActivityCard(palette: AppPalette) -> some View {
        let hourly = store.charts?.hourly ?? []
        let total24h = hourly.reduce(0) { $0 + $1.count }
        let peak = hourly.max(by: { $0.count < $1.count })
        let referenceNow = Date()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("近 24 小时发帖趋势")
                        .font(.headline)
                        .foregroundStyle(palette.textPrimary)
                    Text("共 \(total24h) 帖" + (peak.map { " · 峰值 \($0.count) 帖/时" } ?? ""))
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
                Spacer()
            }

            if hourly.isEmpty {
                Text("暂无 24 小时数据")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Chart(hourly) { point in
                    AreaMark(
                        x: .value("小时", point.hour),
                        y: .value("发帖数", point.count)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                palette.activeBlue.opacity(0.36),
                                palette.indigoGlow.opacity(0.04),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)

                    LineMark(
                        x: .value("小时", point.hour),
                        y: .value("发帖数", point.count)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [palette.activeBlue, palette.indigoGlow],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .lineStyle(StrokeStyle(lineWidth: 2.3))
                    .interpolationMethod(.catmullRom)

                    BarMark(
                        x: .value("小时", point.hour),
                        y: .value("发帖数", point.count)
                    )
                    .foregroundStyle(palette.activeBlue.opacity(0.22))
                    .cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(palette.divider)
                        AxisValueLabel {
                            if let idx = value.as(Int.self) {
                                let label = HourlyStatPoint(hour: idx, count: 0, customLabel: nil)
                                    .displayHourLabel(referenceNow: referenceNow)
                                Text(label)
                                    .font(.caption2)
                                    .foregroundStyle(palette.textMuted)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(palette.divider)
                        AxisValueLabel()
                            .foregroundStyle(palette.textMuted)
                    }
                }
                .frame(height: 190)
            }
        }
        .padding(16)
        .background(
            palette.cardSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 1)
        )
        .shadow(color: palette.cardShadow, radius: palette.isDark ? 6 : 3, y: 2)
    }

    // MARK: - Category Breakdown Chart

    private func categoryBreakdownCard(palette: AppPalette) -> some View {
        let categories = Array((store.charts?.category ?? []).prefix(8))
        let totalCount = max(1, categories.reduce(0) { $0 + $1.count })

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("板块分布")
                        .font(.headline)
                        .foregroundStyle(palette.textPrimary)
                    Text("周期：\(store.statsTimeframe.label) · Top \(categories.count)")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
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
                    .foregroundStyle(palette.textSecondary)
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
                            .foregroundStyle(palette.textMuted)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisValueLabel()
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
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
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(item.count) (\(pct)%)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.textMuted)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(
            palette.cardSurface,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 1)
        )
        .shadow(color: palette.cardShadow, radius: palette.isDark ? 6 : 3, y: 2)
    }

    private func formatNumber(_ value: Int?) -> String {
        guard let value else { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
