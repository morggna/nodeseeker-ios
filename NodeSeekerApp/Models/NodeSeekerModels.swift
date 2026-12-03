import Foundation
import SwiftUI

// MARK: - Session & Auth

struct NodeSeekerSession: Codable, Equatable, Sendable {
    let serverURL: String
    let sessionId: String
    let userId: Int?
    let username: String
    let expiresAt: String?
    let createdAt: String?

    var sessionPrefix: String {
        if sessionId.count <= 8 { return sessionId }
        return "\(sessionId.prefix(8))…"
    }
}

struct SessionVerifyInfo: Equatable, Sendable {
    let userId: Int?
    let username: String
    let idPrefix: String?
    let expiresAt: String?
    let createdAt: String?
}

// MARK: - Date Parsing Utilities

enum NodeSeekerDateParser {
    private static let lock = NSLock()

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let sqliteUTC: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let sqliteUTCFractional: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    private static let fullDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let d = isoFractional.date(from: trimmed) { return d }
        if let d = isoStandard.date(from: trimmed) { return d }
        if let d = sqliteUTCFractional.date(from: trimmed) { return d }
        if let d = sqliteUTC.date(from: trimmed) { return d }
        return nil
    }

    static func relativeString(from raw: String?, now: Date = Date()) -> String {
        guard let date = parse(raw) else { return raw ?? "" }
        let delta = now.timeIntervalSince(date)
        if delta < 60 {
            return "刚刚"
        }
        if delta < 3600 {
            return "\(Int(delta / 60)) 分钟前"
        }
        if delta < 86400 {
            return "\(Int(delta / 3600)) 小时前"
        }
        lock.lock()
        defer { lock.unlock() }
        let cal = Calendar.current
        if cal.isDateInYesterday(date) {
            return "昨天 \(shortTimeFormatter.string(from: date))"
        }
        if cal.component(.year, from: date) == cal.component(.year, from: now) {
            return monthDayTimeFormatter.string(from: date)
        }
        return fullDateTimeFormatter.string(from: date)
    }

    static func nodedailyTimeString(from raw: String?, now: Date = Date()) -> String {
        guard let date = parse(raw) else { return raw ?? "" }
        lock.lock()
        defer { lock.unlock() }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return "今天 \(shortTimeFormatter.string(from: date))"
        }
        if cal.isDateInYesterday(date) {
            return "昨天 \(shortTimeFormatter.string(from: date))"
        }
        if cal.component(.year, from: date) == cal.component(.year, from: now) {
            return monthDayTimeFormatter.string(from: date)
        }
        return fullDateTimeFormatter.string(from: date)
    }

    static func fullString(from raw: String?) -> String {
        guard let date = parse(raw) else { return raw ?? "—" }
        lock.lock()
        defer { lock.unlock() }
        return fullDateTimeFormatter.string(from: date)
    }
}

// MARK: - Category Metadata

struct CategoryMeta: Identifiable, Hashable, Sendable {
    let slug: String
    let label: String
    let icon: String
    let tintHex: UInt32

    var id: String { slug }

    var color: Color {
        Color(
            red: Double((tintHex >> 16) & 0xFF) / 255.0,
            green: Double((tintHex >> 8) & 0xFF) / 255.0,
            blue: Double(tintHex & 0xFF) / 255.0
        )
    }
}

enum CategoryCatalog {
    static let known: [CategoryMeta] = [
        CategoryMeta(slug: "trade", label: "交易", icon: "tag.fill", tintHex: 0xE67E22),
        CategoryMeta(slug: "review", label: "测评", icon: "chart.bar.doc.horizontal.fill", tintHex: 0x8E44AD),
        CategoryMeta(slug: "tech", label: "技术", icon: "cpu.fill", tintHex: 0x2563EB),
        CategoryMeta(slug: "daily", label: "每日", icon: "bubble.left.and.bubble.right.fill", tintHex: 0x16A34A),
        CategoryMeta(slug: "info", label: "情报", icon: "bolt.fill", tintHex: 0xDC2626),
        CategoryMeta(slug: "carpool", label: "拼车", icon: "person.2.fill", tintHex: 0x0891B2),
        CategoryMeta(slug: "promotion", label: "推广", icon: "megaphone.fill", tintHex: 0xD97706),
        CategoryMeta(slug: "dev", label: "开发", icon: "chevron.left.forwardslash.chevron.right", tintHex: 0x4F46E5),
        CategoryMeta(slug: "expose", label: "曝光", icon: "exclamationmark.triangle.fill", tintHex: 0xB91C1C),
        CategoryMeta(slug: "ask", label: "问答", icon: "questionmark.circle.fill", tintHex: 0x0D9488),
        CategoryMeta(slug: "photo-share", label: "贴图", icon: "photo.fill", tintHex: 0xDB2777),
        CategoryMeta(slug: "life", label: "生活", icon: "cup.and.saucer.fill", tintHex: 0x65A30D),
        CategoryMeta(slug: "inside", label: "内版", icon: "lock.fill", tintHex: 0x475569),
        CategoryMeta(slug: "meaningless", label: "水贴", icon: "drop.fill", tintHex: 0x64748B),
        CategoryMeta(slug: "sandbox", label: "沙盒", icon: "shippingbox.fill", tintHex: 0x78716C),
    ]

