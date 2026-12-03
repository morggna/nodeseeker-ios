import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var draftConfig: NodeSeekerConfig = .empty
    @State private var hasDraftSynced = false
    @State private var newBarkUrlInput = ""
    @State private var newBarkKeyInput = ""
    @State private var localBarkInput = ""
    @State private var isSavingConfig = false
    @State private var isTestingBark = false
    @State private var isTriggeringRSS = false
    @State private var showChangePasswordSheet = false
    @State private var showLogoutConfirm = false
    @State private var showClearBarkConfirm = false

    private let intervalOptions = [15, 30, 60, 120, 300, 600]

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        NavigationStack {
            ZStack {
                StarfieldBackground()

                Form {
                    accountSection(palette: palette)
                    rssAndPushSection(palette: palette)
                    barkSection(palette: palette)
                    telegramStatusSection(palette: palette)
                    localPreferencesSection(palette: palette)
                    aboutSection(palette: palette)
                }
                .scrollContentBackground(.hidden)
                .refreshable {
                    await reloadSettings()
                }
            }
            .navigationTitle("设置")
            .toolbarBackground(palette.barBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ThemeModeMenuButton()
                }
            }
            .task {
                localBarkInput = store.localBarkTestURL
                await reloadSettings()
            }
            .sheet(isPresented: $showChangePasswordSheet) {
                ChangePasswordSheet()
                    .environmentObject(store)
            }
            .confirmationDialog("确定退出当前账号？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    store.signOut(remoteLogout: true)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将清除钥匙串中的会话令牌，服务器地址将保留。")
            }
            .confirmationDialog("清除服务端已保存的 Bark 凭证？", isPresented: $showClearBarkConfirm, titleVisibility: .visible) {
                Button("确认清除并关闭 Bark", role: .destructive) {
                    Task { await clearServerBarkCredentials() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将清空服务端保存的 Bark URL 与 Bark Key，并关闭服务端 Bark 推送。")
            }
        }
    }

    // MARK: - Sections

    private func accountSection(palette: AppPalette) -> some View {
        Section("账号与服务器") {
            if let session = store.session {
                LabeledContent("服务器", value: session.serverURL)
                    .font(.subheadline)
                LabeledContent("用户", value: store.sessionInfo?.username ?? session.username)
                LabeledContent("会话状态") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                        Text(store.sessionInfo?.idPrefix ?? session.sessionPrefix)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                if let expires = store.sessionInfo?.expiresAt ?? session.expiresAt {
                    LabeledContent("会话有效期", value: NodeSeekerDateParser.fullString(from: expires))
                        .font(.caption)
                }
            }

            Button {
                Task {
                    isTriggeringRSS = true
                    defer { isTriggeringRSS = false }
                    await store.triggerManualRSSFetch()
                }
            } label: {
                HStack {
                    Label("立即抓取 RSS 新帖", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if isTriggeringRSS {
                        ProgressView()
                    }
                }
            }
            .disabled(isTriggeringRSS)

            Button {
                Task { await store.refreshSessionToken() }
            } label: {
                Label("续期当前会话", systemImage: "key.radiowaves.forward")
            }

            Button {
                showChangePasswordSheet = true
            } label: {
                Label("修改登录密码", systemImage: "lock.rotation")
            }

            Button(role: .destructive) {
                showLogoutConfirm = true
            } label: {
                Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
            }
        }
        .listRowBackground(palette.cardSurfaceOpaque)
    }

    private func rssAndPushSection(palette: AppPalette) -> some View {
        Section {
            if !store.hasLoadedServerConfig || !hasDraftSynced {
                HStack(spacing: 10) {
                    if store.isLoadingSettings {
                        ProgressView()
                        Text("正在加载服务端配置…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("尚未加载服务端配置")
                                .font(.subheadline.weight(.medium))
                            if let err = store.settingsLoadError {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("重试") {
                            Task { await reloadSettings() }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 4)
            } else {
                if let sched = store.schedulerStatus {
                    LabeledContent("RSS 调度状态") {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(sched.isRunning ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                            Text(sched.statusSummary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Picker("RSS 抓取间隔", selection: $draftConfig.rssIntervalSeconds) {
                    ForEach(intervalChoices, id: \.self) { sec in
                        Text(sec >= 60 ? "\(sec / 60) 分钟" : "\(sec) 秒").tag(sec)
                    }
                }
                .disabled(isSavingConfig)

                Toggle("仅匹配标题（忽略正文摘要）", isOn: $draftConfig.onlyTitle)
                    .disabled(isSavingConfig)
                Toggle("暂停服务端推送", isOn: $draftConfig.stopPush)
                    .disabled(isSavingConfig)

                VStack(alignment: .leading, spacing: 4) {
                    Text("RSS 源地址")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("https://rss.nodeseek.com/", text: $draftConfig.rssUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.footnote.monospaced())
                }
                .padding(.vertical, 2)
                .disabled(isSavingConfig)

                Button {
                    Task { await saveServerConfigChanges() }
                } label: {
                    HStack {
                        Spacer()
                        if isSavingConfig {
                            ProgressView()
                        } else {
                            Text("保存服务端配置")
                                .fontWeight(.semibold)
                        }
                        Spacer()
                    }
                }
                .disabled(isSavingConfig || !hasUnsavedServerChanges)
            }
        } header: {
            Text("RSS 与推送策略")
        } footer: {
            Text("仅在成功拉取服务端配置后按变更字段增量保存；脱敏凭证字段留空时不会覆盖服务端原值。")
        }
        .listRowBackground(palette.cardSurfaceOpaque)
    }

    private func barkSection(palette: AppPalette) -> some View {
        let serverHasBark = store.hasLoadedServerConfig && hasDraftSynced && store.serverConfig.serverSupportsBark
        let hasNewServerInput = !newBarkUrlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !newBarkKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let canTestBark = serverHasBark
            ? (store.serverConfig.barkConfigured || hasNewServerInput)
            : !localBarkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return Section {
            if serverHasBark {
                LabeledContent("凭证状态") {
                    statusBadge(
                        active: store.serverConfig.barkConfigured,
                        activeText: "已配置（已脱敏）",
                        inactiveText: "未配置"
                    )
                }

                if let maskedUrl = store.serverConfig.maskedBarkUrl {
                    LabeledContent("当前 Bark URL") {
                        Text(maskedUrl)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if let maskedKey = store.serverConfig.maskedBarkKey {
                    LabeledContent("当前 Bark Key") {
                        Text(maskedKey)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("启用服务端 Bark 推送", isOn: $draftConfig.barkEnabled)
                    .disabled(isSavingConfig)

                VStack(alignment: .leading, spacing: 4) {
                    Text(store.serverConfig.barkConfigured ? "更新 Bark URL（留空保持不变）" : "Bark 推送地址 (HTTPS)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("https://api.day.app/YOUR_KEY", text: $newBarkUrlInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.footnote.monospaced())
                }
                .padding(.vertical, 2)
                .disabled(isSavingConfig)

                VStack(alignment: .leading, spacing: 4) {
                    Text(store.serverConfig.maskedBarkKey != nil ? "更新 Bark Key（留空保持不变）" : "Bark Key（可选，配合自建/根域名使用）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    SecureField("设备 Key（可选）", text: $newBarkKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                }
                .padding(.vertical, 2)
                .disabled(isSavingConfig)

                LabeledContent("推送分组") {
                    TextField("NodeSeeker", text: $draftConfig.barkGroup)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .disabled(isSavingConfig)

                LabeledContent("推送铃声") {
                    TextField("默认", text: $draftConfig.barkSound)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .disabled(isSavingConfig)

                if store.serverConfig.barkConfigured {
                    Button(role: .destructive) {
                        showClearBarkConfirm = true
                    } label: {
                        Label("清除服务端已保存的 Bark 凭证", systemImage: "xmark.shield")
                    }
                    .disabled(isSavingConfig)
                }
            } else {
                LabeledContent("服务端 Bark 支持") {
                    Text(store.hasLoadedServerConfig ? "当前后端未启用" : "待检测")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("本机直连测试 Bark 地址 (HTTPS，按当前账号隔离存于钥匙串)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("https://api.day.app/YOUR_KEY", text: $localBarkInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.footnote.monospaced())
                        .onChange(of: localBarkInput) { _, newValue in
                            store.saveLocalBarkTestURL(newValue)
                        }
                }
                .padding(.vertical, 2)
            }

            Button {
                Task {
                    isTestingBark = true
                    defer { isTestingBark = false }
                    if serverHasBark {
                        let urlOverride = newBarkUrlInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        let keyOverride = newBarkKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        await store.testBark(
                            urlOverride: urlOverride.isEmpty ? nil : urlOverride,
                            keyOverride: keyOverride.isEmpty ? nil : keyOverride,
                            group: draftConfig.barkGroup,
                            sound: draftConfig.barkSound,
                            serverAssisted: true
                        )
                    } else {
                        await store.testBark(
                            urlOverride: localBarkInput,
                            serverAssisted: false
                        )
                    }
                }
            } label: {
                HStack {
                    Label("一键测试 Bark 推送", systemImage: "bell.and.waves.left.and.right")
                    Spacer()
                    if isTestingBark {
                        ProgressView()
                    }
                }
            }
            .disabled(isTestingBark || !canTestBark)
        } header: {
            Text("Bark 推送")
        } footer: {
            if serverHasBark {
                Text("服务端仅返回脱敏后的 Bark 信息。测试推送在输入框留空时直接使用服务端已保存凭证；填写新地址或新 Key 后请点击上方“保存服务端配置”。")
            } else {
                Text("当前后端暂未提供服务端 Bark 配置字段；测试按钮将由本机直接向该 HTTPS Bark 地址发送一条连通性测试通知，不携带 NodeSeeker 会话令牌。")
            }
        }
        .listRowBackground(palette.cardSurfaceOpaque)
    }

    private func telegramStatusSection(palette: AppPalette) -> some View {
        Section("Telegram 与 Webhook 状态") {
            let tg = store.telegramStatus
            LabeledContent("Bot 配置") {
                statusBadge(
                    active: tg?.configured ?? store.serverConfig.hasBotToken,
                    activeText: "已配置",
                    inactiveText: "未配置"
                )
            }
            LabeledContent("绑定状态") {
                statusBadge(
                    active: tg?.bound ?? store.serverConfig.hasChatId,
                    activeText: tg?.boundUserName ?? store.serverConfig.boundUserName ?? "已绑定",
                    inactiveText: "未绑定"
                )
            }
            if let botName = tg?.botUsername, !botName.isEmpty {
                LabeledContent("Bot", value: "@\(botName)")
            }
            LabeledContent("推送模式", value: store.serverConfig.telegramMode)

            if store.serverConfig.webhookConfigured || store.serverConfig.webhookEnabled {
                LabeledContent("Webhook") {
                    statusBadge(
                        active: store.serverConfig.webhookEnabled && store.serverConfig.webhookConfigured,
                        activeText: "已启用",
                        inactiveText: store.serverConfig.webhookConfigured ? "已配置（未启用）" : "未配置"
                    )
                }
            }
        }
        .listRowBackground(palette.cardSurfaceOpaque)
    }

    private func localPreferencesSection(palette: AppPalette) -> some View {
        Section {
            Picker("帖子默认打开方式", selection: $store.postOpenMode) {
                ForEach(PostOpenMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }

            Picker("外观模式", selection: $store.appearanceMode) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }

            Toggle("后台刷新命中通知", isOn: Binding(
                get: { store.backgroundRefreshEnabled },
                set: { enabled in
                    Task { await store.enableBackgroundRefresh(enabled) }
                }
            ))

            Button(role: .destructive) {
                store.clearLocalCache()
            } label: {
                Label("清理搜索历史与本地缓存", systemImage: "trash")
            }
        } header: {
            Text("本机偏好")
        } footer: {
            Text("列表内点击帖子默认进入原生详情页，支持一键切换“网页原帖”内置浏览器（持久化 Cookie，可直接完成校验、登录与回复）；外部链接及通知跳转将在 Safari 中打开。外观支持浅色、暗夜星空与跟随系统。")
        }
        .listRowBackground(palette.cardSurfaceOpaque)
    }

    private func aboutSection(palette: AppPalette) -> some View {
        Section("关于") {
            HStack(spacing: 12) {
                BrandLogoView(size: 36, showBadgeContainer: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("NodeSeeker iOS")
                        .font(.subheadline.weight(.semibold))
                    Text("Nodedaily 暗夜星空与亮色双主题")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("v1.1.0 (2)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)

            LabeledContent("Bundle ID", value: "net.nouo.nodeseeker")
                .font(.caption)
        }
        .listRowBackground(palette.cardSurfaceOpaque)
    }

    // MARK: - Helpers

    private var currentBarkPatch: BarkConfigPatch {
        BarkConfigPatch(
            newBarkUrl: newBarkUrlInput,
            newBarkKey: newBarkKeyInput,
            clearBarkCredentials: false
        )
    }

    private var hasUnsavedServerChanges: Bool {
        store.hasLoadedServerConfig
            && hasDraftSynced
            && (draftConfig != store.serverConfig || currentBarkPatch.hasCredentialMutation)
    }

    private var intervalChoices: [Int] {
        var set = Set(intervalOptions)
        if draftConfig.rssIntervalSeconds >= 10 {
            set.insert(draftConfig.rssIntervalSeconds)
        }
        return Array(set).sorted()
    }

    private func statusBadge(active: Bool, activeText: String, inactiveText: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(active ? Color.green : Color.secondary.opacity(0.45))
                .frame(width: 7, height: 7)
            Text(active ? activeText : inactiveText)
                .font(.subheadline)
                .foregroundStyle(active ? .primary : .secondary)
        }
    }

    private func saveServerConfigChanges() async {
        isSavingConfig = true
        defer { isSavingConfig = false }
        let submittedDraft = draftConfig
        let submittedPatch = currentBarkPatch
        if await store.saveServerConfig(submittedDraft, barkPatch: submittedPatch) {
            if draftConfig == submittedDraft {
                draftConfig = store.serverConfig
            }
            if newBarkUrlInput == submittedPatch.newBarkUrl {
                newBarkUrlInput = ""
            }
            if newBarkKeyInput == submittedPatch.newBarkKey {
                newBarkKeyInput = ""
            }
        }
    }

    private func clearServerBarkCredentials() async {
        isSavingConfig = true
        defer { isSavingConfig = false }
        let clearPatch = BarkConfigPatch(clearBarkCredentials: true)
        if await store.saveServerConfig(store.serverConfig, barkPatch: clearPatch) {
            draftConfig.barkEnabled = store.serverConfig.barkEnabled
            draftConfig.maskedBarkUrl = store.serverConfig.maskedBarkUrl
            draftConfig.maskedBarkKey = store.serverConfig.maskedBarkKey
            draftConfig.barkConfigured = store.serverConfig.barkConfigured
            newBarkUrlInput = ""
            newBarkKeyInput = ""
        }
    }

    private func reloadSettings() async {
        let loaded = await store.refreshSettings(showErrorToast: false)
        if loaded {
            draftConfig = store.serverConfig
            hasDraftSynced = true
        }
        localBarkInput = store.localBarkTestURL
    }
}

// MARK: - Change Password Sheet

struct ChangePasswordSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var isSubmitting = false
    @State private var errorText: String?

    private var canSubmit: Bool {
        !isSubmitting
            && !currentPassword.isEmpty
            && newPassword.count >= 6
            && newPassword == confirmPassword
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("当前密码", text: $currentPassword)
                        .textContentType(.password)
                    SecureField("新密码（至少 6 位）", text: $newPassword)
                        .textContentType(.newPassword)
                    SecureField("确认新密码", text: $confirmPassword)
                        .textContentType(.newPassword)
                } footer: {
                    if !confirmPassword.isEmpty && newPassword != confirmPassword {
                        Text("两次输入的新密码不一致")
                            .foregroundStyle(.red)
                    }
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("修改密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        submit()
                    } label: {
                        if isSubmitting {
                            ProgressView()
                        } else {
                            Text("确认").fontWeight(.semibold)
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        errorText = nil
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            do {
                _ = try await store.changePassword(currentPassword: currentPassword, newPassword: newPassword)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}
