import Foundation
import SwiftUI

// MARK: - Rich Parsed Post Models

struct PostInlineLink: Identifiable, Equatable, Sendable {
    let id: Int
    let label: String
    let url: URL
}

enum PostContentBlock: Identifiable, Equatable, Sendable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, attributed: AttributedString, plainText: String, links: [PostInlineLink])
    case quote(id: Int, text: String)
    case list(id: Int, items: [String], ordered: Bool)
    case code(id: Int, code: String)
    case image(id: Int, url: URL)

    var id: Int {
        switch self {
        case let .heading(id, _, _): return id
        case let .paragraph(id, _, _, _): return id
        case let .quote(id, _): return id
        case let .list(id, _, _): return id
        case let .code(id, _): return id
        case let .image(id, _): return id
        }
    }
}

struct ParsedPostAuthor: Equatable, Sendable {
    let name: String
    let userId: Int?
    let avatarURL: URL?
    let isOP: Bool
    let roleTag: String?
}

struct ParsedPostComment: Identifiable, Equatable, Sendable {
    let id: String
    let stableKey: String?
    let floor: Int?
    let author: ParsedPostAuthor
    let timestamp: String?
    let blocks: [PostContentBlock]
}

struct ParsedNodeSeekPost: Equatable, Sendable {
    let opAuthor: ParsedPostAuthor?
    let opTimestamp: String?
    let bodyBlocks: [PostContentBlock]
    let comments: [ParsedPostComment]
    let loadedPage: Int
    let totalPages: Int
    let wasTruncated: Bool

    var hasNextPage: Bool {
        loadedPage < totalPages
    }
}

enum PostFetchState: Equatable {
    case idle
    case loading
    case loaded(ParsedNodeSeekPost)
    case verificationRequired(String)
    case failed(String)
}

// MARK: - NodeSeek HTML Fetcher & Editorial Parser

