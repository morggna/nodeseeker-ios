import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab = 0

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        TabView(selection: $selectedTab) {
            FeedView()
                .tabItem {
                    Label("动态", systemImage: "dot.radiowaves.left.and.right")
                }
                .tag(0)

            SubscriptionsView()
                .tabItem {
                    Label("订阅", systemImage: "bell.badge")
                }
                .tag(1)

            StatsView()
                .tabItem {
                    Label("统计", systemImage: "chart.bar.xaxis")
                }
                .tag(2)

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape")
                }
                .tag(3)
        }
        .tint(palette.activeBlue)
        .toolbarBackground(palette.barBackground, for: .tabBar)
        .task {
            await store.bootstrapAfterLaunch()
        }
    }
}
