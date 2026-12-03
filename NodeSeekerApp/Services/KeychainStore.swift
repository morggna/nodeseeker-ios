import Foundation
import Security

enum KeychainStoreError: LocalizedError {
    case encodingFailed
    case saveFailed(OSStatus)
    case deleteFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "登录信息序列化失败"
        case let .saveFailed(status):
            return "无法保存登录凭证到钥匙串 (OSStatus \(status))"
        case let .deleteFailed(status):
            return "清除钥匙串登录凭证失败 (OSStatus \(status))"
        }
    }
}

enum KeychainStore {
    private static let sessionService = "net.nouo.nodeseeker.session"
    private static let sessionAccount = "primary"
    private static let barkService = "net.nouo.nodeseeker.bark"

    static func save(_ session: NodeSeekerSession) throws {
        guard let data = try? JSONEncoder().encode(session) else {
            throw KeychainStoreError.encodingFailed
        }
        try upsert(data: data, service: sessionService, account: sessionAccount)
    }

    static func load() -> NodeSeekerSession? {
        guard let data = loadRaw(service: sessionService, account: sessionAccount) else { return nil }
        return try? JSONDecoder().decode(NodeSeekerSession.self, from: data)
    }

    static func delete() throws {
        try deleteRaw(service: sessionService, account: sessionAccount)
    }

    // MARK: - Account-Scoped Local Bark URL (Stored in Keychain, never crosses server/account boundaries)

    static func canonicalAccountScopeKey(serverURL: String, username: String) -> String {
        let normalizedOriginAndPath: String
        if var comps = URLComponents(string: serverURL) {
            comps.scheme = comps.scheme?.lowercased()
            comps.host = comps.host?.lowercased()
            let raw = comps.url?.absoluteString ?? serverURL
            normalizedOriginAndPath = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        } else {
            normalizedOriginAndPath = serverURL
        }
        return "\(normalizedOriginAndPath)|\(username)"
    }

    private static func barkAccountKey(serverURL: String, username: String) -> String {
        canonicalAccountScopeKey(serverURL: serverURL, username: username)
    }

    static func saveLocalBarkURL(_ url: String, serverURL: String, username: String) {
        let key = barkAccountKey(serverURL: serverURL, username: username)
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try? deleteRaw(service: barkService, account: key)
            return
        }
        if let data = trimmed.data(using: .utf8) {
            try? upsert(data: data, service: barkService, account: key)
        }
    }

    static func loadLocalBarkURL(serverURL: String, username: String) -> String {
        let key = barkAccountKey(serverURL: serverURL, username: username)
        guard let data = loadRaw(service: barkService, account: key),
              let str = String(data: data, encoding: .utf8)
        else { return "" }
        return str
    }

    // MARK: - Low-level Keychain Helpers

    private static func upsert(data: Data, service: String, account: String) throws {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus != errSecSuccess {
                throw KeychainStoreError.saveFailed(addStatus)
            }
            return
        }
        throw KeychainStoreError.saveFailed(updateStatus)
    }

    private static func loadRaw(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return data
    }

    private static func deleteRaw(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainStoreError.deleteFailed(status)
        }
    }
}

enum PreferencesStore {
    static let defaultServerURL = "https://ns.nouo.net"

    private enum Keys {
        static let lastServerURL = "nodeseeker.lastServerURL"
        static let appearance = "nodeseeker.appearance"
        static let openExternalSafari = "nodeseeker.openExternalSafari"
        static let postOpenMode = "nodeseeker.postOpenMode"
        static let backgroundRefreshEnabled = "nodeseeker.backgroundRefreshEnabled"
        static let lastBackgroundPostIdPrefix = "nodeseeker.bgWatermark."
        static let searchHistoryPrefix = "nodeseeker.searchHistory."
        static let bookmarkedPostsPrefix = "nodeseeker.bookmarks."
    }

    private static let defaults = UserDefaults.standard

    static func accountScopeKey(for session: NodeSeekerSession) -> String {
        KeychainStore.canonicalAccountScopeKey(serverURL: session.serverURL, username: session.username)
    }

    static var lastServerURL: String {
        get {
            let stored = defaults.string(forKey: Keys.lastServerURL)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (stored?.isEmpty == false) ? stored! : defaultServerURL
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                defaults.set(trimmed, forKey: Keys.lastServerURL)
            }
        }
    }

    static var appearanceMode: AppearanceMode {
        get {
            guard let raw = defaults.string(forKey: Keys.appearance),
                  let mode = AppearanceMode(rawValue: raw)
            else { return .system }
            return mode
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.appearance) }
    }

    static var postOpenMode: PostOpenMode {
        get {
            if let raw = defaults.string(forKey: Keys.postOpenMode),
               let mode = PostOpenMode(rawValue: raw) {
                return mode
            }
            if defaults.bool(forKey: Keys.openExternalSafari) {
                return .externalSafari
            }
            return .inAppNative
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.postOpenMode)
            defaults.set(newValue == .externalSafari, forKey: Keys.openExternalSafari)
        }
    }

    static var backgroundRefreshEnabled: Bool {
        get { defaults.bool(forKey: Keys.backgroundRefreshEnabled) }
        set { defaults.set(newValue, forKey: Keys.backgroundRefreshEnabled) }
    }

    static func lastBackgroundPostId(for scopeKey: String) -> Int {
        defaults.integer(forKey: Keys.lastBackgroundPostIdPrefix + scopeKey)
    }

    static func setLastBackgroundPostId(_ id: Int, for scopeKey: String) {
        defaults.set(id, forKey: Keys.lastBackgroundPostIdPrefix + scopeKey)
    }

    static func searchHistory(for scopeKey: String) -> [String] {
        defaults.stringArray(forKey: Keys.searchHistoryPrefix + scopeKey) ?? []
    }

    static func setSearchHistory(_ items: [String], for scopeKey: String) {
        defaults.set(Array(items.prefix(12)), forKey: Keys.searchHistoryPrefix + scopeKey)
    }

    static func bookmarkedPosts(for scopeKey: String) -> [NodeSeekerPost] {
        guard let data = defaults.data(forKey: Keys.bookmarkedPostsPrefix + scopeKey),
              let list = try? JSONDecoder().decode([NodeSeekerPost].self, from: data)
        else { return [] }
        return list
    }

    static func setBookmarkedPosts(_ posts: [NodeSeekerPost], for scopeKey: String) {
        let trimmed = Array(posts.prefix(200))
        if let data = try? JSONEncoder().encode(trimmed) {
            defaults.set(data, forKey: Keys.bookmarkedPostsPrefix + scopeKey)
        }
    }

    static func clearLocalCache(for scopeKey: String?) {
        if let scopeKey {
            defaults.removeObject(forKey: Keys.searchHistoryPrefix + scopeKey)
            defaults.removeObject(forKey: Keys.lastBackgroundPostIdPrefix + scopeKey)
        }
        URLCache.shared.removeAllCachedResponses()
    }
}
