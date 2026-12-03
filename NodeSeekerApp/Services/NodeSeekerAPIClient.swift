import Foundation

enum NodeSeekerAPIError: LocalizedError {
    case invalidURL(String)
    case loginFailed(String)
    case unauthorized
    case notSupported(String)
    case serverError(Int, String)
    case decodingFailed
    case network(Error)

    var errorDescription: String? {
        switch self {
        case let .invalidURL(reason):
            return reason
        case let .loginFailed(msg):
            return msg.isEmpty ? "用户名或密码错误" : msg
        case .unauthorized:
            return "登录状态已失效，请重新登录"
        case let .notSupported(msg):
            return msg
        case let .serverError(_, msg):
            return msg.isEmpty ? "服务器请求失败" : msg
        case .decodingFailed:
            return "数据解析失败，请检查服务器版本"
        case let .network(err):
            return err.localizedDescription
        }
    }
}

final class SameOriginRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let originalURL = task.originalRequest?.url,
              let nextURL = request.url,
              let origScheme = originalURL.scheme?.lowercased(),
              let nextScheme = nextURL.scheme?.lowercased(),
              let origHost = originalURL.host?.lowercased(),
              let nextHost = nextURL.host?.lowercased()
        else {
            completionHandler(nil)
            return
        }

        let sameOrigin = origScheme == nextScheme
            && origHost == nextHost
            && originalURL.port == nextURL.port
        completionHandler(sameOrigin ? request : nil)
    }
}

final class NodeSeekerAPIClient {
    static let searchIntentHeader = "X-NodeSeeker-Search-Intent"
    static let searchIntentValue = "enter-v6"

