import Foundation
import SwiftUI
import UIKit

@MainActor
final class AppStore: ObservableObject {
    // MARK: - Auth & Session
    @Published var session: NodeSeekerSession?
    @Published var sessionInfo: SessionVerifyInfo?
    @Published var lastServerURL: String

    // MARK: - Feed State
    @Published var posts: [NodeSeekerPost] = []
    @Published var isLoadingFeed = false
    @Published var isLoadingMoreFeed = false
    @Published var hasMoreFeed = true
    @Published var feedError: String?
    @Published var selectedCategory: String? = nil
    @Published var matchedOnly = false
    @Published var activeSearchQuery = ""
    @Published var availableCategories: [CategoryMeta] = CategoryCatalog.mergedCategories(fromDynamic: [])
    @Published var searchHistory: [String] = []
    @Published var bookmarkedPosts: [NodeSeekerPost] = []

    // MARK: - Subscriptions State
    @Published var subscriptions: [KeywordSubscription] = []
    @Published var isLoadingSubscriptions = false

    // MARK: - Stats State
    @Published var stats: NodeSeekerStats?
    @Published var charts: StatsChartsData?
    @Published var statsTimeframe: StatsTimeframe = .last7Days
    @Published var isLoadingStats = false

    // MARK: - Config & Status State
    @Published var serverConfig: NodeSeekerConfig = .empty
    @Published var hasLoadedServerConfig = false
    @Published var settingsLoadError: String?
    @Published var localBarkTestURL = ""
    @Published var schedulerStatus: SchedulerStatus?
    @Published var telegramStatus: TelegramStatus?
    @Published var isLoadingSettings = false

    // MARK: - Local Preferences
    @Published var appearanceMode: AppearanceMode {
        didSet { PreferencesStore.appearanceMode = appearanceMode }
    }
    @Published var postOpenMode: PostOpenMode {
        didSet { PreferencesStore.postOpenMode = postOpenMode }
    }
    @Published var backgroundRefreshEnabled: Bool {
        didSet {
            PreferencesStore.backgroundRefreshEnabled = backgroundRefreshEnabled
            if backgroundRefreshEnabled {
                BackgroundRefreshManager.shared.scheduleNextRefreshIfEnabled()
            } else {
                BackgroundRefreshManager.shared.cancelAllWork()
            }
        }
    }

    // MARK: - Toast
    @Published var toastMessage: String?
    @Published var toastIsError = false

    let api = NodeSeekerAPIClient()

    private(set) var sessionGeneration: UInt64 = 0
    private var feedGeneration: UInt64 = 0
    private var statsGeneration: UInt64 = 0
    private var feedPage = 1
    private var feedCursor: String?
    private let pageSize = 30
    private var loadedServerConfigSnapshot: NodeSeekerConfig?
    private var toastTask: Task<Void, Never>?

    init() {
        let restored = KeychainStore.load()
        session = restored
        lastServerURL = restored?.serverURL ?? PreferencesStore.lastServerURL
        appearanceMode = PreferencesStore.appearanceMode
        postOpenMode = PreferencesStore.postOpenMode
        backgroundRefreshEnabled = PreferencesStore.backgroundRefreshEnabled

        if let restored {
            let scope = PreferencesStore.accountScopeKey(for: restored)
            searchHistory = PreferencesStore.searchHistory(for: scope)
            bookmarkedPosts = PreferencesStore.bookmarkedPosts(for: scope)
            localBarkTestURL = KeychainStore.loadLocalBarkURL(
                serverURL: restored.serverURL,
                username: restored.username
            )
        } else {
            searchHistory = []
            bookmarkedPosts = []
            localBarkTestURL = ""
        }
    }

    private var currentAccountScopeKey: String? {
        session.map { PreferencesStore.accountScopeKey(for: $0) }
    }

    // MARK: - Toast & Error Handling

