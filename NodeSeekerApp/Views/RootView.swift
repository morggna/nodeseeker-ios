import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var notificationRouter = NotificationRouter.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @State private var deepLinkSheet: SafariSheetItem?

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        ZStack(alignment: .bottom) {
            Group {
                if store.session != nil {
                    MainTabView()
                } else {
                    SignInView()
                }
            }

            if let message = store.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: store.toastIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(store.toastIsError ? Color.red : Color.green)
                    Text(message)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(palette.cardSurfaceOpaque, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 1))
                .shadow(color: palette.cardShadow, radius: 12, y: 4)
                .padding(.horizontal, 20)
                .padding(.bottom, 76)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: store.toastMessage)
        .onAppear {
            consumePendingNotificationURL()
        }
        .onChange(of: notificationRouter.pendingPostURL) { _, _ in
            consumePendingNotificationURL()
        }
        .sheet(item: $deepLinkSheet) { item in
            SafariView(url: item.url)
                .ignoresSafeArea()
        }
    }

    private func consumePendingNotificationURL() {
        guard let url = notificationRouter.consume() else { return }
        if store.postOpenMode == .externalSafari {
            openURL(url)
        } else {
            deepLinkSheet = SafariSheetItem(url: url)
        }
    }
}