    private let urlSession: URLSession
    private let redirectDelegate = SameOriginRedirectDelegate()

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 60
        cfg.waitsForConnectivity = false
        urlSession = URLSession(configuration: cfg, delegate: redirectDelegate, delegateQueue: nil)
    }

    static func normalizeAndValidateBaseURL(_ raw: String) throws -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NodeSeekerAPIError.invalidURL("请输入 NodeSeeker 服务器地址")
        }
        if !trimmed.contains("://") {
            trimmed = "https://\(trimmed)"
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let comps = URLComponents(string: trimmed) else {
            throw NodeSeekerAPIError.invalidURL("服务器地址格式不正确")
        }
        guard let scheme = comps.scheme?.lowercased(), scheme == "https" else {
            throw NodeSeekerAPIError.invalidURL("请使用 HTTPS 服务器地址（如 https://ns.nouo.net）")
        }
        guard let host = comps.host, !host.isEmpty else {
            throw NodeSeekerAPIError.invalidURL("服务器地址缺少有效域名")
        }
        if comps.user != nil || comps.password != nil || comps.query != nil || comps.fragment != nil {
            throw NodeSeekerAPIError.invalidURL("服务器地址不能包含账号、查询参数或锚点")
        }
        guard let normalized = comps.url?.absoluteString else {
            throw NodeSeekerAPIError.invalidURL("服务器地址格式不正确")
        }
        return normalized.hasSuffix("/") ? String(normalized.dropLast()) : normalized
    }

    private func makeRequest(
        baseURL: String,
        path: String,
        queryItems: [URLQueryItem]? = nil,
        method: String = "GET",
        token: String? = nil,
        body: Data? = nil,
        extraHeaders: [String: String] = [:]
    ) throws -> URLRequest {
        guard var comps = URLComponents(string: baseURL + path) else {
            throw NodeSeekerAPIError.invalidURL("服务器请求地址无效")
        }
        if let queryItems, !queryItems.isEmpty {
            comps.queryItems = queryItems
        }
        guard let url = comps.url else {
            throw NodeSeekerAPIError.invalidURL("服务器请求地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ios-native/1.1.0", forHTTPHeaderField: "X-NodeSeeker-Client")
        if body != nil {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = body
        return req
    }

    private func execute(_ req: URLRequest, isLogin: Bool = false) async throws -> (Data, Int) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: req)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw CancellationError()
        } catch {
            throw NodeSeekerAPIError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw NodeSeekerAPIError.serverError(0, "无效的服务器响应")
        }

        if http.statusCode == 401 {
            if isLogin {
                let msg = Self.extractMessage(from: data) ?? "用户名或密码错误"
                throw NodeSeekerAPIError.loginFailed(msg)
            }
            throw NodeSeekerAPIError.unauthorized
        }

        guard (200 ..< 300).contains(http.statusCode) else {
            let msg = Self.extractMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw NodeSeekerAPIError.serverError(http.statusCode, msg)
        }

        return (data, http.statusCode)
    }

    private static func parseJSONObject(_ data: Data) throws -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NodeSeekerAPIError.decodingFailed
        }
        return obj
    }

    private static func extractMessage(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let msg = JSONFlex.nonEmptyString(obj, "message", "error") {
                return msg
            }
            if let errDict = obj["error"] as? [String: Any],
               let msg = JSONFlex.nonEmptyString(errDict, "message") {
                return msg
            }
        }
        if let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           !raw.hasPrefix("<") {
            return String(raw.prefix(160))
        }
        return nil
    }

    private static func checkEnvelopeSuccess(_ obj: [String: Any], isLogin: Bool = false) throws {
        if let success = JSONFlex.bool(obj, "success"), !success {
            let msg = JSONFlex.nonEmptyString(obj, "message", "error") ?? "请求失败"
            if isLogin {
                throw NodeSeekerAPIError.loginFailed(msg)
            }
            throw NodeSeekerAPIError.serverError(200, msg)
        }
    }

    // MARK: - Auth

    func login(baseURL: String, username: String, password: String) async throws -> NodeSeekerSession {
        let normalized = try Self.normalizeAndValidateBaseURL(baseURL)
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty, !password.isEmpty else {
            throw NodeSeekerAPIError.loginFailed("请输入用户名和密码")
        }

        let payload = try JSONSerialization.data(withJSONObject: [
            "username": trimmedUser,
            "password": password,
        ])
        let req = try makeRequest(baseURL: normalized, path: "/auth/login", method: "POST", body: payload)
        let (data, _) = try await execute(req, isLogin: true)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root, isLogin: true)

        let container = (root["data"] as? [String: Any]) ?? root
        guard let sessionId = JSONFlex.nonEmptyString(container, "sessionId", "session_id", "token")
            ?? JSONFlex.nonEmptyString(root, "sessionId", "session_id", "token")
        else {
            throw NodeSeekerAPIError.decodingFailed
        }

        let userDict = (container["user"] as? [String: Any]) ?? (root["user"] as? [String: Any])
        let resolvedUsername = userDict.flatMap { JSONFlex.nonEmptyString($0, "username", "name") } ?? trimmedUser
        let resolvedUserId = userDict.flatMap { JSONFlex.int($0, "id") }
        let expiresAt = JSONFlex.nonEmptyString(container, "expiresAt", "expires_at")
        let createdAt = JSONFlex.nonEmptyString(container, "createdAt", "created_at")

        return NodeSeekerSession(
            serverURL: normalized,
            sessionId: sessionId,
            userId: resolvedUserId,
            username: resolvedUsername,
            expiresAt: expiresAt,
            createdAt: createdAt
        )
    }

    func fetchMeOrVerify(session: NodeSeekerSession) async throws -> SessionVerifyInfo {
        do {
            let req = try makeRequest(
                baseURL: session.serverURL,
                path: "/auth/me",
                method: "GET",
                token: session.sessionId
            )
            let (data, _) = try await execute(req)
            let root = try Self.parseJSONObject(data)
            try Self.checkEnvelopeSuccess(root)
            let container = (root["data"] as? [String: Any]) ?? root
            let userDict = container["user"] as? [String: Any]
            let sessionDict = container["session"] as? [String: Any]
            return SessionVerifyInfo(
                userId: userDict.flatMap { JSONFlex.int($0, "id") } ?? session.userId,
                username: userDict.flatMap { JSONFlex.nonEmptyString($0, "username") } ?? session.username,
                idPrefix: sessionDict.flatMap { JSONFlex.nonEmptyString($0, "idPrefix", "id_prefix") },
                expiresAt: sessionDict.flatMap { JSONFlex.nonEmptyString($0, "expiresAt", "expires_at") },
                createdAt: sessionDict.flatMap { JSONFlex.nonEmptyString($0, "createdAt", "created_at") }
            )
        } catch let NodeSeekerAPIError.serverError(code, _) where code == 404 || code == 405 {
            let payload = try JSONSerialization.data(withJSONObject: ["sessionId": session.sessionId])
            let req = try makeRequest(
                baseURL: session.serverURL,
                path: "/auth/verify",
                method: "POST",
                token: session.sessionId,
                body: payload
            )
            let (data, _) = try await execute(req)
            let root = try Self.parseJSONObject(data)
            if let valid = JSONFlex.bool(root, "success"), !valid {
                throw NodeSeekerAPIError.unauthorized
            }
            let dataDict = root["data"] as? [String: Any]
            return SessionVerifyInfo(
                userId: dataDict.flatMap { JSONFlex.int($0, "userId", "user_id", "id") } ?? session.userId,
                username: dataDict.flatMap { JSONFlex.nonEmptyString($0, "username") } ?? session.username,
                idPrefix: session.sessionPrefix,
                expiresAt: dataDict.flatMap { JSONFlex.nonEmptyString($0, "expiresAt", "expires_at") },
                createdAt: dataDict.flatMap { JSONFlex.nonEmptyString($0, "createdAt", "created_at") }
            )
        }
    }

    func refreshSession(session: NodeSeekerSession) async throws -> NodeSeekerSession {
        let payload = try JSONSerialization.data(withJSONObject: ["sessionId": session.sessionId])
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/auth/refresh",
            method: "POST",
            token: session.sessionId,
            body: payload
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        let container = (root["data"] as? [String: Any]) ?? root
        let newId = JSONFlex.nonEmptyString(container, "sessionId", "session_id")
            ?? JSONFlex.nonEmptyString(root, "sessionId", "session_id")
            ?? session.sessionId
        let userDict = (container["user"] as? [String: Any]) ?? (root["user"] as? [String: Any])
        return NodeSeekerSession(
            serverURL: session.serverURL,
            sessionId: newId,
            userId: userDict.flatMap { JSONFlex.int($0, "id") } ?? session.userId,
            username: userDict.flatMap { JSONFlex.nonEmptyString($0, "username") } ?? session.username,
            expiresAt: JSONFlex.nonEmptyString(container, "expiresAt", "expires_at") ?? session.expiresAt,
            createdAt: JSONFlex.nonEmptyString(container, "createdAt", "created_at") ?? session.createdAt
        )
    }

    func logout(session: NodeSeekerSession) async {
        guard let payload = try? JSONSerialization.data(withJSONObject: ["sessionId": session.sessionId]),
              let req = try? makeRequest(
                  baseURL: session.serverURL,
                  path: "/auth/logout",
                  method: "POST",
                  token: session.sessionId,
                  body: payload
              )
        else { return }
        _ = try? await execute(req)
    }

    func changePassword(
        session: NodeSeekerSession,
        currentPassword: String,
        newPassword: String
    ) async throws -> String {
        let payload = try JSONSerialization.data(withJSONObject: [
            "oldPassword": currentPassword,
            "newPassword": newPassword,
        ])
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/auth/change-password",
            method: "POST",
            token: session.sessionId,
            body: payload
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        return JSONFlex.nonEmptyString(root, "message") ?? "密码已更新"
    }

    // MARK: - Posts Feed & Search

    func fetchPosts(
        session: NodeSeekerSession,
        limit: Int = 30,
        page: Int = 1,
        cursor: String? = nil,
        sinceId: Int? = nil,
        category: String? = nil,
        creator: String? = nil,
        matchedOnly: Bool = false,
        search: String? = nil,
        subId: Int? = nil
    ) async throws -> PostsPageResponse {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "skipCount", value: "1"),
            URLQueryItem(name: "page", value: String(max(1, page))),
        ]
        if let cursor, !cursor.isEmpty {
            items.append(URLQueryItem(name: "cursor", value: cursor))
        }
        if let sinceId, sinceId > 0 {
            items.append(URLQueryItem(name: "sinceId", value: String(sinceId)))
        }
        if let category, !category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "category", value: category))
        }
        if let creator, !creator.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "creator", value: creator))
        }
        if matchedOnly {
            items.append(URLQueryItem(name: "pushStatusIn", value: "1,3"))
        }
        if let subId, subId > 0 {
            items.append(URLQueryItem(name: "subId", value: String(subId)))
        }

        var extraHeaders: [String: String] = [:]
        let trimmedSearch = search?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedSearch.isEmpty {
            items.append(URLQueryItem(name: "search", value: trimmedSearch))
            extraHeaders[Self.searchIntentHeader] = Self.searchIntentValue
        }

        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/posts",
            queryItems: items,
            method: "GET",
            token: session.sessionId,
            extraHeaders: extraHeaders
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)

        let payload = (root["data"] as? [String: Any]) ?? root
        let rawPosts = (payload["posts"] as? [[String: Any]])
            ?? (payload["items"] as? [[String: Any]])
            ?? []
        let posts = rawPosts.compactMap { NodeSeekerPost.from(dict: $0) }

        let paginationDict = (payload["pagination"] as? [String: Any]) ?? payload
        let nextCursor = JSONFlex.nonEmptyString(paginationDict, "nextCursor", "next_cursor")
            ?? JSONFlex.nonEmptyString(payload, "nextCursor", "next_cursor")
        let total = JSONFlex.int(paginationDict, "total") ?? JSONFlex.int(payload, "total")
        let respPage = JSONFlex.int(paginationDict, "page") ?? JSONFlex.int(payload, "page")
        let totalPages = JSONFlex.int(paginationDict, "totalPages", "total_pages")
            ?? JSONFlex.int(payload, "totalPages", "total_pages")

        let explicitHasMore = JSONFlex.bool(paginationDict, "hasMore", "has_more")
            ?? JSONFlex.bool(payload, "hasMore", "has_more")

        let resolvedHasMore: Bool
        if let explicitHasMore {
            resolvedHasMore = explicitHasMore
        } else if let nextCursor, !nextCursor.isEmpty {
            resolvedHasMore = true
        } else if let respPage, let totalPages {
            resolvedHasMore = respPage < totalPages
        } else {
            resolvedHasMore = posts.count >= limit
        }

        return PostsPageResponse(
            posts: posts,
            hasMore: resolvedHasMore,
            nextCursor: nextCursor,
            total: total,
            page: respPage,
            totalPages: totalPages
        )
    }

    // MARK: - Keyword Subscriptions CRUD

    func fetchSubscriptions(session: NodeSeekerSession) async throws -> [KeywordSubscription] {
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/subscriptions",
            method: "GET",
            token: session.sessionId
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)

        let rawList: [[String: Any]]
        if let arr = root["data"] as? [[String: Any]] {
            rawList = arr
        } else if let dict = root["data"] as? [String: Any],
                  let arr = dict["subscriptions"] as? [[String: Any]] {
            rawList = arr
        } else if let arr = root["subscriptions"] as? [[String: Any]] {
            rawList = arr
        } else {
            rawList = []
        }

        return rawList.compactMap { KeywordSubscription.from(dict: $0) }
    }

    func createSubscription(session: NodeSeekerSession, draft: SubscriptionDraft) async throws -> KeywordSubscription? {
        let body = try JSONSerialization.data(withJSONObject: draft.toRequestBody(includeEmptyAsClear: false))
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/subscriptions",
            method: "POST",
            token: session.sessionId,
            body: body
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        if let subDict = root["data"] as? [String: Any] {
            return KeywordSubscription.from(dict: subDict)
        }
        return nil
    }

    func updateSubscription(
        session: NodeSeekerSession,
        id: Int,
        draft: SubscriptionDraft
    ) async throws -> KeywordSubscription? {
        let body = try JSONSerialization.data(withJSONObject: draft.toRequestBody(includeEmptyAsClear: true))
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/subscriptions/\(id)",
            method: "PUT",
            token: session.sessionId,
            body: body
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        if let subDict = root["data"] as? [String: Any] {
            return KeywordSubscription.from(dict: subDict)
        }
        return nil
    }

    func deleteSubscription(session: NodeSeekerSession, id: Int) async throws {
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/subscriptions/\(id)",
            method: "DELETE",
            token: session.sessionId
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
    }

    // MARK: - Stats & Charts

    func fetchStats(session: NodeSeekerSession) async throws -> NodeSeekerStats {
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/stats",
            method: "GET",
            token: session.sessionId
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        let payload = (root["data"] as? [String: Any]) ?? root
        return NodeSeekerStats.from(dict: payload)
    }

    func fetchStatsCharts(session: NodeSeekerSession, days: Int) async throws -> StatsChartsData {
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/stats/charts",
            queryItems: [URLQueryItem(name: "days", value: String(days))],
            method: "GET",
            token: session.sessionId
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        let payload = (root["data"] as? [String: Any]) ?? root

        let hourlyRaw = (payload["hourly"] as? [[String: Any]]) ?? []
        let hourly = hourlyRaw.compactMap { item -> HourlyStatPoint? in
            guard let h = JSONFlex.int(item, "hour") else { return nil }
            let count = JSONFlex.int(item, "count") ?? 0
            let label = JSONFlex.nonEmptyString(item, "label")
            return HourlyStatPoint(hour: h, count: count, customLabel: label)
        }

        let categoryRaw = (payload["category"] as? [[String: Any]])
            ?? (payload["categories"] as? [[String: Any]])
            ?? []
        let category = categoryRaw.compactMap { item -> CategoryStatPoint? in
            guard let cat = JSONFlex.nonEmptyString(item, "category", "name") else { return nil }
            let count = JSONFlex.int(item, "count") ?? 0
            return CategoryStatPoint(category: cat, count: count)
        }

        return StatsChartsData(hourly: hourly, category: category)
    }

    // MARK: - Config, Push & Scheduler

    func fetchConfig(session: NodeSeekerSession) async throws -> NodeSeekerConfig {
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/config",
            method: "GET",
            token: session.sessionId
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        let payload = (root["data"] as? [String: Any]) ?? root
        return NodeSeekerConfig.from(dict: payload)
    }

    static func normalizeAndValidateBarkURL(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NodeSeekerAPIError.invalidURL("请输入 Bark 推送地址")
        }
        guard let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https",
              let host = comps.host,
              !host.isEmpty
        else {
            throw NodeSeekerAPIError.invalidURL("Bark 推送地址必须为有效的 HTTPS URL（如 https://api.day.app/YOUR_KEY）")
        }
        if comps.user != nil || comps.password != nil || comps.fragment != nil {
            throw NodeSeekerAPIError.invalidURL("Bark 推送地址格式不支持内嵌账号或锚点")
        }
        guard let normalized = comps.url?.absoluteString else {
            throw NodeSeekerAPIError.invalidURL("Bark 推送地址格式无效")
        }
        return normalized.hasSuffix("/") ? String(normalized.dropLast()) : normalized
    }

    private func executeDirectExternal(_ req: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: req)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw CancellationError()
        } catch {
            throw NodeSeekerAPIError.network(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw NodeSeekerAPIError.serverError(0, "外部推送服务响应无效")
        }
        // Never map external Bark 401/403 to NodeSeekerAPIError.unauthorized
        if http.statusCode == 401 || http.statusCode == 403 {
            let msg = Self.extractMessage(from: data) ?? "Bark 推送鉴权失败（HTTP \(http.statusCode)），请检查地址或设备 Key"
            throw NodeSeekerAPIError.serverError(http.statusCode, msg)
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let msg = Self.extractMessage(from: data) ?? "Bark 推送失败 (HTTP \(http.statusCode))"
            throw NodeSeekerAPIError.serverError(http.statusCode, msg)
        }
        return data
    }

    func updateConfig(
        session: NodeSeekerSession,
        previous: NodeSeekerConfig,
        updated: NodeSeekerConfig,
        barkPatch: BarkConfigPatch = BarkConfigPatch()
    ) async throws -> NodeSeekerConfig {
        var patch: [String: Any] = [:]

        let trimmedRss = updated.rssUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedRss != previous.rssUrl.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard let comps = URLComponents(string: trimmedRss),
                  let scheme = comps.scheme?.lowercased(),
                  scheme == "https" || scheme == "http",
                  let host = comps.host, !host.isEmpty
            else {
                throw NodeSeekerAPIError.invalidURL("RSS 源地址格式无效")
            }
            patch["rss_url"] = trimmedRss
        }

        let clampedInterval = max(10, min(3600, updated.rssIntervalSeconds))
        if clampedInterval != previous.rssIntervalSeconds {
            patch["rss_interval_seconds"] = clampedInterval
        }
        if updated.onlyTitle != previous.onlyTitle {
            patch["only_title"] = updated.onlyTitle ? 1 : 0
        }
        if updated.stopPush != previous.stopPush {
            patch["stop_push"] = updated.stopPush ? 1 : 0
        }

        let newBarkUrl = barkPatch.newBarkUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let newBarkKey = barkPatch.newBarkKey.trimmingCharacters(in: .whitespacesAndNewlines)

        if barkPatch.clearBarkCredentials {
            patch["bark_url"] = NSNull()
            patch["bark_key"] = NSNull()
            patch["bark_enabled"] = 0
        } else {
            if !newBarkUrl.isEmpty {
                guard !newBarkUrl.contains("****") else {
                    throw NodeSeekerAPIError.invalidURL("请填写完整的未脱敏 Bark HTTPS 地址，或留空保持不变")
                }
                let normalizedBark = try Self.normalizeAndValidateBarkURL(newBarkUrl)
                patch["bark_url"] = normalizedBark
            }
            if !newBarkKey.isEmpty {
                guard !newBarkKey.contains("****") else {
                    throw NodeSeekerAPIError.invalidURL("请填写完整的未脱敏 Bark Key，或留空保持不变")
                }
                patch["bark_key"] = newBarkKey
            }
            if updated.barkEnabled != previous.barkEnabled {
                if updated.barkEnabled && !previous.barkConfigured && newBarkUrl.isEmpty && newBarkKey.isEmpty {
                    throw NodeSeekerAPIError.invalidURL("启用 Bark 推送前请先填写 Bark URL 或 Bark Key")
                }
                patch["bark_enabled"] = updated.barkEnabled ? 1 : 0
            }
        }

        let trimmedGroup = updated.barkGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        let prevGroup = previous.barkGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedGroup != prevGroup {
            patch["bark_group"] = trimmedGroup.isEmpty ? "NodeSeeker" : trimmedGroup
        }

        let trimmedSound = updated.barkSound.trimmingCharacters(in: .whitespacesAndNewlines)
        let prevSound = previous.barkSound.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSound != prevSound {
            patch["bark_sound"] = trimmedSound.isEmpty ? NSNull() : trimmedSound
        }

        guard !patch.isEmpty else {
            return previous
        }

        let body = try JSONSerialization.data(withJSONObject: patch)
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/config",
            method: "PUT",
            token: session.sessionId,
            body: body
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        let payload = (root["data"] as? [String: Any]) ?? root
        return NodeSeekerConfig.from(dict: payload)
    }

    func testBarkDirectOnly(barkUrl: String, targetOpenURL: String) async throws -> String {
        let normalizedBark = try Self.normalizeAndValidateBarkURL(barkUrl)
        guard let targetURL = URL(string: normalizedBark) else {
            throw NodeSeekerAPIError.invalidURL("Bark 推送地址格式无效")
        }
        let barkPayload = try JSONSerialization.data(withJSONObject: [
            "title": "NodeSeeker 测试推送",
            "body": "来自 NodeSeeker iOS 客户端的 Bark 连通性测试成功",
            "group": "NodeSeeker",
            "url": targetOpenURL,
        ])
        var directReq = URLRequest(url: targetURL)
        directReq.httpMethod = "POST"
        directReq.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        directReq.httpBody = barkPayload
        let data = try await executeDirectExternal(directReq)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = JSONFlex.int(obj, "code"), code != 200 {
            let msg = JSONFlex.nonEmptyString(obj, "message") ?? "Bark 返回状态 \(code)"
            throw NodeSeekerAPIError.serverError(code, msg)
        }
        return "已通过本机直连发送 Bark 测试推送"
    }

    func testBarkPush(
        session: NodeSeekerSession,
        barkUrlOverride: String? = nil,
        barkKeyOverride: String? = nil,
        barkGroup: String? = nil,
        barkSound: String? = nil,
        serverAssisted: Bool
    ) async throws -> String {
        let cleanUrl = barkUrlOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanKey = barkKeyOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !cleanUrl.isEmpty {
            guard !cleanUrl.contains("****") else {
                throw NodeSeekerAPIError.invalidURL("检测到脱敏占位符，请留空以使用服务端已保存的 Bark 配置，或输入完整地址")
            }
            _ = try Self.normalizeAndValidateBarkURL(cleanUrl)
        }
        if !cleanKey.isEmpty {
            guard !cleanKey.contains("****") else {
                throw NodeSeekerAPIError.invalidURL("检测到脱敏占位符，请留空以使用服务端已保存的 Bark Key，或输入完整 Key")
            }
        }

        guard serverAssisted else {
            return try await testBarkDirectOnly(barkUrl: cleanUrl, targetOpenURL: session.serverURL)
        }

        // Only send bark_url / bark_key when explicitly overridden; otherwise omit so server uses stored secrets.
        var payloadObj: [String: Any] = [:]
        if !cleanUrl.isEmpty {
            payloadObj["bark_url"] = try Self.normalizeAndValidateBarkURL(cleanUrl)
        }
        if !cleanKey.isEmpty {
            payloadObj["bark_key"] = cleanKey
        }
        if let group = barkGroup {
            let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
            payloadObj["bark_group"] = trimmed.isEmpty ? "NodeSeeker" : trimmed
        }
        if let sound = barkSound {
            let trimmed = sound.trimmingCharacters(in: .whitespacesAndNewlines)
            payloadObj["bark_sound"] = trimmed.isEmpty ? NSNull() : trimmed
        }

        let body = try JSONSerialization.data(withJSONObject: payloadObj)
        do {
            let req = try makeRequest(
                baseURL: session.serverURL,
                path: "/api/push/test-bark",
                method: "POST",
                token: session.sessionId,
                body: body
            )
            let (data, _) = try await execute(req)
            let root = try Self.parseJSONObject(data)
            try Self.checkEnvelopeSuccess(root)
            return JSONFlex.nonEmptyString(root, "message") ?? "服务端 Bark 测试推送已发送"
        } catch let NodeSeekerAPIError.serverError(code, _) where code == 404 || code == 405 {
            guard !cleanUrl.isEmpty else {
                throw NodeSeekerAPIError.notSupported("当前服务端未提供 /api/push/test-bark，请填写完整 Bark HTTPS 地址进行本机直连测试")
            }
            return try await testBarkDirectOnly(barkUrl: cleanUrl, targetOpenURL: session.serverURL)
        }
    }

    func fetchSchedulerStatus(session: NodeSeekerSession) async throws -> SchedulerStatus {
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/scheduler/status",
            method: "GET",
            token: session.sessionId
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        let payload = (root["data"] as? [String: Any]) ?? root
        let taskDict = (payload["rssTask"] as? [String: Any]) ?? payload
        let running = JSONFlex.bool(taskDict, "running", "isRunning", "active", "enabled") ?? false
        let interval = JSONFlex.int(taskDict, "intervalSeconds", "rssIntervalSeconds", "interval")
        let lastRun = JSONFlex.nonEmptyString(taskDict, "lastRun", "lastRunTime", "last_run")
        let nextRun = JSONFlex.nonEmptyString(taskDict, "nextRun", "nextRunTime", "next_run")
        let summary: String
        if running, let interval {
            summary = "运行中 · 每 \(interval) 秒"
        } else {
            summary = running ? "调度器运行中" : "调度器未运行"
        }
        return SchedulerStatus(
            isRunning: running,
            intervalSeconds: interval,
            lastRun: lastRun,
            nextRun: nextRun,
            statusSummary: summary
        )
    }

    func triggerRSSFetch(session: NodeSeekerSession) async throws -> String {
        do {
            let req = try makeRequest(
                baseURL: session.serverURL,
                path: "/api/scheduler/rss/run",
                method: "POST",
                token: session.sessionId
            )
            let (data, _) = try await execute(req)
            let root = try Self.parseJSONObject(data)
            try Self.checkEnvelopeSuccess(root)
            return JSONFlex.nonEmptyString(root, "message") ?? "已触发 RSS 抓取"
        } catch let NodeSeekerAPIError.serverError(code, _) where code == 404 || code == 503 {
            let req = try makeRequest(
                baseURL: session.serverURL,
                path: "/api/rss/fetch",
                method: "POST",
                token: session.sessionId
            )
            let (data, _) = try await execute(req)
            let root = try Self.parseJSONObject(data)
            try Self.checkEnvelopeSuccess(root)
            return JSONFlex.nonEmptyString(root, "message") ?? "已完成 RSS 抓取"
        }
    }

    func fetchTelegramStatus(session: NodeSeekerSession) async throws -> TelegramStatus {
        let req = try makeRequest(
            baseURL: session.serverURL,
            path: "/api/telegram/status",
            method: "GET",
            token: session.sessionId
        )
        let (data, _) = try await execute(req)
        let root = try Self.parseJSONObject(data)
        try Self.checkEnvelopeSuccess(root)
        let payload = (root["data"] as? [String: Any]) ?? root
        let botInfo = payload["bot_info"] as? [String: Any]
        let cfg = payload["config"] as? [String: Any]
        return TelegramStatus(
            configured: JSONFlex.bool(payload, "configured") ?? false,
            connected: JSONFlex.bool(payload, "connected") ?? false,
            bound: JSONFlex.bool(payload, "bound") ?? false,
            botUsername: botInfo.flatMap { JSONFlex.nonEmptyString($0, "username", "first_name") },
            boundUserName: cfg.flatMap { JSONFlex.nonEmptyString($0, "bound_user_name", "bound_user_username") },
            stopPush: cfg.flatMap { JSONFlex.bool($0, "stop_push") } ?? false,
            message: JSONFlex.nonEmptyString(root, "message")
        )
    }
}