    func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        toastMessage = message
        toastIsError = isError
        toastTask = Task {
            try? await Task.sleep(nanoseconds: isError ? 3_500_000_000 : 2_200_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastMessage = nil
                }
            }
        }
    }

    func handleError(_ error: Error, expectedGeneration: UInt64? = nil, showToastOnRoot: Bool = true) {
        if error is CancellationError { return }
        if let expectedGeneration, expectedGeneration != sessionGeneration { return }
        if case NodeSeekerAPIError.unauthorized = error {
            signOut(remoteLogout: false, showMessage: "登录已过期，请重新登录")
            return
        }
        if showToastOnRoot {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Auth Lifecycle

    func signIn(serverURL: String, username: String, password: String) async throws {
        let newSession = try await api.login(baseURL: serverURL, username: username, password: password)
        try KeychainStore.save(newSession)
        PreferencesStore.lastServerURL = newSession.serverURL
        lastServerURL = newSession.serverURL

        sessionGeneration &+= 1
        feedGeneration &+= 1
        statsGeneration &+= 1
        resetTransientData()
        session = newSession

        let scope = PreferencesStore.accountScopeKey(for: newSession)
        searchHistory = PreferencesStore.searchHistory(for: scope)
        bookmarkedPosts = PreferencesStore.bookmarkedPosts(for: scope)
        localBarkTestURL = KeychainStore.loadLocalBarkURL(
            serverURL: newSession.serverURL,
            username: newSession.username
        )

        if backgroundRefreshEnabled {
            BackgroundRefreshManager.shared.scheduleNextRefreshIfEnabled()
        }
    }

    func signOut(remoteLogout: Bool = true, showMessage: String? = nil) {
        let oldSession = session
        sessionGeneration &+= 1
        feedGeneration &+= 1
        statsGeneration &+= 1
        session = nil
        sessionInfo = nil
        searchHistory = []
        bookmarkedPosts = []
        localBarkTestURL = ""
        resetTransientData()
        BackgroundRefreshManager.shared.cancelAllWork()

        if remoteLogout, let oldSession {
            Task {
                await api.logout(session: oldSession)
            }
        }

        do {
            try KeychainStore.delete()
            if let showMessage {
                showToast(showMessage, isError: true)
            }
        } catch {
            showToast("已退出当前会话，但清除钥匙串失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func resetTransientData() {
        posts = []
        subscriptions = []
        stats = nil
        charts = nil
        serverConfig = .empty
        loadedServerConfigSnapshot = nil
        hasLoadedServerConfig = false
        settingsLoadError = nil
        schedulerStatus = nil
        telegramStatus = nil
        selectedCategory = nil
        matchedOnly = false
        activeSearchQuery = ""
        feedPage = 1
        feedCursor = nil
        hasMoreFeed = true
        feedError = nil
        isLoadingFeed = false
        isLoadingMoreFeed = false
        isLoadingStats = false
        isLoadingSettings = false
    }

    func bootstrapAfterLaunch() async {
        guard session != nil else { return }
        let sGen = sessionGeneration
        async let verifyTask: Void = verifyCurrentSession()
        async let feedTask: Void = refreshFeed(incremental: false, showErrorToast: true)
        async let subsTask: Void = refreshSubscriptions(showErrorToast: false)
        async let statsTask: Void = refreshStats(showErrorToast: false)
        _ = await (verifyTask, feedTask, subsTask, statsTask)
        guard sGen == sessionGeneration else { return }
    }

    func verifyCurrentSession() async {
        guard let session else { return }
        let sGen = sessionGeneration
        do {
            let info = try await api.fetchMeOrVerify(session: session)
            guard sGen == sessionGeneration else { return }
            sessionInfo = info
        } catch {
            handleError(error, expectedGeneration: sGen, showToastOnRoot: false)
        }
    }

    func refreshSessionToken() async {
        guard let session else { return }
        let sGen = sessionGeneration
        do {
            let refreshed = try await api.refreshSession(session: session)
            guard sGen == sessionGeneration else { return }
            try KeychainStore.save(refreshed)
            self.session = refreshed
            showToast("会话已续期")
            await verifyCurrentSession()
        } catch {
            handleError(error, expectedGeneration: sGen)
        }
    }

    func changePassword(currentPassword: String, newPassword: String) async throws -> String {
        guard let session else { throw NodeSeekerAPIError.unauthorized }
        let sGen = sessionGeneration
        do {
            let msg = try await api.changePassword(
                session: session,
                currentPassword: currentPassword,
                newPassword: newPassword
            )
            guard sGen == sessionGeneration else { return msg }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast(msg)
            return msg
        } catch {
            if case NodeSeekerAPIError.unauthorized = error, sGen == sessionGeneration {
                signOut(remoteLogout: false, showMessage: "登录已过期，请重新登录")
            }
            throw error
        }
    }

    // MARK: - Feed Loading, Pull-to-Refresh & Infinite Scroll

    func refreshFeed(incremental: Bool = false, showErrorToast: Bool = true) async {
        guard let session else { return }
        let sGen = sessionGeneration
        feedGeneration &+= 1
        let fGen = feedGeneration

        // Synchronously invalidate any in-flight pagination so it cannot leave isLoadingMoreFeed stuck
        isLoadingMoreFeed = false
        isLoadingFeed = true
        feedError = nil

        let previousPosts = posts
        let currentMaxId = incremental ? previousPosts.map(\.id).max() : nil

        defer {
            if fGen == feedGeneration {
                isLoadingFeed = false
            }
        }

        do {
            let resp = try await api.fetchPosts(
                session: session,
                limit: pageSize,
                page: 1,
                cursor: nil,
                sinceId: currentMaxId,
                category: selectedCategory,
                matchedOnly: matchedOnly,
                search: activeSearchQuery.isEmpty ? nil : activeSearchQuery
            )
            guard sGen == sessionGeneration, fGen == feedGeneration else { return }

            if incremental, let maxId = currentMaxId, !previousPosts.isEmpty {
                let existingIds = Set(previousPosts.map(\.id))
                let hasOverlap = resp.posts.contains { existingIds.contains($0.id) }

                if hasOverlap {
                    let newer = resp.posts.filter { $0.id > maxId }
                    var mergedById = Dictionary(uniqueKeysWithValues: previousPosts.map { ($0.id, $0) })
                    for item in resp.posts {
                        mergedById[item.id] = item
                    }
                    let refreshedIds = Set(resp.posts.map(\.id))
                    let tail = previousPosts
                        .filter { !refreshedIds.contains($0.id) }
                        .compactMap { mergedById[$0.id] }
                    posts = resp.posts + tail
                    if !newer.isEmpty {
                        showToast("已更新 \(newer.count) 条新帖")
                    }
                } else if resp.posts.isEmpty {
                    // Upgraded backend returned 0 posts newer than sinceId -> already up to date
                } else if resp.hasMore {
                    // More than one page arrived since last sync: fetch a fresh standard page (no sinceId)
                    // so pagination cursor aligns with publication-date ordering instead of sinceId ordering.
                    let freshResp = try await api.fetchPosts(
                        session: session,
                        limit: pageSize,
                        page: 1,
                        cursor: nil,
                        sinceId: nil,
                        category: selectedCategory,
                        matchedOnly: matchedOnly,
                        search: activeSearchQuery.isEmpty ? nil : activeSearchQuery
                    )
                    guard sGen == sessionGeneration, fGen == feedGeneration else { return }
                    posts = freshResp.posts
                    feedPage = 1
                    feedCursor = freshResp.nextCursor
                    hasMoreFeed = freshResp.hasMore
                    showToast("已刷新至最新 \(freshResp.posts.count) 条帖子")
                } else {
                    // Upgraded sinceId returned complete contiguous delta (<= limit, hasMore == false)
                    let uniqueNew = resp.posts.filter { !existingIds.contains($0.id) }
                    if !uniqueNew.isEmpty {
                        posts.insert(contentsOf: uniqueNew, at: 0)
                        showToast("已更新 \(uniqueNew.count) 条新帖")
                    }
                }
            } else {
                posts = resp.posts
                feedPage = 1
                feedCursor = resp.nextCursor
                hasMoreFeed = resp.hasMore
            }

            mergeDynamicCategories(from: posts.prefix(pageSize).map(\.category))
        } catch {
            guard sGen == sessionGeneration, fGen == feedGeneration else { return }
            if posts.isEmpty {
                feedError = error.localizedDescription
            }
            handleError(error, expectedGeneration: sGen, showToastOnRoot: showErrorToast)
        }
    }

    func loadMoreFeedIfNeeded(currentPost: NodeSeekerPost) async {
        guard hasMoreFeed, !isLoadingFeed, !isLoadingMoreFeed else { return }
        guard let idx = posts.firstIndex(where: { $0.id == currentPost.id }),
              idx >= max(0, posts.count - 5)
        else { return }
        await loadMoreFeed()
    }

    func loadMoreFeed() async {
        guard let session, hasMoreFeed, !isLoadingFeed, !isLoadingMoreFeed else { return }
        let sGen = sessionGeneration
        let fGen = feedGeneration
        let nextPage = feedPage + 1
        let cursorToSend = feedCursor

        isLoadingMoreFeed = true
        defer {
            if fGen == feedGeneration {
                isLoadingMoreFeed = false
            }
        }

        do {
            let resp = try await api.fetchPosts(
                session: session,
                limit: pageSize,
                page: nextPage,
                cursor: cursorToSend,
                category: selectedCategory,
                matchedOnly: matchedOnly,
                search: activeSearchQuery.isEmpty ? nil : activeSearchQuery
            )
            guard sGen == sessionGeneration, fGen == feedGeneration else { return }

            let existing = Set(posts.map(\.id))
            let uniqueNew = resp.posts.filter { !existing.contains($0.id) }
            posts.append(contentsOf: uniqueNew)
            feedPage = nextPage
            feedCursor = resp.nextCursor
            hasMoreFeed = resp.hasMore && !uniqueNew.isEmpty
            mergeDynamicCategories(from: uniqueNew.map(\.category))
        } catch {
            handleError(error, expectedGeneration: sGen)
        }
    }

    func applyFeedFilter(category: String?, matchedOnly: Bool? = nil, search: String? = nil) {
        if let matchedOnly {
            self.matchedOnly = matchedOnly
        }
        self.selectedCategory = category
        if let search {
            let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
            self.activeSearchQuery = trimmed
            if !trimmed.isEmpty {
                recordSearchHistory(trimmed)
            }
        }
        posts = []
        feedPage = 1
        feedCursor = nil
        hasMoreFeed = true
        Task {
            await refreshFeed(incremental: false, showErrorToast: true)
        }
    }

    func recordSearchHistory(_ query: String) {
        guard let scope = currentAccountScopeKey else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = searchHistory.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        list.insert(trimmed, at: 0)
        searchHistory = Array(list.prefix(12))
        PreferencesStore.setSearchHistory(searchHistory, for: scope)
    }

    func clearSearchHistory() {
        searchHistory = []
        if let scope = currentAccountScopeKey {
            PreferencesStore.setSearchHistory([], for: scope)
        }
    }

    // MARK: - Bookmarks (Account-Scoped Local)

    func isBookmarked(_ post: NodeSeekerPost) -> Bool {
        bookmarkedPosts.contains { $0.postId == post.postId }
    }

    func toggleBookmark(_ post: NodeSeekerPost) {
        guard let scope = currentAccountScopeKey else { return }
        if let idx = bookmarkedPosts.firstIndex(where: { $0.postId == post.postId }) {
            bookmarkedPosts.remove(at: idx)
            showToast("已取消收藏")
        } else {
            bookmarkedPosts.insert(post, at: 0)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showToast("已收藏帖子")
        }
        PreferencesStore.setBookmarkedPosts(bookmarkedPosts, for: scope)
    }

    private func mergeDynamicCategories(from slugs: [String]) {
        let existingSlugs = availableCategories.map(\.slug)
        let merged = CategoryCatalog.mergedCategories(fromDynamic: existingSlugs + slugs)
        if merged != availableCategories {
            availableCategories = merged
        }
    }

    // MARK: - Subscriptions CRUD

    func refreshSubscriptions(showErrorToast: Bool = true) async {
        guard let session else { return }
        let sGen = sessionGeneration
        isLoadingSubscriptions = true
        defer { isLoadingSubscriptions = false }
        do {
            let list = try await api.fetchSubscriptions(session: session)
            guard sGen == sessionGeneration else { return }
            subscriptions = list
        } catch {
            handleError(error, expectedGeneration: sGen, showToastOnRoot: showErrorToast)
        }
    }

    func saveSubscription(editingId: Int?, draft: SubscriptionDraft) async throws {
        guard let session else { throw NodeSeekerAPIError.unauthorized }
        let sGen = sessionGeneration
        do {
            if let editingId {
                _ = try await api.updateSubscription(session: session, id: editingId, draft: draft)
            } else {
                _ = try await api.createSubscription(session: session, draft: draft)
            }
            guard sGen == sessionGeneration else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast(editingId == nil ? "已创建订阅规则" : "已更新订阅规则")
            await refreshSubscriptions(showErrorToast: false)
        } catch {
            if case NodeSeekerAPIError.unauthorized = error, sGen == sessionGeneration {
                signOut(remoteLogout: false, showMessage: "登录已过期，请重新登录")
            }
            throw error
        }
    }

    func deleteSubscription(_ sub: KeywordSubscription) async {
        guard let session else { return }
        let sGen = sessionGeneration
        do {
            try await api.deleteSubscription(session: session, id: sub.id)
            guard sGen == sessionGeneration else { return }
            subscriptions.removeAll { $0.id == sub.id }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast("已删除规则")
        } catch {
            handleError(error, expectedGeneration: sGen)
        }
    }

    // MARK: - Stats & Charts (Out-of-Order Protected)

    func refreshStats(showErrorToast: Bool = true) async {
        guard let session else { return }
        let sGen = sessionGeneration
        statsGeneration &+= 1
        let stGen = statsGeneration
        let requestedDays = statsTimeframe.rawValue

        isLoadingStats = true
        defer {
            if stGen == statsGeneration {
                isLoadingStats = false
            }
        }

        do {
            async let overviewTask = api.fetchStats(session: session)
            async let chartsTask = api.fetchStatsCharts(session: session, days: requestedDays)
            let (overview, chartData) = try await (overviewTask, chartsTask)
            guard sGen == sessionGeneration, stGen == statsGeneration else { return }
            stats = overview
            charts = chartData
            let dynamicOrder = chartData.category.map(\.category)
            if !dynamicOrder.isEmpty {
                availableCategories = CategoryCatalog.mergedCategories(fromDynamic: dynamicOrder)
            }
        } catch {
            guard sGen == sessionGeneration, stGen == statsGeneration else { return }
            handleError(error, expectedGeneration: sGen, showToastOnRoot: showErrorToast)
        }
    }

    func changeStatsTimeframe(_ timeframe: StatsTimeframe) {
        guard statsTimeframe != timeframe else { return }
        statsTimeframe = timeframe
        Task {
            await refreshStats(showErrorToast: true)
        }
    }

    // MARK: - Settings, Config, RSS & Push

    @discardableResult
    func refreshSettings(showErrorToast: Bool = true) async -> Bool {
        guard let session else { return false }
        let sGen = sessionGeneration
        isLoadingSettings = true
        settingsLoadError = nil
        defer {
            if sGen == sessionGeneration {
                isLoadingSettings = false
            }
        }

        // Fetch ancillary statuses concurrently so config load isn't stalled before returning
        Task { [weak self] in
            guard let self else { return }
            async let schedTask = try? self.api.fetchSchedulerStatus(session: session)
            async let tgTask = try? self.api.fetchTelegramStatus(session: session)
            let (sched, tg) = await (schedTask, tgTask)
            guard sGen == self.sessionGeneration else { return }
            if let sched { self.schedulerStatus = sched }
            if let tg { self.telegramStatus = tg }
        }

        do {
            let loadedConfig = try await api.fetchConfig(session: session)
            guard sGen == sessionGeneration else { return false }
            serverConfig = loadedConfig
            loadedServerConfigSnapshot = loadedConfig
            hasLoadedServerConfig = true
            return true
        } catch {
            guard sGen == sessionGeneration else { return false }
            settingsLoadError = error.localizedDescription
            handleError(error, expectedGeneration: sGen, showToastOnRoot: showErrorToast)
            return false
        }
    }

    func saveServerConfig(_ draft: NodeSeekerConfig, barkPatch: BarkConfigPatch = BarkConfigPatch()) async -> Bool {
        guard let session,
              hasLoadedServerConfig,
              let baseline = loadedServerConfigSnapshot
        else {
            showToast("请先成功加载服务端配置后再保存", isError: true)
            return false
        }

        let sGen = sessionGeneration
        do {
            let updated = try await api.updateConfig(
                session: session,
                previous: baseline,
                updated: draft,
                barkPatch: barkPatch
            )
            guard sGen == sessionGeneration else { return false }
            serverConfig = updated
            loadedServerConfigSnapshot = updated
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if barkPatch.clearBarkCredentials {
                showToast("已清除服务端 Bark 凭证")
            } else {
                showToast("服务端配置已保存")
            }
            return true
        } catch {
            handleError(error, expectedGeneration: sGen)
            return false
        }
    }

    func saveLocalBarkTestURL(_ url: String) {
        guard let session else { return }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        localBarkTestURL = trimmed
        KeychainStore.saveLocalBarkURL(trimmed, serverURL: session.serverURL, username: session.username)
    }

    func testBark(
        urlOverride: String? = nil,
        keyOverride: String? = nil,
        group: String? = nil,
        sound: String? = nil,
        serverAssisted: Bool
    ) async {
        guard let session else { return }
        let sGen = sessionGeneration
        do {
            let msg = try await api.testBarkPush(
                session: session,
                barkUrlOverride: urlOverride,
                barkKeyOverride: keyOverride,
                barkGroup: group,
                barkSound: sound,
                serverAssisted: serverAssisted
            )
            guard sGen == sessionGeneration else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast(msg)
        } catch {
            handleError(error, expectedGeneration: sGen)
        }
    }

    func triggerManualRSSFetch() async {
        guard let session else { return }
        let sGen = sessionGeneration
        do {
            let msg = try await api.triggerRSSFetch(session: session)
            guard sGen == sessionGeneration else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast(msg)
            await refreshFeed(incremental: true, showErrorToast: false)
        } catch {
            handleError(error, expectedGeneration: sGen)
        }
    }

    func enableBackgroundRefresh(_ enabled: Bool) async {
        if enabled {
            let granted = await BackgroundRefreshManager.shared.requestNotificationPermission()
            backgroundRefreshEnabled = true
            if granted {
                showToast("已开启后台刷新与命中本地通知")
            } else {
                showToast("已开启后台刷新，请在系统设置中允许通知以接收命中提醒", isError: false)
            }
        } else {
            backgroundRefreshEnabled = false
            showToast("已关闭后台刷新")
        }
    }

    func clearLocalCache() {
        PreferencesStore.clearLocalCache(for: currentAccountScopeKey)
        searchHistory = []
        Task {
            await RemoteImageLoader.shared.clearAll()
            showToast("已清理图片缓存与搜索历史")
        }
    }
}