    private static let bySlug: [String: CategoryMeta] = Dictionary(
        uniqueKeysWithValues: known.map { ($0.slug.lowercased(), $0) }
    )

    static let defaultSlugs: [String] = [
        "trade", "review", "tech", "daily", "info", "carpool", "promotion", "dev", "expose", "ask",
    ]

    static func meta(for raw: String) -> CategoryMeta {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = trimmed.lowercased()
        if let found = bySlug[key] {
            return found
        }
        if let byLabel = known.first(where: { $0.label == trimmed }) {
            return byLabel
        }
        return CategoryMeta(
            slug: trimmed.isEmpty ? "other" : trimmed,
            label: trimmed.isEmpty ? "其他" : trimmed,
            icon: "folder.fill",
            tintHex: 0x64748B
        )
    }

    static func mergedCategories(fromDynamic slugs: [String]) -> [CategoryMeta] {
        var result: [CategoryMeta] = []
        var seen = Set<String>()
        for slug in slugs + defaultSlugs {
            let trimmed = slug.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lower = trimmed.lowercased()
            if seen.insert(lower).inserted {
                result.append(meta(for: trimmed))
            }
        }
        return result
    }
}

// MARK: - Flexible JSON Parsing Helpers

enum JSONFlex {
    static func int(_ dict: [String: Any], _ keys: String...) -> Int? {
        for key in keys {
            guard let val = dict[key], !(val is NSNull) else { continue }
            if let i = val as? Int { return i }
            if let n = val as? NSNumber { return n.intValue }
            if let s = val as? String, let parsed = Int(s.trimmingCharacters(in: .whitespaces)) {
                return parsed
            }
        }
        return nil
    }

    static func string(_ dict: [String: Any], _ keys: String...) -> String? {
        for key in keys {
            guard let val = dict[key], !(val is NSNull) else { continue }
            if let s = val as? String { return s }
            if let n = val as? NSNumber { return n.stringValue }
        }
        return nil
    }

