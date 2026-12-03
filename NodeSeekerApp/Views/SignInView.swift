import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var serverURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isSubmitting = false
    @State private var errorText: String?

    private var canSubmit: Bool {
        !isSubmitting
            && !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        NavigationStack {
            ZStack {
                StarfieldBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 14) {
                                BrandLogoView(size: 56, showBadgeContainer: true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("NodeSeeker")
                                        .font(.system(size: 30, weight: .bold, design: .rounded))
                                        .foregroundStyle(palette.textPrimary)
                                    Text("Nodedaily 原生监控与阅读客户端")
                                        .font(.footnote)
                                        .foregroundStyle(palette.textSecondary)
                                }
                            }
                        }
                        .padding(.top, 36)

                        VStack(spacing: 16) {
                            fieldBlock(title: "服务器地址 (HTTPS)", palette: palette) {
                                TextField("https://ns.nouo.net", text: $serverURL)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .keyboardType(.URL)
                                    .foregroundStyle(palette.textPrimary)
                            }
                            fieldBlock(title: "用户名", palette: palette) {
                                TextField("输入 NodeSeeker 用户名", text: $username)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .textContentType(.username)
                                    .foregroundStyle(palette.textPrimary)
                            }
                            fieldBlock(title: "密码", palette: palette) {
                                SecureField("输入密码", text: $password)
                                    .textContentType(.password)
                                    .submitLabel(.go)
                                    .foregroundStyle(palette.textPrimary)
                                    .onSubmit(submit)
                            }
                        }
                        .padding(18)
                        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 1)
                        )
                        .shadow(
                            color: palette.isDark ? palette.indigoGlow.opacity(0.18) : palette.cardShadow,
                            radius: palette.isDark ? 18 : 8,
                            y: palette.isDark ? 0 : 4
                        )

                        if let errorText {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.footnote)
                                Text(errorText)
                                    .font(.footnote)
                            }
                            .foregroundStyle(.red)
                        }

                        Button(action: submit) {
                            HStack {
                                Spacer()
                                if isSubmitting {
                                    ProgressView()
                                        .tint(palette.primaryButtonFg)
                                } else {
                                    Text("登录并连接")
                                        .font(.headline)
                                }
                                Spacer()
                            }
                            .frame(height: 50)
                            .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .foregroundStyle(palette.primaryButtonFg)
                        }
                        .disabled(!canSubmit)
                        .opacity(canSubmit ? 1 : 0.5)

                        VStack(alignment: .leading, spacing: 6) {
                            Label("会话凭证加密保存于本机 iOS 钥匙串（Keychain）", systemImage: "lock.shield")
                            Label("支持应用内原生阅读与网页原帖无缝切换，全面适配亮暗色模式", systemImage: "sparkles")
                        }
                        .font(.caption)
                        .foregroundStyle(palette.textMuted)
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 40)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ThemeModeMenuButton()
                }
            }
            .onAppear {
                if serverURL.isEmpty {
                    serverURL = store.lastServerURL
                }
            }
        }
    }

    private func fieldBlock<Content: View>(
        title: String,
        palette: AppPalette,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.textSecondary)
            content()
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(
                    palette.controlSurface,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.controlBorder, lineWidth: 1)
                )
        }
    }

    private func submit() {
        guard canSubmit else { return }
        errorText = nil
        do {
            _ = try NodeSeekerAPIClient.normalizeAndValidateBaseURL(serverURL)
        } catch {
            errorText = error.localizedDescription
            return
        }
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            do {
                try await store.signIn(serverURL: serverURL, username: username, password: password)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}