enum PostHTMLFetcher {
    private static let baseOrigin = URL(string: "https://www.nodeseek.com")!
    private static let maxResponseBytes = 1_572_864 // 1.5 MB cap
    private static let maxCommentsPerPage = 50

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 20
        cfg.httpShouldSetCookies = true
        return URLSession(configuration: cfg)
    }()

    static func postPageURL(postId: Int, page: Int = 1) -> URL? {
        URL(string: "https://www.nodeseek.com/post-\(postId)-\(max(1, page))")
    }

    static func fetch(
        postId: Int,
        page: Int = 1,
        knownOPName: String? = nil,
        knownOPUserId: Int? = nil
    ) async -> PostFetchState {
        guard let postURL = postPageURL(postId: postId, page: page) else {
            return .failed("帖子链接无效")
        }

        var req = URLRequest(url: postURL)
        req.httpMethod = "GET"
        req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )

        do {
            let (asyncBytes, response) = try await session.bytes(for: req)
            if Task.isCancelled { return .idle }

            guard let http = response as? HTTPURLResponse else {
                return .failed("无法读取原帖响应")
            }

            let cfMitigated = http.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() ?? ""
            if cfMitigated.contains("challenge") || http.statusCode == 403 || http.statusCode == 503 {
                return .verificationRequired("NodeSeek 原帖受 Cloudflare 校验或需登录查看完整楼层与回复")
            }

            guard (200 ..< 300).contains(http.statusCode) else {
                return .failed("原帖返回状态 HTTP \(http.statusCode)")
            }

            var buffer = Data()
            var hitByteCap = false
            buffer.reserveCapacity(min(65536, max(0, Int(http.expectedContentLength))))
            for try await byte in asyncBytes {
                if Task.isCancelled { return .idle }
                if buffer.count >= maxResponseBytes {
                    hitByteCap = true
                    break
                }
                buffer.append(byte)
            }

            if Task.isCancelled { return .idle }

            let html = String(data: buffer, encoding: .utf8)
                ?? String(data: buffer, encoding: .isoLatin1)
                ?? ""

            if isStructuralCloudflareChallenge(html) {
                return .verificationRequired("NodeSeek 原帖受 Cloudflare 校验或需登录查看完整楼层与回复")
            }

            if let parsed = parseNodeSeekHTML(
                html,
                postId: postId,
                page: page,
                wasTruncated: hitByteCap,
                knownOPName: knownOPName,
                knownOPUserId: knownOPUserId
            ) {
                if page == 1 && parsed.bodyBlocks.isEmpty && parsed.comments.isEmpty {
                    return .failed("未能解析原帖正文结构，请切换到「网页原帖」查看完整内容与回复")
                }
                return .loaded(parsed)
            }

            if Task.isCancelled { return .idle }
            return .failed("未能解析原帖正文结构，请切换到「网页原帖」查看完整内容与回复")
        } catch is CancellationError {
            return .idle
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            return .idle
        } catch {
            return .failed("拉取原帖失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Safe URL Normalization

    static func resolveSafeHTTPSURL(_ raw: String?, restrictToNodeSeek: Bool = false) -> URL? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        s = decodeHTMLEntities(s)
        if s.hasPrefix("//") {
            s = "https:" + s
        }
        guard let url = URL(string: s, relativeTo: baseOrigin)?.absoluteURL,
              PublicNetworkGuard.isAllowedURL(url, restrictToNodeSeek: restrictToNodeSeek)
        else {
            return nil
        }
        return url
    }

    // MARK: - Structural Cloudflare Gate Detection

    private static func isStructuralCloudflareChallenge(_ html: String) -> Bool {
        let lower = html.lowercased()
        if lower.contains("post-content") {
            return false
        }
        let headEnd = lower.range(of: "</head>")?.upperBound
            ?? lower.index(lower.startIndex, offsetBy: min(4096, lower.count))
        let headSlice = String(lower[..<headEnd])
        let bodyPrefix = String(lower.prefix(4096))
        return headSlice.contains("<title>just a moment")
            || headSlice.contains("<title>attention required")
            || bodyPrefix.contains("window._cf_chl_opt")
            || bodyPrefix.contains("id=\"challenge-running\"")
            || bodyPrefix.contains("id=\"challenge-form\"")
            || headSlice.contains("/cdn-cgi/challenge-platform/")
    }

    // MARK: - Page & Article Extraction

    private struct ExtractedArticle {
        let range: Range<String.Index>
        let innerHTML: String
    }

    private struct ParsedMetaBlock {
        let commentId: String?
        let author: ParsedPostAuthor
        let floor: Int?
        let timestamp: String?
    }

    private static func parseNodeSeekHTML(
        _ html: String,
        postId: Int,
        page: Int,
        wasTruncated: Bool,
        knownOPName: String?,
        knownOPUserId: Int?
    ) -> ParsedNodeSeekPost? {
        let articles = extractPostContentArticles(from: html, limit: 1 + maxCommentsPerPage)
        guard !articles.isEmpty else { return nil }

        let totalPages = extractTotalPagesFromPagers(in: html, postId: postId, currentPage: page)

        var opAuthor: ParsedPostAuthor?
        var opTimestamp: String?
        var bodyBlocks: [PostContentBlock] = []
        var comments: [ParsedPostComment] = []

        var resolvedOPName = knownOPName?.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedOPUserId = knownOPUserId

        for (index, article) in articles.enumerated() {
            if Task.isCancelled { return nil }

            let meta = extractMetaBeforeArticle(
                in: html,
                articleRange: article.range,
                isFirstOnPageOne: page == 1 && index == 0,
                opName: resolvedOPName,
                opUserId: resolvedOPUserId
            )

            let isOPArticle = (page == 1 && index == 0) || meta.floor == 0
            let blocks = parseFragmentToBlocks(article.innerHTML)

            if isOPArticle {
                let opName = meta.author.name.isEmpty ? (resolvedOPName ?? "楼主") : meta.author.name
                let confirmedOP = ParsedPostAuthor(
                    name: opName,
                    userId: meta.author.userId,
                    avatarURL: meta.author.avatarURL,
                    isOP: true,
                    roleTag: meta.author.roleTag
                )
                opAuthor = confirmedOP
                opTimestamp = meta.timestamp
                bodyBlocks = blocks
                if !confirmedOP.name.isEmpty {
                    resolvedOPName = confirmedOP.name
                }
                if let uid = confirmedOP.userId {
                    resolvedOPUserId = uid
                }
            } else {
                guard !blocks.isEmpty else { continue }
                let observedFloor = meta.floor
                let displayAuthorName: String
                if !meta.author.name.isEmpty {
                    displayAuthorName = meta.author.name
                } else if let observedFloor {
                    displayAuthorName = "楼层 #\(observedFloor)"
                } else {
                    displayAuthorName = "楼层用户"
                }

                // Strict OP attribution: UID takes precedence when both UIDs exist; never match empty/fallback names
                let authorIsOP: Bool
                if meta.author.isOP {
                    authorIsOP = true
                } else if let cUid = meta.author.userId, let oUid = resolvedOPUserId {
                    authorIsOP = (cUid == oUid)
                } else if meta.author.userId == nil,
                          resolvedOPUserId == nil,
                          !meta.author.name.isEmpty,
                          let oName = resolvedOPName, !oName.isEmpty {
                    authorIsOP = (meta.author.name == oName)
                } else {
                    authorIsOP = false
                }

                let finalAuthor = ParsedPostAuthor(
                    name: displayAuthorName,
                    userId: meta.author.userId,
                    avatarURL: meta.author.avatarURL,
                    isOP: authorIsOP,
                    roleTag: meta.author.roleTag
                )
                let stableKey: String? = meta.commentId ?? observedFloor.map { "floor-\($0)" }
                comments.append(
                    ParsedPostComment(
                        id: stableKey ?? "p\(page)-idx\(index)",
                        stableKey: stableKey,
                        floor: observedFloor,
                        author: finalAuthor,
                        timestamp: meta.timestamp,
                        blocks: blocks
                    )
                )
            }
        }

        return ParsedNodeSeekPost(
            opAuthor: opAuthor,
            opTimestamp: opTimestamp,
            bodyBlocks: bodyBlocks,
            comments: comments,
            loadedPage: page,
            totalPages: totalPages,
            wasTruncated: wasTruncated
        )
    }

    /// Extracts total page count strictly from `.nsk-pager` navigation blocks (never from links inside user prose).
    private static func extractTotalPagesFromPagers(in html: String, postId: Int, currentPage: Int) -> Int {
        var maxPage = max(1, currentPage)
        let pagerRegex = try? NSRegularExpression(
            pattern: #"<div\b[^>]*class="[^"]*nsk-pager[^"]*"[^>]*>[\s\S]{0,4000}?</div>\s*</div>"#,
            options: [.caseInsensitive]
        )
        let linkRegex = try? NSRegularExpression(
            pattern: #"href=["']/post-\#(postId)-([0-9]+)["']"#,
            options: [.caseInsensitive]
        )
        guard let pagerRegex, let linkRegex else { return maxPage }

        let ns = html as NSString
        let pagers = pagerRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        for pager in pagers.prefix(4) {
            let chunk = ns.substring(with: pager.range)
            let cns = chunk as NSString
            let links = linkRegex.matches(in: chunk, range: NSRange(location: 0, length: cns.length))
            for m in links where m.numberOfRanges >= 2 {
                if let p = Int(cns.substring(with: m.range(at: 1))), p > maxPage {
                    maxPage = p
                }
            }
        }
        return maxPage
    }

    private static func extractMetaBeforeArticle(
        in html: String,
        articleRange: Range<String.Index>,
        isFirstOnPageOne: Bool,
        opName: String?,
        opUserId: Int?
    ) -> ParsedMetaBlock {
        let maxStart = html.index(articleRange.lowerBound, offsetBy: -2000, limitedBy: html.startIndex) ?? html.startIndex
        let candidateSlice = html[maxStart ..< articleRange.lowerBound]

        // Bound to the nearest `content-item` container when available so comment-id and meta stay paired
        let containerSlice: String
        if let itemRange = candidateSlice.range(of: "content-item", options: .backwards) {
            let backStart = candidateSlice.index(itemRange.lowerBound, offsetBy: -120, limitedBy: candidateSlice.startIndex)
                ?? candidateSlice.startIndex
            containerSlice = String(candidateSlice[backStart...])
        } else {
            containerSlice = String(candidateSlice)
        }

        let commentId = lastMatch(pattern: #"data-comment-id=["']([0-9]+)["']"#, in: containerSlice)

        let metaSlice: String
        if let metaMarker = containerSlice.range(of: "nsk-content-meta-info", options: .backwards) {
            metaSlice = String(containerSlice[metaMarker.lowerBound...])
        } else {
            metaSlice = containerSlice
        }

        let uidString = lastMatch(pattern: #"href=["']/space/([0-9]+)["']"#, in: metaSlice)
        let userId = uidString.flatMap(Int.init)

        // Never fall back a commenter's missing name to `opName` (prevents false `楼主` attribution)
        let rawName = lastMatch(pattern: #"class="[^"]*author-name[^"]*"[^>]*>([^<]+)<"#, in: metaSlice)
            ?? lastMatch(pattern: #"class="[^"]*avatar-normal[^"]*"[^>]*alt="([^"]+)""#, in: metaSlice)
            ?? (isFirstOnPageOne ? opName : nil)
            ?? ""
        let authorName = decodeHTMLEntities(rawName).trimmingCharacters(in: .whitespacesAndNewlines)

        // Avatar URL restricted strictly to trusted NodeSeek HTTPS origin
        let avatarTag = lastMatch(pattern: #"(<img\b[^>]*class="[^"]*avatar[^"]*"[^>]*>)"#, in: metaSlice)
        let rawAvatarSrc = avatarTag.flatMap { tag in
            firstMatch(pattern: #"data-src=["']([^"']+)["']"#, in: tag)
                ?? firstMatch(pattern: #"src=["']([^"']+)["']"#, in: tag)
        }
        var avatarURL = resolveSafeHTTPSURL(rawAvatarSrc, restrictToNodeSeek: true)
        if avatarURL == nil, let userId {
            avatarURL = URL(string: "https://www.nodeseek.com/avatar/\(userId).png")
        }

        let floorStr = lastMatch(pattern: #"class="[^"]*floor-link[^"]*"[^>]*>#?([0-9]+)<"#, in: metaSlice)
        let floor = floorStr.flatMap(Int.init) ?? (isFirstOnPageOne ? 0 : nil)

        let hasIsPosterClass = metaSlice.contains("is-poster")
        let isOP = hasIsPosterClass
            || floor == 0
            || (opUserId != nil && userId != nil && userId == opUserId)

        var roleTag: String?
        if let rawRole = firstMatch(
            pattern: #"class="[^"]*role-tag[^"]*"[^>]*>(?:<!---->)?(?:<span[^>]*>)?([^<]{1,20})(?:</span>)?</span>"#,
            in: metaSlice
        ) {
            let cleaned = decodeHTMLEntities(rawRole).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty && cleaned != "楼主" {
                roleTag = cleaned
            }
        }

        let isoDate = lastMatch(pattern: #"<time\b[^>]*datetime=["']([^"']+)["'][^>]*>"#, in: metaSlice)
        let titleDate = lastMatch(pattern: #"<time\b[^>]*title=["']([^"']+)["'][^>]*>"#, in: metaSlice)
        let innerDate = lastMatch(pattern: #"<time\b[^>]*>([^<]+)</time>"#, in: metaSlice)

        let formattedTime: String?
        if let isoDate, NodeSeekerDateParser.parse(isoDate) != nil {
            formattedTime = NodeSeekerDateParser.nodedailyTimeString(from: isoDate)
        } else if let titleDate, !titleDate.isEmpty {
            formattedTime = decodeHTMLEntities(titleDate).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let innerDate, !innerDate.isEmpty {
            formattedTime = decodeHTMLEntities(innerDate).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            formattedTime = nil
        }

        return ParsedMetaBlock(
            commentId: commentId,
            author: ParsedPostAuthor(
                name: authorName,
                userId: userId,
                avatarURL: avatarURL,
                isOP: isOP,
                roleTag: roleTag
            ),
            floor: floor,
            timestamp: formattedTime
        )
    }

    private static func extractPostContentArticles(from html: String, limit: Int) -> [ExtractedArticle] {
        guard limit > 0 else { return [] }
        let openRegex = try? NSRegularExpression(
            pattern: #"<article\b[^>]*class="[^"]*post-content[^"]*"[^>]*>"#,
            options: [.caseInsensitive]
        )
        let tagRegex = try? NSRegularExpression(
            pattern: #"</?article\b[^>]*>"#,
            options: [.caseInsensitive]
        )
        guard let openRegex, let tagRegex else { return [] }

        let ns = html as NSString
        var results: [ExtractedArticle] = []
        var searchLocation = 0

        while results.count < limit && searchLocation < ns.length {
            if Task.isCancelled { return [] }
            let searchRange = NSRange(location: searchLocation, length: ns.length - searchLocation)
            guard let openMatch = openRegex.firstMatch(in: html, range: searchRange) else {
                break
            }

            let contentStart = openMatch.range.location + openMatch.range.length
            var depth = 1
            var scanLocation = contentStart
            var contentEnd: Int?

            while depth > 0 && scanLocation < ns.length {
                let tailRange = NSRange(location: scanLocation, length: ns.length - scanLocation)
                guard let tagMatch = tagRegex.firstMatch(in: html, range: tailRange) else {
                    break
                }
                let tagText = ns.substring(with: tagMatch.range).lowercased()
                if tagText.hasPrefix("</") {
                    depth -= 1
                    if depth == 0 {
                        contentEnd = tagMatch.range.location
                        searchLocation = tagMatch.range.location + tagMatch.range.length
                    } else {
                        scanLocation = tagMatch.range.location + tagMatch.range.length
                    }
                } else {
                    depth += 1
                    scanLocation = tagMatch.range.location + tagMatch.range.length
                }
            }

            guard let endLoc = contentEnd,
                  let swiftRange = Range(NSRange(location: openMatch.range.location, length: endLoc - openMatch.range.location), in: html)
            else {
                break
            }

            let inner = ns.substring(with: NSRange(location: contentStart, length: max(0, endLoc - contentStart)))
            results.append(ExtractedArticle(range: swiftRange, innerHTML: inner))
        }

        return results
    }

    // MARK: - Rich Block HTML Parser

    private static func parseFragmentToBlocks(_ fragment: String) -> [PostContentBlock] {
        var blocks: [PostContentBlock] = []
        var nextId = 0
        var sawSticker = false

        let cleaned = replacing(pattern: #"<(script|style)\b[^>]*>[\s\S]*?</\1>"#, in: fragment, with: "")

        let blockPattern = #"(<pre\b[^>]*>[\s\S]*?</pre>|<blockquote\b[^>]*>[\s\S]*?</blockquote>|<h([1-4])\b[^>]*>[\s\S]*?</h\2>|<(ul|ol)\b[^>]*>[\s\S]*?</\3>|<img\b[^>]*>)"#
        guard let regex = try? NSRegularExpression(pattern: blockPattern, options: [.caseInsensitive]) else {
            appendParagraphs(from: cleaned, into: &blocks, nextId: &nextId)
            return blocks
        }

        let ns = cleaned as NSString
        let matches = regex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
        var cursor = 0

        for m in matches {
            if m.range.location > cursor {
                let slice = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                appendParagraphs(from: slice, into: &blocks, nextId: &nextId)
            }

            let token = ns.substring(with: m.range)
            let lowerToken = token.lowercased()

            if lowerToken.hasPrefix("<pre") {
                let codeRaw = replacing(pattern: #"<[^>]+>"#, in: token, with: "")
                let code = decodeHTMLEntities(codeRaw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !code.isEmpty {
                    blocks.append(.code(id: nextId, code: code))
                    nextId += 1
                }
            } else if lowerToken.hasPrefix("<blockquote") {
                let quoteText = cleanPlainText(token)
                if !quoteText.isEmpty {
                    blocks.append(.quote(id: nextId, text: quoteText))
                    nextId += 1
                }
            } else if lowerToken.hasPrefix("<h") {
                let levelChar = lowerToken.dropFirst(2).first.flatMap { Int(String($0)) } ?? 2
                let headingText = cleanPlainText(token)
                if !headingText.isEmpty {
                    blocks.append(.heading(id: nextId, level: levelChar, text: headingText))
                    nextId += 1
                }
            } else if lowerToken.hasPrefix("<ul") || lowerToken.hasPrefix("<ol") {
                let ordered = lowerToken.hasPrefix("<ol")
                let items = extractListItems(from: token)
                if !items.isEmpty {
                    blocks.append(.list(id: nextId, items: items, ordered: ordered))
                    nextId += 1
                }
            } else if lowerToken.hasPrefix("<img") {
                if isStickerOrAvatarImageTag(token) {
                    sawSticker = true
                } else if let imageURL = extractContentImageURL(from: token) {
                    blocks.append(.image(id: nextId, url: imageURL))
                    nextId += 1
                }
            }

            cursor = m.range.location + m.range.length
        }

        if cursor < ns.length {
            let tail = ns.substring(from: cursor)
            appendParagraphs(from: tail, into: &blocks, nextId: &nextId)
        }

        // Preserve sticker-only replies instead of dropping the entire floor
        if blocks.isEmpty && sawSticker {
            blocks.append(.paragraph(id: nextId, attributed: AttributedString("[表情]"), plainText: "[表情]", links: []))
        }

        return blocks
    }

    /// Matches strictly known NodeSeek sticker class token or static sticker/avatar asset paths.
    private static func isStickerOrAvatarImageTag(_ imgTag: String) -> Bool {
        if let classAttr = firstMatch(pattern: #"class=["']([^"']+)["']"#, in: imgTag) {
            let tokens = classAttr.lowercased().split(whereSeparator: \.isWhitespace)
            if tokens.contains("sticker") || tokens.contains("avatar-normal") || tokens.contains("avatar") {
                return true
            }
        }
        let rawSrc = (firstMatch(pattern: #"data-src=["']([^"']+)["']"#, in: imgTag)
            ?? firstMatch(pattern: #"src=["']([^"']+)["']"#, in: imgTag)
            ?? "").lowercased()
        if rawSrc.contains("/static/image/sticker/") || rawSrc.hasPrefix("/avatar/") || rawSrc.contains("://www.nodeseek.com/avatar/") {
            return true
        }
        return false
    }

    private static func extractContentImageURL(from imgTag: String) -> URL? {
        let rawSrc = firstMatch(pattern: #"data-src=["']([^"']+)["']"#, in: imgTag)
            ?? firstMatch(pattern: #"src=["']([^"']+)["']"#, in: imgTag)
        return resolveSafeHTTPSURL(rawSrc, restrictToNodeSeek: false)
    }

    private static func extractListItems(from listHTML: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"<li\b[^>]*>([\s\S]*?)</li>"#, options: [.caseInsensitive]) else {
            return []
        }
        let ns = listHTML as NSString
        return regex.matches(in: listHTML, range: NSRange(location: 0, length: ns.length))
            .prefix(40)
            .compactMap { m -> String? in
                guard m.numberOfRanges >= 2 else { return nil }
                let text = cleanPlainText(ns.substring(with: m.range(at: 1)))
                return text.isEmpty ? nil : text
            }
    }

    private static func appendParagraphs(
        from rawHTML: String,
        into blocks: inout [PostContentBlock],
        nextId: inout Int
    ) {
        let normalized = replacing(pattern: #"</p>\s*<p\b[^>]*>"#, in: rawHTML, with: "\n\n")
        let plain = cleanPlainText(normalized)
        guard !plain.isEmpty else { return }

        let links = extractLinks(from: rawHTML)
        let attributed = buildDirectAttributedString(from: normalized)
        blocks.append(.paragraph(id: nextId, attributed: attributed, plainText: plain, links: links))
        nextId += 1
    }

    /// Directly constructs `AttributedString` runs from inline HTML tags (never re-parsing prose through Markdown),
    /// ensuring `.link` is assigned ONLY to validated `<a href="...">` anchors.
    private static func buildDirectAttributedString(from html: String) -> AttributedString {
        guard let tagRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#) else {
            return AttributedString(cleanPlainText(html))
        }

        let ns = html as NSString
        let matches = tagRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))

        var result = AttributedString()
        var boldDepth = 0
        var italicDepth = 0
        var codeDepth = 0
        var strikeDepth = 0
        var linkStack: [URL?] = []
        var cursor = 0
        var consecutiveNewlines = 2 // trims leading newlines

        func appendTextRun(_ rawSlice: String) {
            let decoded = decodeHTMLEntities(rawSlice)
            guard !decoded.isEmpty else { return }

            // Normalize internal whitespace while keeping single spaces around inline tags
            var normalized = ""
            normalized.reserveCapacity(decoded.count)
            var lastWasSpace = false
            for ch in decoded {
                if ch == "\n" || ch == "\r" {
                    continue
                }
                if ch == " " || ch == "\t" {
                    if !lastWasSpace {
                        normalized.append(" ")
                        lastWasSpace = true
                    }
                } else {
                    normalized.append(ch)
                    lastWasSpace = false
                }
            }
            if consecutiveNewlines > 0 {
                normalized = String(normalized.drop(while: { $0 == " " }))
            }
            guard !normalized.isEmpty else { return }
            consecutiveNewlines = 0

            var run = AttributedString(normalized)
            var intents: InlinePresentationIntent = []
            if boldDepth > 0 { intents.insert(.stronglyEmphasized) }
            if italicDepth > 0 { intents.insert(.emphasized) }
            if codeDepth > 0 { intents.insert(.code) }
            if strikeDepth > 0 { intents.insert(.strikethrough) }
            if !intents.isEmpty {
                run.inlinePresentationIntent = intents
            }
            if let activeLink = linkStack.last.flatMap({ $0 }) {
                run.link = activeLink
            }
            result.append(run)
        }

        func appendNewlines(_ count: Int) {
            let needed = max(0, count - consecutiveNewlines)
            guard needed > 0, !result.characters.isEmpty else { return }
            result.append(AttributedString(String(repeating: "\n", count: needed)))
            consecutiveNewlines += needed
        }

        for m in matches {
            if m.range.location > cursor {
                let textSlice = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                appendTextRun(textSlice)
            }

            let tag = ns.substring(with: m.range)
            let lower = tag.lowercased()

            if lower.hasPrefix("<br") {
                appendNewlines(1)
            } else if lower.hasPrefix("</p") || lower.hasPrefix("</div") {
                appendNewlines(2)
            } else if lower.hasPrefix("<strong") || lower == "<b>" || lower.hasPrefix("<b ") {
                boldDepth += 1
            } else if lower.hasPrefix("</strong") || lower.hasPrefix("</b") {
                boldDepth = max(0, boldDepth - 1)
            } else if lower.hasPrefix("<em") || lower == "<i>" || lower.hasPrefix("<i ") {
                italicDepth += 1
            } else if lower.hasPrefix("</em") || lower.hasPrefix("</i") {
                italicDepth = max(0, italicDepth - 1)
            } else if lower.hasPrefix("<code") {
                codeDepth += 1
            } else if lower.hasPrefix("</code") {
                codeDepth = max(0, codeDepth - 1)
            } else if lower.hasPrefix("<del") || lower == "<s>" || lower.hasPrefix("<s ") {
                strikeDepth += 1
            } else if lower.hasPrefix("</del") || lower.hasPrefix("</s") {
                strikeDepth = max(0, strikeDepth - 1)
            } else if lower.hasPrefix("<a ") || lower == "<a>" {
                let rawHref = firstMatch(pattern: #"href=["']([^"']+)["']"#, in: tag)
                let safeURL = resolveSafeHTTPSURL(rawHref, restrictToNodeSeek: false)
                linkStack.append(safeURL)
            } else if lower.hasPrefix("</a") {
                if !linkStack.isEmpty { linkStack.removeLast() }
            }

            cursor = m.range.location + m.range.length
        }

        if cursor < ns.length {
            appendTextRun(ns.substring(from: cursor))
        }

        // Trim trailing whitespace/newlines cleanly
        while let lastChar = result.characters.last, lastChar == "\n" || lastChar == " " {
            let idx = result.characters.index(before: result.endIndex)
            result.removeSubrange(idx ..< result.endIndex)
        }

        return result
    }

    private static func extractLinks(from html: String) -> [PostInlineLink] {
        let pattern = #"<a\b[^>]*href=["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let ns = html as NSString
        let results = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        var links: [PostInlineLink] = []
        for (idx, m) in results.prefix(15).enumerated() where m.numberOfRanges >= 3 {
            let rawHref = ns.substring(with: m.range(at: 1))
            guard let url = resolveSafeHTTPSURL(rawHref, restrictToNodeSeek: false),
                  seen.insert(url.absoluteString).inserted
            else { continue }
            let rawLabel = replacing(pattern: #"<[^>]+>"#, in: ns.substring(with: m.range(at: 2)), with: "")
            let label = decodeHTMLEntities(rawLabel).trimmingCharacters(in: .whitespacesAndNewlines)
            links.append(PostInlineLink(id: idx, label: label.isEmpty ? url.absoluteString : label, url: url))
        }
        return links
    }

    private static func cleanPlainText(_ html: String) -> String {
        var s = html
        s = replacing(pattern: #"<br\s*/?>"#, in: s, with: "\n")
        s = replacing(pattern: #"</(p|div|li|h[1-6]|blockquote|tr)>"#, in: s, with: "\n")
        s = replacing(pattern: #"<li\b[^>]*>"#, in: s, with: "• ")
        s = replacing(pattern: #"<[^>]+>"#, in: s, with: "")
        s = decodeHTMLEntities(s)
        let lines = s
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var compacted: [String] = []
        var lastEmpty = true
        for line in lines {
            if line.isEmpty {
                if !lastEmpty {
                    compacted.append("")
                    lastEmpty = true
                }
            } else {
                compacted.append(line)
                lastEmpty = false
            }
        }
        while compacted.last?.isEmpty == true { compacted.removeLast() }
        return compacted.joined(separator: "\n")
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        let named = input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")

        guard named.contains("&#"),
              let regex = try? NSRegularExpression(pattern: #"&#(x[0-9a-fA-F]+|[0-9]+);"#)
        else {
            return named
        }

        let ns = named as NSString
        let hits = regex.matches(in: named, range: NSRange(location: 0, length: ns.length))
        guard !hits.isEmpty else { return named }

        var output = String()
        output.reserveCapacity(named.count)
        var cursor = 0
        for m in hits where m.numberOfRanges >= 2 {
            if m.range.location > cursor {
                output.append(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            }
            let token = ns.substring(with: m.range(at: 1))
            let scalarVal: UInt32? = token.lowercased().hasPrefix("x")
                ? UInt32(token.dropFirst(), radix: 16)
                : UInt32(token, radix: 10)
            if let val = scalarVal, let scalar = UnicodeScalar(val) {
                output.append(String(scalar))
            } else {
                output.append(ns.substring(with: m.range))
            }
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length {
            output.append(ns.substring(from: cursor))
        }
        return output
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2
        else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func lastMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = text as NSString
        guard let m = regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).last,
              m.numberOfRanges >= 2
        else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func replacing(pattern: String, in text: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return text
        }
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: replacement)
    }
}
