import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var store: AppStore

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
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(red: 0.08, green: 0.16, blue: 0.36), Color(red: 0.15, green: 0.41, blue: 0.85)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 48, height: 48)
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("NodeSeeker")
                                    .font(.system(size: 30, weight: .bold, design: .rounded))
                                Text("NodeSeek 原生监控与订阅客户端")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.top, 40)

                    VStack(spacing: 16) {
                        fieldBlock(title: "服务器地址 (HTTPS)") {
                            TextField("https://ns.nouo.net", text: $serverURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                        }
                        fieldBlock(title: "用户名") {
                            TextField("输入 NodeSeeker 用户名", text: $username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.username)
                        }
                        fieldBlock(title: "密码") {
                            SecureField("输入密码", text: $password)
                                .textContentType(.password)
                                .submitLabel(.go)
                                .onSubmit(submit)
                        }
                    }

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
                                    .tint(.white)
                            } else {
                                Text("登录并连接")
                                    .font(.headline)
                            }
                            Spacer()
                        }
                        .frame(height: 50)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.5)

                    VStack(alignment: .leading, spacing: 6) {
                        Label("会话凭证加密保存于本机 iOS 钥匙串（Keychain）", systemImage: "lock.shield")
                        Label("帖子正文支持应用内 Safari 浏览器快速阅读，或切换外部 Safari 打开", systemImage: "safari")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .onAppear {
                if serverURL.isEmpty {
                    serverURL = store.lastServerURL
                }
            }
        }
    }

    private func fieldBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            content()
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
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