    static func nonEmptyString(_ dict: [String: Any], _ keys: String...) -> String? {
        for key in keys {
            if let s = string(dict, key) {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    static func bool(_ dict: [String: Any], _ keys: String...) -> Bool? {
        for key in keys {
            guard let val = dict[key], !(val is NSNull) else { continue }
            if let b = val as? Bool { return b }
            if let n = val as? NSNumber { return n.intValue != 0 }
            if let s = val as? String {
                switch s.trimmingCharacters(in: .whitespaces).lowercased() {
                case "1", "true", "yes", "on": return true
                case "0", "false", "no", "off": return false
                default: continue
                }
            }
        }
        return nil
    }
}

// MARK: - Post Model

struct NodeSeekerPost: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: Int
    let postId: Int
    let title: String
    let memo: String
    let category: String
    let creator: String
    let pushStatus: Int
    let subId: Int?
    let subKeyword1: String?
    let subKeyword2: String?
    let subKeyword3: String?
    let subCreator: String?
    let subCategory: String?
    let pubDate: String
    let pushDate: String?
    let createdAt: String?

    var webURL: URL? {
        URL(string: "https://www.nodeseek.com/post-\(postId)-1")
    }

    var isMatched: Bool {
        pushStatus == 1 || pushStatus == 3 || subId != nil || !matchedKeywords.isEmpty
    }

    var isPushed: Bool {
        pushStatus == 3
    }

    var matchedKeywords: [String] {
        [subKeyword1, subKeyword2, subKeyword3]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var categoryMeta: CategoryMeta {
        CategoryCatalog.meta(for: category)
    }

    var relativeTime: String {
        NodeSeekerDateParser.relativeString(from: pubDate.isEmpty ? createdAt : pubDate)
    }

    var nodedailyTime: String {
        NodeSeekerDateParser.nodedailyTimeString(from: pubDate.isEmpty ? createdAt : pubDate)
    }

    var cleanMemo: String {
        memo
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func from(dict: [String: Any]) -> NodeSeekerPost? {
        let postId = JSONFlex.int(dict, "post_id", "postId")
        let id = JSONFlex.int(dict, "id") ?? postId
        guard let resolvedId = id else { return nil }
        let resolvedPostId = postId ?? resolvedId
        let title = JSONFlex.string(dict, "title") ?? "(无标题)"
        return NodeSeekerPost(
            id: resolvedId,
            postId: resolvedPostId,
            title: title,
            memo: JSONFlex.string(dict, "memo", "content", "summary") ?? "",
            category: JSONFlex.string(dict, "category") ?? "daily",
            creator: JSONFlex.string(dict, "creator", "author") ?? "匿名",
            pushStatus: JSONFlex.int(dict, "push_status", "pushStatus") ?? 0,
            subId: JSONFlex.int(dict, "sub_id", "subId"),
            subKeyword1: JSONFlex.nonEmptyString(dict, "sub_keyword1", "subKeyword1"),
            subKeyword2: JSONFlex.nonEmptyString(dict, "sub_keyword2", "subKeyword2"),
            subKeyword3: JSONFlex.nonEmptyString(dict, "sub_keyword3", "subKeyword3"),
            subCreator: JSONFlex.nonEmptyString(dict, "sub_creator", "subCreator"),
            subCategory: JSONFlex.nonEmptyString(dict, "sub_category", "subCategory"),
            pubDate: JSONFlex.string(dict, "pub_date", "pubDate") ?? "",
            pushDate: JSONFlex.nonEmptyString(dict, "push_date", "pushDate"),
            createdAt: JSONFlex.nonEmptyString(dict, "created_at", "createdAt")
        )
    }
}

struct PostsPageResponse: Sendable {
    let posts: [NodeSeekerPost]
    let hasMore: Bool
    let nextCursor: String?
    let total: Int?
    let page: Int?
    let totalPages: Int?
}

// MARK: - Keyword Subscription Model

struct KeywordSubscription: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: Int
    let keyword1: String?
    let keyword2: String?
    let keyword3: String?
    let creator: String?
    let category: String?
    let createdAt: String?
    let updatedAt: String?

    var keywords: [String] {
        [keyword1, keyword2, keyword3]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var displayTitle: String {
        if !keywords.isEmpty {
            return keywords.joined(separator: " + ")
        }
        var parts: [String] = []
        if let category, !category.isEmpty {
            parts.append("板块: \(CategoryCatalog.meta(for: category).label)")
        }
        if let creator, !creator.isEmpty {
            parts.append("作者: @\(creator)")
        }
        return parts.isEmpty ? "规则 #\(id)" : parts.joined(separator: " · ")
    }

    static func from(dict: [String: Any]) -> KeywordSubscription? {
        guard let id = JSONFlex.int(dict, "id") else { return nil }
        return KeywordSubscription(
            id: id,
            keyword1: JSONFlex.nonEmptyString(dict, "keyword1"),
            keyword2: JSONFlex.nonEmptyString(dict, "keyword2"),
            keyword3: JSONFlex.nonEmptyString(dict, "keyword3"),
            creator: JSONFlex.nonEmptyString(dict, "creator"),
            category: JSONFlex.nonEmptyString(dict, "category"),
            createdAt: JSONFlex.nonEmptyString(dict, "created_at", "createdAt"),
            updatedAt: JSONFlex.nonEmptyString(dict, "updated_at", "updatedAt")
        )
    }
}

struct SubscriptionDraft: Equatable {
    var keyword1: String = ""
    var keyword2: String = ""
    var keyword3: String = ""
    var creator: String = ""
    var category: String = ""

    init() {}

    init(from sub: KeywordSubscription) {
        keyword1 = sub.keyword1 ?? ""
        keyword2 = sub.keyword2 ?? ""
        keyword3 = sub.keyword3 ?? ""
        creator = sub.creator ?? ""
        category = sub.category ?? ""
    }

    var isValid: Bool {
        ![keyword1, keyword2, keyword3, creator, category]
            .allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func toRequestBody(includeEmptyAsClear: Bool) -> [String: Any] {
        var body: [String: Any] = [:]
        let pairs: [(String, String)] = [
            ("keyword1", keyword1),
            ("keyword2", keyword2),
            ("keyword3", keyword3),
            ("creator", creator),
            ("category", category),
        ]
        for (key, raw) in pairs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                body[key] = trimmed
            } else if includeEmptyAsClear {
                body[key] = ""
            }
        }
        return body
    }
}

// MARK: - Stats & Charts Models

struct NodeSeekerStats: Equatable, Sendable {
    let totalPosts: Int
    let todayPosts: Int
    let todayPushed: Int
    let pushedPosts: Int
    let matchedNotPushed: Int
    let totalSubscriptions: Int
    let lastUpdate: String?

    var totalMatched: Int {
        pushedPosts + matchedNotPushed
    }

    static func from(dict: [String: Any]) -> NodeSeekerStats {
        NodeSeekerStats(
            totalPosts: JSONFlex.int(dict, "total_posts", "totalPosts") ?? 0,
            todayPosts: JSONFlex.int(dict, "today_posts", "todayPosts") ?? 0,
            todayPushed: JSONFlex.int(dict, "today_pushed", "todayPushed", "today_matched", "todayMatched") ?? 0,
            pushedPosts: JSONFlex.int(dict, "pushed_posts", "pushedPosts") ?? 0,
            matchedNotPushed: JSONFlex.int(dict, "matched_not_pushed", "matchedNotPushed") ?? 0,
            totalSubscriptions: JSONFlex.int(dict, "total_subscriptions", "totalSubscriptions") ?? 0,
            lastUpdate: JSONFlex.nonEmptyString(dict, "last_update", "lastUpdate")
        )
    }
}

struct HourlyStatPoint: Identifiable, Equatable, Sendable {
    let hour: Int
    let count: Int
    let customLabel: String?

    var id: Int { hour }

    func displayHourLabel(referenceNow: Date = Date()) -> String {
        if let customLabel, !customLabel.isEmpty { return customLabel }
        let cal = Calendar.current
        if let slotDate = cal.date(byAdding: .hour, value: -(23 - hour), to: referenceNow) {
            let h = cal.component(.hour, from: slotDate)
            return String(format: "%02d:00", h)
        }
        return String(format: "%02d:00", hour)
    }
}

struct CategoryStatPoint: Identifiable, Equatable, Sendable {
    let category: String
    let count: Int

    var id: String { category }
    var meta: CategoryMeta { CategoryCatalog.meta(for: category) }
}

struct StatsChartsData: Equatable, Sendable {
    let hourly: [HourlyStatPoint]
    let category: [CategoryStatPoint]
}

enum StatsTimeframe: Int, CaseIterable, Identifiable {
    case last24h = 1
    case last7Days = 7
    case last30Days = 30
    case allTime = 0

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .last24h: return "24h"
        case .last7Days: return "7 天"
        case .last30Days: return "30 天"
        case .allTime: return "全部"
        }
    }
}

// MARK: - Config, Scheduler & Push Models

struct BarkConfigPatch: Equatable, Sendable {
    var newBarkUrl: String = ""
    var newBarkKey: String = ""
    var clearBarkCredentials: Bool = false

