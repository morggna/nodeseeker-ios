import BackgroundTasks
import Combine
import Foundation
import UserNotifications

@MainActor
final class NotificationRouter: ObservableObject {
    static let shared = NotificationRouter()
    @Published var pendingPostURL: URL?

    private init() {}

    func route(_ url: URL) {
        pendingPostURL = url
    }

    func consume() -> URL? {
        defer { pendingPostURL = nil }
        return pendingPostURL
    }
}

final class BackgroundRefreshManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = BackgroundRefreshManager()
    static let taskIdentifier = "net.nouo.nodeseeker.refresh"

    private let api = NodeSeekerAPIClient()
    private let stateLock = NSLock()
    private var isRegistered = false
    private var activePollTask: Task<Bool, Never>?

    private override init() {
        super.init()
    }

    func register() {
        stateLock.lock()
        let alreadyRegistered = isRegistered
        isRegistered = true
        stateLock.unlock()
        guard !alreadyRegistered else { return }

        UNUserNotificationCenter.current().delegate = self
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { [weak self] task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleAppRefresh(task: refreshTask)
        }
    }

    func scheduleNextRefreshIfEnabled() {
        guard PreferencesStore.backgroundRefreshEnabled, KeychainStore.load() != nil else {
            cancelAllWork()
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Silently ignore simulator / low-power rejection
        }
    }

    func cancelAllWork() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        stateLock.lock()
        let running = activePollTask
        activePollTask = nil
        stateLock.unlock()
        running?.cancel()
    }

    func requestNotificationPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    func notificationAuthorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        if let urlString = response.notification.request.content.userInfo["postURL"] as? String,
           let url = URL(string: urlString),
           let scheme = url.scheme?.lowercased(),
           scheme == "https" {
            await MainActor.run {
                NotificationRouter.shared.route(url)
            }
        }
    }

    // MARK: - Background Execution

    private func handleAppRefresh(task: BGAppRefreshTask) {
        scheduleNextRefreshIfEnabled()

        let work = Task { [weak self] () -> Bool in
            guard let self else { return false }
            return await self.performBackgroundPoll()
        }

        stateLock.lock()
        activePollTask?.cancel()
        activePollTask = work
        stateLock.unlock()

        task.expirationHandler = { [weak self] in
            work.cancel()
            self?.clearActiveTaskIfMatching(work)
        }

        Task { [weak self] in
            let success = await work.value
            self?.clearActiveTaskIfMatching(work)
            task.setTaskCompleted(success: success)
        }
    }

    private func clearActiveTaskIfMatching(_ task: Task<Bool, Never>) {
        stateLock.lock()
        if activePollTask == task {
            activePollTask = nil
        }
        stateLock.unlock()
    }

    private func isSessionStillActive(_ expected: NodeSeekerSession) -> Bool {
        guard !Task.isCancelled,
              PreferencesStore.backgroundRefreshEnabled,
              let current = KeychainStore.load()
        else { return false }
        return current.sessionId == expected.sessionId
            && current.serverURL == expected.serverURL
            && current.username == expected.username
    }

    private func performBackgroundPoll() async -> Bool {
        guard PreferencesStore.backgroundRefreshEnabled,
              let session = KeychainStore.load()
        else {
            return false
        }

        let scopeKey = PreferencesStore.accountScopeKey(for: session)
        let lastSeen = PreferencesStore.lastBackgroundPostId(for: scopeKey)

        do {
            var collected: [NodeSeekerPost] = []
            var seenIds = Set<Int>()
            var pageNum = 1
            var cursor: String? = nil
            var hitPageCapWithMore = false

            while pageNum <= 3 {
                guard isSessionStillActive(session) else { return false }
                let resp = try await api.fetchPosts(
                    session: session,
                    limit: 20,
                    page: pageNum,
                    cursor: cursor,
                    sinceId: lastSeen > 0 ? lastSeen : nil,
                    matchedOnly: true
                )
                guard isSessionStillActive(session) else { return false }

                let unique = resp.posts.filter { seenIds.insert($0.id).inserted }
                collected.append(contentsOf: unique)

                if lastSeen == 0 {
                    break
                }
                let reachedWatermark = resp.posts.contains { $0.id <= lastSeen }
                if reachedWatermark || !resp.hasMore || unique.isEmpty {
                    break
                }
                if pageNum == 3 {
                    hitPageCapWithMore = true
                    break
                }
                pageNum += 1
                cursor = resp.nextCursor
            }

            guard isSessionStillActive(session) else { return false }

            let maxReturnedId = collected.map(\.id).max() ?? 0
            guard maxReturnedId > 0 else { return true }

            if lastSeen == 0 {
                PreferencesStore.setLastBackgroundPostId(maxReturnedId, for: scopeKey)
                return true
            }

            let newMatches = collected
                .filter { $0.id > lastSeen && $0.isMatched }
                .sorted { $0.id < $1.id }

            guard !newMatches.isEmpty else {
                if maxReturnedId > lastSeen {
                    PreferencesStore.setLastBackgroundPostId(maxReturnedId, for: scopeKey)
                }
                return true
            }

            let deliveredMaxId = await postLocalNotifications(
                for: newMatches,
                truncated: hitPageCapWithMore,
                session: session
            )
            if let deliveredMaxId, deliveredMaxId > lastSeen, isSessionStillActive(session) {
                PreferencesStore.setLastBackgroundPostId(deliveredMaxId, for: scopeKey)
                return true
            }
            return false
        } catch {
            return false
        }
    }

    private func postLocalNotifications(
        for posts: [NodeSeekerPost],
        truncated: Bool,
        session: NodeSeekerSession
    ) async -> Int? {
        guard isSessionStillActive(session) else { return nil }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return nil
        }

        if posts.count <= 3 && !truncated {
            var highestDelivered: Int?
            for post in posts {
                guard isSessionStillActive(session) else { break }
                let content = UNMutableNotificationContent()
                let kwText = post.matchedKeywords.isEmpty ? "" : "[\(post.matchedKeywords.joined(separator: ", "))] "
                content.title = "NodeSeeker 命中新帖"
                content.subtitle = "\(post.categoryMeta.label) · @\(post.creator)"
                content.body = "\(kwText)\(post.title)"
                content.sound = .default
                if let urlString = post.webURL?.absoluteString {
                    content.userInfo = ["postURL": urlString]
                }
                let req = UNNotificationRequest(
                    identifier: "nodeseeker.post.\(post.id)",
                    content: content,
                    trigger: nil
                )
                do {
                    try await center.add(req)
                    highestDelivered = max(highestDelivered ?? 0, post.id)
                } catch {
                    break
                }
            }
            return highestDelivered
        } else {
            guard isSessionStillActive(session) else { return nil }
            let content = UNMutableNotificationContent()
            content.title = truncated
                ? "NodeSeeker 命中 \(posts.count)+ 条新帖"
                : "NodeSeeker 命中 \(posts.count) 条新帖"
            if let latest = posts.last {
                content.body = "最新：\(latest.title)"
                if let urlString = latest.webURL?.absoluteString {
                    content.userInfo = ["postURL": urlString]
                }
            }
            content.sound = .default
            let maxId = posts.map(\.id).max() ?? 0
            let req = UNNotificationRequest(
                identifier: "nodeseeker.batch.\(maxId)",
                content: content,
                trigger: nil
            )
            do {
                try await center.add(req)
                return maxId
            } catch {
                return nil
            }
        }
    }
}