    var hasCredentialMutation: Bool {
        clearBarkCredentials
            || !newBarkUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !newBarkKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct NodeSeekerConfig: Equatable, Sendable {
    var rssUrl: String
    var rssIntervalSeconds: Int
    var rssProxy: String
    var onlyTitle: Bool
    var stopPush: Bool
    var barkEnabled: Bool
    /// Read-only masked Bark URL returned by GET /api/config (never echo back in PUT/test).
    var maskedBarkUrl: String?
    /// Read-only masked Bark Key returned by GET /api/config (never echo back in PUT/test).
    var maskedBarkKey: String?
    var barkConfigured: Bool
    var barkGroup: String
    var barkSound: String
    var serverSupportsBark: Bool
    var webhookEnabled: Bool
    var webhookConfigured: Bool
    var maskedWebhookUrl: String?
    var telegramMode: String
    var hasBotToken: Bool
    var hasChatId: Bool
    var boundUserName: String?
    var boundUserUsername: String?

    static let empty = NodeSeekerConfig(
        rssUrl: "https://rss.nodeseek.com/",
        rssIntervalSeconds: 60,
        rssProxy: "",
        onlyTitle: false,
        stopPush: false,
        barkEnabled: false,
        maskedBarkUrl: nil,
        maskedBarkKey: nil,
        barkConfigured: false,
        barkGroup: "NodeSeeker",
        barkSound: "",
        serverSupportsBark: false,
        webhookEnabled: false,
        webhookConfigured: false,
        maskedWebhookUrl: nil,
        telegramMode: "auto",
        hasBotToken: false,
        hasChatId: false,
        boundUserName: nil,
        boundUserUsername: nil
    )

    static func from(dict: [String: Any]) -> NodeSeekerConfig {
        let botToken = JSONFlex.nonEmptyString(dict, "bot_token", "botToken")
        let chatId = JSONFlex.nonEmptyString(dict, "chat_id", "chatId")
        let maskedBarkUrl = JSONFlex.nonEmptyString(dict, "bark_url", "barkUrl")
        let maskedBarkKey = JSONFlex.nonEmptyString(dict, "bark_key", "barkKey")
        let supportsBark = dict.keys.contains("bark_enabled")
            || dict.keys.contains("barkEnabled")
            || dict.keys.contains("bark_configured")
            || dict.keys.contains("barkConfigured")
            || dict.keys.contains("bark_url")
            || dict.keys.contains("barkUrl")
            || dict.keys.contains("bark_key")
            || dict.keys.contains("barkKey")
        let barkConfigured = JSONFlex.bool(dict, "bark_configured", "barkConfigured")
            ?? (maskedBarkUrl != nil || maskedBarkKey != nil)
        let maskedWebhookUrl = JSONFlex.nonEmptyString(dict, "webhook_url", "webhookUrl")
        let webhookConfigured = JSONFlex.bool(dict, "webhook_configured", "webhookConfigured")
            ?? (maskedWebhookUrl != nil)
        return NodeSeekerConfig(
            rssUrl: JSONFlex.nonEmptyString(dict, "rss_url", "rssUrl") ?? "https://rss.nodeseek.com/",
            rssIntervalSeconds: JSONFlex.int(dict, "rss_interval_seconds", "rssIntervalSeconds") ?? 60,
            rssProxy: JSONFlex.string(dict, "rss_proxy", "rssProxy") ?? "",
            onlyTitle: JSONFlex.bool(dict, "only_title", "onlyTitle") ?? false,
            stopPush: JSONFlex.bool(dict, "stop_push", "stopPush") ?? false,
            barkEnabled: JSONFlex.bool(dict, "bark_enabled", "barkEnabled") ?? false,
            maskedBarkUrl: maskedBarkUrl,
            maskedBarkKey: maskedBarkKey,
            barkConfigured: barkConfigured,
            barkGroup: JSONFlex.nonEmptyString(dict, "bark_group", "barkGroup") ?? "NodeSeeker",
            barkSound: JSONFlex.string(dict, "bark_sound", "barkSound") ?? "",
            serverSupportsBark: supportsBark,
            webhookEnabled: JSONFlex.bool(dict, "webhook_enabled", "webhookEnabled") ?? false,
            webhookConfigured: webhookConfigured,
            maskedWebhookUrl: maskedWebhookUrl,
            telegramMode: JSONFlex.nonEmptyString(dict, "telegram_mode", "telegramMode") ?? "webhook/polling",
            hasBotToken: JSONFlex.bool(dict, "bot_token_configured", "botTokenConfigured", "has_bot_token", "hasBotToken")
                ?? (botToken != nil),
            hasChatId: JSONFlex.bool(dict, "has_chat_id", "hasChatId") ?? (chatId != nil),
            boundUserName: JSONFlex.nonEmptyString(dict, "bound_user_name", "boundUserName"),
            boundUserUsername: JSONFlex.nonEmptyString(dict, "bound_user_username", "boundUserUsername")
        )
    }
}

struct SchedulerStatus: Equatable, Sendable {
    let isRunning: Bool
    let intervalSeconds: Int?
    let lastRun: String?
    let nextRun: String?
    let statusSummary: String
}

struct TelegramStatus: Equatable, Sendable {
    let configured: Bool
    let connected: Bool
    let bound: Bool
    let botUsername: String?
    let boundUserName: String?
    let stopPush: Bool
    let message: String?
}

// MARK: - Local App Preferences

enum PostOpenMode: String, CaseIterable, Identifiable {
    case inAppNative
    case inAppSafari
    case externalSafari

    var id: String { rawValue }

    var label: String {
        switch self {
        case .inAppNative: return "应用内原生详情（默认）"
        case .inAppSafari: return "内置 Safari"
        case .externalSafari: return "外部 Safari"
        }
    }

    var shortLabel: String {
        switch self {
        case .inAppNative: return "原生详情"
        case .inAppSafari: return "内置 Safari"
        case .externalSafari: return "外部 Safari"
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色模式"
        case .dark: return "暗夜星空"
        }
    }

    var iconName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon.stars"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
