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
    case image(id: Int, url: URL, autoLoad: Bool)

    var id: Int {
        switch self {
        case let .heading(id, _, _): return id
        case let .paragraph(id, _, _, _): return id
        case let .quote(id, _): return id
        case let .list(id, _, _): return id
        case let .code(id, _): return id
        case let .image(id, _, _): return id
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

// MARK: - NodeSeek HTML Redirect Delegate

private final class NodeSeekHTMLRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let nextURL = request.url,
              PublicNetworkGuard.isAllowedURL(nextURL, restrictToNodeSeek: true)
        else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

// MARK: - NodeSeek HTML Fetcher & Editorial Parser

enum PostHTMLFetcher {
    private static let baseOrigin = URL(string: "https://www.nodeseek.com")!
    private static let maxResponseBytes = 1_572_864 // 1.5 MB cap
    private static let maxCommentsPerPage = 50
    private static let redirectDelegate = NodeSeekHTMLRedirectDelegate()

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 20
        cfg.httpShouldSetCookies = true
        return URLSession(configuration: cfg, delegate: redirectDelegate, delegateQueue: nil)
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

            if let finalURL = http.url,
               !PublicNetworkGuard.isAllowedURL(finalURL, restrictToNodeSeek: true) {
                return .failed("原帖链接被重定向至非 NodeSeek 域名")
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

            let html = String(decoding: buffer, as: UTF8.self)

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
        let isClosed: Bool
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
        let allArticles = extractBalancedTagBlocks(
            in: html,
            tagName: "article",
            requiredClassToken: "post-content",
            limit: 500,
            includeUnclosedTail: true
        )
        let articles = Array(allArticles.lazy.filter(\.isClosed).prefix(1 + maxCommentsPerPage))
        guard !articles.isEmpty else { return nil }

        var allArticleRanges = allArticles.map(\.range)
        if allArticles.count >= 500, let lastEnd = allArticles.last?.range.upperBound {
            allArticleRanges.append(lastEnd ..< html.endIndex)
        }

        let totalPages = extractTotalPagesFromPagers(
            in: html,
            postId: postId,
            currentPage: page,
            excludingRanges: allArticleRanges
        )

        var opAuthor: ParsedPostAuthor?
        var opTimestamp: String?
        var bodyBlocks: [PostContentBlock] = []
        var comments: [ParsedPostComment] = []
        var autoImageBudget = (page == 1) ? 8 : 4

        var resolvedOPName = knownOPName?.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedOPUserId = knownOPUserId
        var previousArticleEnd = html.startIndex

        for (index, article) in articles.enumerated() {
            if Task.isCancelled { return nil }

            let meta = extractMetaBeforeArticle(
                in: html,
                searchStart: previousArticleEnd,
                articleRange: article.range,
                isFirstOnPageOne: page == 1 && index == 0,
                opName: resolvedOPName,
                opUserId: resolvedOPUserId
            )
            previousArticleEnd = article.range.upperBound

            let isOPArticle = (page == 1 && index == 0 && opAuthor == nil)
            let blocks = parseFragmentToBlocks(article.innerHTML, autoImageBudget: &autoImageBudget)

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

                // Strict OP attribution: UID takes precedence whenever both UIDs exist
                let authorIsOP: Bool
                if let cUid = meta.author.userId, let oUid = resolvedOPUserId {
                    authorIsOP = (cUid == oUid)
                } else if meta.author.isOP {
                    authorIsOP = true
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

    /// Extracts total page count using quote-aware tag scanning strictly inside `.nsk-pager` blocks outside article bodies and HTML comments.
    private static func extractTotalPagesFromPagers(
        in html: String,
        postId: Int,
        currentPage: Int,
        excludingRanges: [Range<String.Index>]
    ) -> Int {
        var maxPage = max(1, currentPage)
        let outsideHTML = stripRanges(from: html, ranges: excludingRanges)
        let pagers = extractBalancedTagBlocks(
            in: outsideHTML,
            tagName: "div",
            requiredClassToken: "nsk-pager",
            limit: 4
        )
        guard !pagers.isEmpty,
              let pagePathRegex = try? NSRegularExpression(pattern: #"^/post-\#(postId)-([0-9]+)(?:[/?#]|$)"#, options: [.caseInsensitive])
        else { return maxPage }

        for pager in pagers {
            let chunk = pager.innerHTML
            var cursor = chunk.startIndex
            while let tag = nextHTMLTag(in: chunk, from: cursor) {
                cursor = tag.range.upperBound
                guard tag.kind == .opening && tag.name == "a" else { continue }
                let openTag = String(chunk[tag.range])
                guard let href = extractAttribute("href", from: openTag) else { continue }
                let hns = href as NSString
                if let pm = pagePathRegex.firstMatch(in: href, range: NSRange(location: 0, length: hns.length)),
                   pm.numberOfRanges >= 2,
                   let p = Int(hns.substring(with: pm.range(at: 1))),
                   p > maxPage {
                    maxPage = p
                }
            }
        }
        return maxPage
    }

    private static func stripRanges(from html: String, ranges: [Range<String.Index>]) -> String {
        var result = ""
        result.reserveCapacity(html.count)
        var cursor = html.startIndex
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if range.lowerBound > cursor {
                result.append(contentsOf: html[cursor ..< range.lowerBound])
            }
            if range.upperBound > cursor {
                cursor = range.upperBound
            }
        }
        if cursor < html.endIndex {
            result.append(contentsOf: html[cursor...])
        }
        return result
    }

    private static func extractMetaBeforeArticle(
        in html: String,
        searchStart: String.Index,
        articleRange: Range<String.Index>,
        isFirstOnPageOne: Bool,
        opName: String?,
        opUserId: Int?
    ) -> ParsedMetaBlock {
        let gapStart = min(searchStart, articleRange.lowerBound)
        let gapString = String(html[gapStart ..< articleRange.lowerBound])
        let windowFloor = gapString.index(gapString.endIndex, offsetBy: -2000, limitedBy: gapString.startIndex)
            ?? gapString.startIndex

        // Scan token-aligned tags from `gapStart` so container/meta boundaries never land inside attributes or comments
        var lastContentItemStart: String.Index?
        var firstAlignedWindowStart: String.Index?
        var cursor = gapString.startIndex
        while let tag = nextHTMLTag(in: gapString, from: cursor) {
            cursor = tag.range.upperBound
            if firstAlignedWindowStart == nil && tag.range.lowerBound >= windowFloor {
                firstAlignedWindowStart = tag.range.lowerBound
            }
            if tag.kind == .opening && hasClassToken("content-item", in: String(gapString[tag.range])) {
                lastContentItemStart = tag.range.lowerBound
            }
        }

        let containerStart = lastContentItemStart ?? firstAlignedWindowStart ?? gapString.startIndex
        let containerSlice = String(gapString[containerStart...])

        let commentId = lastTagAttributeValue(
            tagName: nil,
            attribute: "data-comment-id",
            in: containerSlice
        ).flatMap { val in
            (!val.isEmpty && val.allSatisfy(\.isNumber)) ? val : nil
        }

        let metaStart = lastTagStart(withClassToken: "nsk-content-meta-info", in: containerSlice)
            ?? containerSlice.startIndex
        let metaSlice = String(containerSlice[metaStart...])

        let metaIndex = tokenizeWithTextIndex(in: metaSlice)

        let userId = lastSpaceUserId(in: metaSlice, index: metaIndex)

        // Never fall back a commenter's missing name to `opName` (prevents false `楼主` attribution)
        let rawName = lastElementText(withClassToken: "author-name", in: metaSlice, index: metaIndex)
            ?? lastTagAttributeValue(tagName: "img", requiredClassToken: "avatar-normal", attribute: "alt", in: metaSlice, tokens: metaIndex.tokens)
            ?? (isFirstOnPageOne ? opName : nil)
            ?? ""
        let authorName = decodeHTMLEntities(rawName).trimmingCharacters(in: .whitespacesAndNewlines)

        // Avatar URL restricted strictly to trusted NodeSeek HTTPS origin
        let avatarTag = lastMatchingTag(tagName: "img", requiredClassToken: "avatar", in: metaSlice, tokens: metaIndex.tokens)
        let rawAvatarSrc = avatarTag.flatMap { tag in
            extractAttribute("data-src", from: tag)
                ?? extractAttribute("src", from: tag)
        }
        var avatarURL = resolveSafeHTTPSURL(rawAvatarSrc, restrictToNodeSeek: true)
        if avatarURL == nil, let userId {
            avatarURL = URL(string: "https://www.nodeseek.com/avatar/\(userId).png")
        }

        let floorStr = lastElementText(withClassToken: "floor-link", in: metaSlice, index: metaIndex)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let floor = floorStr.flatMap { str in
            (!str.isEmpty && str.allSatisfy(\.isNumber)) ? Int(str) : nil
        } ?? (isFirstOnPageOne ? 0 : nil)

        let hasIsPosterClass = hasClassTokenInAnyTag("is-poster", in: metaSlice, tokens: metaIndex.tokens)
        let isOP: Bool
        if let opUserId, let userId {
            isOP = (userId == opUserId)
        } else {
            isOP = hasIsPosterClass || floor == 0
        }

        var roleTag: String?
        if let rawRole = firstRoleTagText(in: metaSlice, index: metaIndex) {
            let cleaned = decodeHTMLEntities(rawRole).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty && cleaned != "楼主" {
                roleTag = cleaned
            }
        }

        let timeInfo = lastTimeTagAndText(in: metaSlice, index: metaIndex)
        let isoDate = timeInfo.flatMap { extractAttribute("datetime", from: $0.tag) }
        let titleDate = timeInfo.flatMap { extractAttribute("title", from: $0.tag) }
        let innerDate = timeInfo?.innerText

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

    private static func extractBalancedTagBlocks(
        in html: String,
        tagName: String,
        requiredClassToken: String,
        limit: Int,
        includeUnclosedTail: Bool = false
    ) -> [ExtractedArticle] {
        guard limit > 0 else { return [] }
        let targetName = tagName.lowercased()
        var results: [ExtractedArticle] = []
        var cursor = html.startIndex

        while results.count < limit, let tag = nextHTMLTag(in: html, from: cursor) {
            if Task.isCancelled { return [] }
            guard tag.kind == .opening && tag.name == targetName else {
                cursor = tag.range.upperBound
                continue
            }

            let openTag = String(html[tag.range])
            guard hasClassToken(requiredClassToken, in: openTag) else {
                cursor = tag.range.upperBound
                continue
            }

            if let close = findMatchingCloseTag(in: html, tagName: targetName, from: tag.range.upperBound) {
                let inner = String(html[tag.range.upperBound ..< close.innerEnd])
                results.append(
                    ExtractedArticle(
                        range: tag.range.lowerBound ..< close.afterClose,
                        innerHTML: inner,
                        isClosed: true
                    )
                )
                cursor = close.afterClose
            } else {
                if includeUnclosedTail {
                    results.append(
                        ExtractedArticle(
                            range: tag.range.lowerBound ..< html.endIndex,
                            innerHTML: "",
                            isClosed: false
                        )
                    )
                }
                break
            }
        }

        return results
    }

    // MARK: - Quote-Aware Linear HTML Tag Tokenizer

    private enum HTMLTagKind {
        case opening
        case closing
        case comment
        case rawOrInert
    }

    private struct HTMLTagToken {
        let range: Range<String.Index>
        let name: String
        let kind: HTMLTagKind
    }

    private static let rawTextTagNames: Set<String> = [
        "script", "style", "textarea", "title", "iframe", "noembed", "noframes", "xmp"
    ]

    /// Scans forward from `start` for the next HTML tag, comment, raw-text/RCDATA element, or inert `<template>` subtree.
    private static func nextHTMLTag(in html: String, from start: String.Index) -> HTMLTagToken? {
        guard let tag = scanSingleHTMLTag(in: html, from: start) else { return nil }
        if tag.kind == .opening && tag.name == "template" {
            var depth = 1
            var cursor = tag.range.upperBound
            var templateEnd = html.endIndex
            while let inner = scanSingleHTMLTag(in: html, from: cursor) {
                cursor = inner.range.upperBound
                if inner.name == "template" {
                    if inner.kind == .closing {
                        depth -= 1
                        if depth == 0 {
                            templateEnd = inner.range.upperBound
                            break
                        }
                    } else if inner.kind == .opening {
                        depth += 1
                    }
                }
            }
            return HTMLTagToken(range: tag.range.lowerBound ..< templateEnd, name: "template", kind: .rawOrInert)
        }
        return tag
    }

    /// Scans forward from `start` for the next single HTML tag, comment, or raw-text/RCDATA element
    /// (`<script>`, `<style>`, `<textarea>`, `<title>`, `<iframe>`, `<noembed>`, `<noframes>`, `<xmp>`),
    /// respecting quotes and complete tag names.
    private static func scanSingleHTMLTag(in html: String, from start: String.Index) -> HTMLTagToken? {
        let end = html.endIndex
        var idx = start

        while idx < end {
            guard let ltIdx = html[idx...].firstIndex(of: "<") else {
                return nil
            }
            let afterLt = html.index(after: ltIdx)
            guard afterLt < end else { return nil }

            if html[ltIdx...].hasPrefix("<!--") {
                let commentSearchStart = html.index(ltIdx, offsetBy: 4, limitedBy: end) ?? end
                if let closeRange = html[commentSearchStart...].range(of: "-->") {
                    return HTMLTagToken(range: ltIdx ..< closeRange.upperBound, name: "!--", kind: .comment)
                }
                return HTMLTagToken(range: ltIdx ..< end, name: "!--", kind: .comment)
            }

            let firstChar = html[afterLt]
            let isClosing: Bool
            let nameStart: String.Index
            if firstChar == "/" {
                isClosing = true
                nameStart = html.index(after: afterLt)
            } else if firstChar.isASCII && firstChar.isLetter {
                isClosing = false
                nameStart = afterLt
            } else {
                idx = afterLt
                continue
            }

            guard nameStart < end, html[nameStart].isASCII, html[nameStart].isLetter else {
                idx = afterLt
                continue
            }

            var nameEnd = nameStart
            while nameEnd < end {
                let c = html[nameEnd]
                if c.isWhitespace || c == "/" || c == ">" {
                    break
                }
                nameEnd = html.index(after: nameEnd)
            }
            let tagName = String(html[nameStart ..< nameEnd]).lowercased()

            var scan = nameEnd
            var activeQuote: Character?
            var foundEnd: String.Index?
            while scan < end {
                let c = html[scan]
                if let q = activeQuote {
                    if c == q {
                        activeQuote = nil
                    }
                } else if c == "\"" || c == "'" {
                    activeQuote = c
                } else if c == ">" {
                    foundEnd = html.index(after: scan)
                    break
                }
                scan = html.index(after: scan)
            }

            guard let tagUpperBound = foundEnd else {
                // Unclosed tag or unclosed quote reaching EOF: never re-scan inside its attributes
                return nil
            }

            if !isClosing && rawTextTagNames.contains(tagName) {
                let rawEnd = findRawTextCloseEnd(in: html, tagName: tagName, from: tagUpperBound)
                return HTMLTagToken(range: ltIdx ..< rawEnd, name: tagName, kind: .rawOrInert)
            }

            return HTMLTagToken(
                range: ltIdx ..< tagUpperBound,
                name: tagName,
                kind: isClosing ? .closing : .opening
            )
        }
        return nil
    }

    /// Scans raw text inside raw-text/RCDATA elements through the matching closing tag.
    private static func findRawTextCloseEnd(
        in html: String,
        tagName: String,
        from contentStart: String.Index
    ) -> String.Index {
        let end = html.endIndex
        var search = contentStart
        while search < end,
              let closeStart = html[search...].range(of: "</\(tagName)", options: [.caseInsensitive]) {
            let afterName = closeStart.upperBound
            if afterName < end {
                let boundary = html[afterName]
                if boundary == ">" {
                    return html.index(after: afterName)
                }
                if boundary.isWhitespace || boundary == "/" {
                    if let gt = html[afterName...].firstIndex(of: ">") {
                        return html.index(after: gt)
                    }
                    return end
                }
            }
            search = afterName
        }
        return end
    }

    /// Tokenizes an HTML fragment and pairs opening/closing element tags in a single linear O(N) pass.
    private static func tokenizeAndPairTags(
        in html: String
    ) -> (tokens: [HTMLTagToken], closeIndexByOpenIndex: [Int: Int]) {
        var tokens: [HTMLTagToken] = []
        var openStacks: [String: [Int]] = [:]
        var closeIndexByOpenIndex: [Int: Int] = [:]
        var cursor = html.startIndex

        while let tag = nextHTMLTag(in: html, from: cursor) {
            if Task.isCancelled { return ([], [:]) }
            let idx = tokens.count
            tokens.append(tag)
            switch tag.kind {
            case .opening:
                openStacks[tag.name, default: []].append(idx)
            case .closing:
                if let openIdx = openStacks[tag.name]?.popLast() {
                    closeIndexByOpenIndex[openIdx] = idx
                }
            case .comment, .rawOrInert:
                break
            }
            cursor = tag.range.upperBound
        }

        return (tokens, closeIndexByOpenIndex)
    }

    private struct IndexedHTMLText {
        let tokens: [HTMLTagToken]
        let closeMap: [Int: Int]
        let visibleChars: [Character]
        let gapStartCharOffset: [Int]
        let nextNonWhitespacePos: [Int]
        let prevNonWhitespaceEnd: [Int]

        func trimmedLength(between openIndex: Int, and closeIndex: Int) -> Int {
            let start = gapStartCharOffset[openIndex + 1]
            let end = gapStartCharOffset[closeIndex + 1]
            let firstNW = nextNonWhitespacePos[start]
            let lastNWEnd = prevNonWhitespaceEnd[end]
            return firstNW < lastNWEnd ? (lastNWEnd - firstNW) : 0
        }

        func trimmedText(between openIndex: Int, and closeIndex: Int) -> String? {
            let start = gapStartCharOffset[openIndex + 1]
            let end = gapStartCharOffset[closeIndex + 1]
            let firstNW = nextNonWhitespacePos[start]
            let lastNWEnd = prevNonWhitespaceEnd[end]
            guard firstNW < lastNWEnd else { return nil }
            return String(visibleChars[firstNW ..< lastNWEnd])
        }

        func rawTextIfNonEmpty(between openIndex: Int, and closeIndex: Int) -> String? {
            let start = gapStartCharOffset[openIndex + 1]
            let end = gapStartCharOffset[closeIndex + 1]
            let firstNW = nextNonWhitespacePos[start]
            let lastNWEnd = prevNonWhitespaceEnd[end]
            guard firstNW < lastNWEnd else { return nil }
            return String(visibleChars[start ..< end])
        }

        func unclosedGapTextIfNonEmpty(after openIndex: Int) -> String? {
            let start = gapStartCharOffset[openIndex + 1]
            let end = gapStartCharOffset[openIndex + 2]
            let firstNW = nextNonWhitespacePos[start]
            let lastNWEnd = prevNonWhitespaceEnd[end]
            guard firstNW < lastNWEnd else { return nil }
            return String(visibleChars[start ..< end])
        }
    }

    /// Tokenizes `html`, pairs open/close elements, and precomputes O(1) visible-text range trim bounds.
    private static func tokenizeWithTextIndex(in html: String) -> IndexedHTMLText {
        var tokens: [HTMLTagToken] = []
        var openStacks: [String: [Int]] = [:]
        var closeMap: [Int: Int] = [:]
        var visibleChars: [Character] = []
        var gapStartCharOffset: [Int] = []
        var cursor = html.startIndex

        while let tag = nextHTMLTag(in: html, from: cursor) {
            if Task.isCancelled {
                return IndexedHTMLText(
                    tokens: [],
                    closeMap: [:],
                    visibleChars: [],
                    gapStartCharOffset: [0],
                    nextNonWhitespacePos: [0],
                    prevNonWhitespaceEnd: [0]
                )
            }
            gapStartCharOffset.append(visibleChars.count)
            if tag.range.lowerBound > cursor {
                visibleChars.append(contentsOf: html[cursor ..< tag.range.lowerBound])
            }
            let idx = tokens.count
            tokens.append(tag)
            switch tag.kind {
            case .opening:
                openStacks[tag.name, default: []].append(idx)
            case .closing:
                if let openIdx = openStacks[tag.name]?.popLast() {
                    closeMap[openIdx] = idx
                }
            case .comment, .rawOrInert:
                break
            }
            cursor = tag.range.upperBound
        }

        gapStartCharOffset.append(visibleChars.count)
        if cursor < html.endIndex {
            visibleChars.append(contentsOf: html[cursor ..< html.endIndex])
        }
        gapStartCharOffset.append(visibleChars.count)

        let totalChars = visibleChars.count
        var nextNonWhitespacePos = Array(repeating: totalChars, count: totalChars + 1)
        var i = totalChars
        while i > 0 {
            i -= 1
            let ch = visibleChars[i]
            nextNonWhitespacePos[i] = (ch.isWhitespace || ch.isNewline) ? nextNonWhitespacePos[i + 1] : i
        }

        var prevNonWhitespaceEnd = Array(repeating: 0, count: totalChars + 1)
        for j in 0 ..< totalChars {
            let ch = visibleChars[j]
            prevNonWhitespaceEnd[j + 1] = (ch.isWhitespace || ch.isNewline) ? prevNonWhitespaceEnd[j] : (j + 1)
        }

        return IndexedHTMLText(
            tokens: tokens,
            closeMap: closeMap,
            visibleChars: visibleChars,
            gapStartCharOffset: gapStartCharOffset,
            nextNonWhitespacePos: nextNonWhitespacePos,
            prevNonWhitespaceEnd: prevNonWhitespaceEnd
        )
    }

    /// Finds the matching closing tag for `tagName`, tracking nested same-name open/close tags.
    private static func findMatchingCloseTag(
        in html: String,
        tagName: String,
        from start: String.Index
    ) -> (innerEnd: String.Index, afterClose: String.Index)? {
        var depth = 1
        var cursor = start
        while let tag = nextHTMLTag(in: html, from: cursor) {
            if Task.isCancelled { return nil }
            cursor = tag.range.upperBound
            if tag.name == tagName {
                if tag.kind == .closing {
                    depth -= 1
                    if depth == 0 {
                        return (tag.range.lowerBound, tag.range.upperBound)
                    }
                } else if tag.kind == .opening {
                    depth += 1
                }
            }
        }
        return nil
    }

    // MARK: - Rich Block HTML Parser

    private static func parseFragmentToBlocks(_ fragment: String, autoImageBudget: inout Int) -> [PostContentBlock] {
        var blocks: [PostContentBlock] = []
        var nextId = 0
        var sawSticker = false

        let (tokens, closeMap) = tokenizeAndPairTags(in: fragment)
        var tokenIdx = 0
        var inlineStart = fragment.startIndex

        while tokenIdx < tokens.count {
            if Task.isCancelled { return blocks }
            let tag = tokens[tokenIdx]

            if tag.kind == .rawOrInert {
                if inlineStart < tag.range.lowerBound {
                    appendParagraphs(from: String(fragment[inlineStart ..< tag.range.lowerBound]), into: &blocks, nextId: &nextId)
                }
                inlineStart = tag.range.upperBound
                tokenIdx += 1
                continue
            }

            if tag.kind == .opening,
               tag.name == "pre"
                || tag.name == "blockquote"
                || tag.name == "h1"
                || tag.name == "h2"
                || tag.name == "h3"
                || tag.name == "h4"
                || tag.name == "ul"
                || tag.name == "ol" {
                guard let closeIdx = closeMap[tokenIdx] else {
                    tokenIdx += 1
                    continue
                }
                let closeTag = tokens[closeIdx]

                if inlineStart < tag.range.lowerBound {
                    appendParagraphs(from: String(fragment[inlineStart ..< tag.range.lowerBound]), into: &blocks, nextId: &nextId)
                }

                let inner = String(fragment[tag.range.upperBound ..< closeTag.range.lowerBound])
                switch tag.name {
                case "pre":
                    let code = decodeHTMLEntities(stripAllHTMLTags(inner)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !code.isEmpty {
                        blocks.append(.code(id: nextId, code: code))
                        nextId += 1
                    }
                case "blockquote":
                    let quoteText = cleanPlainText(inner)
                    if !quoteText.isEmpty {
                        blocks.append(.quote(id: nextId, text: quoteText))
                        nextId += 1
                    }
                case "h1", "h2", "h3", "h4":
                    let level = Int(String(tag.name.dropFirst())) ?? 2
                    let headingText = cleanPlainText(inner)
                    if !headingText.isEmpty {
                        blocks.append(.heading(id: nextId, level: level, text: headingText))
                        nextId += 1
                    }
                case "ul", "ol":
                    let items = extractListItems(from: inner)
                    if !items.isEmpty {
                        blocks.append(.list(id: nextId, items: items, ordered: tag.name == "ol"))
                        nextId += 1
                    }
                default:
                    break
                }

                inlineStart = closeTag.range.upperBound
                tokenIdx = closeIdx + 1
                continue
            }

            if tag.kind == .opening && tag.name == "img" {
                if inlineStart < tag.range.lowerBound {
                    appendParagraphs(from: String(fragment[inlineStart ..< tag.range.lowerBound]), into: &blocks, nextId: &nextId)
                }
                let imgTag = String(fragment[tag.range])
                if isStickerOrAvatarImageTag(imgTag) {
                    sawSticker = true
                } else if let imageURL = extractContentImageURL(from: imgTag) {
                    let isTrusted = PublicNetworkGuard.isAllowedURL(
                        imageURL,
                        restrictToNodeSeek: false,
                        requireTrustedAutoImageHost: true
                    )
                    let allowAuto: Bool
                    if isTrusted && autoImageBudget > 0 {
                        allowAuto = true
                        autoImageBudget -= 1
                    } else {
                        allowAuto = false
                    }
                    blocks.append(.image(id: nextId, url: imageURL, autoLoad: allowAuto))
                    nextId += 1
                }
                inlineStart = tag.range.upperBound
                tokenIdx += 1
                continue
            }

            tokenIdx += 1
        }

        if inlineStart < fragment.endIndex {
            appendParagraphs(from: String(fragment[inlineStart ..< fragment.endIndex]), into: &blocks, nextId: &nextId)
        }

        // Preserve sticker-only replies instead of dropping the entire floor
        if blocks.isEmpty && sawSticker {
            blocks.append(.paragraph(id: nextId, attributed: AttributedString("[表情]"), plainText: "[表情]", links: []))
        }

        return blocks
    }

    /// Matches strictly known NodeSeek sticker class token or static sticker/avatar asset paths.
    private static func isStickerOrAvatarImageTag(_ imgTag: String) -> Bool {
        if hasClassToken("sticker", in: imgTag)
            || hasClassToken("avatar-normal", in: imgTag)
            || hasClassToken("avatar", in: imgTag) {
            return true
        }
        let rawSrc = (extractAttribute("data-src", from: imgTag)
            ?? extractAttribute("src", from: imgTag)
            ?? "").lowercased()
        if rawSrc.contains("/static/image/sticker/") || rawSrc.hasPrefix("/avatar/") || rawSrc.contains("://www.nodeseek.com/avatar/") {
            return true
        }
        return false
    }

    private static func extractContentImageURL(from imgTag: String) -> URL? {
        let rawSrc = extractAttribute("data-src", from: imgTag)
            ?? extractAttribute("src", from: imgTag)
        return resolveSafeHTTPSURL(rawSrc, restrictToNodeSeek: false)
    }

    private static func extractListItems(from listHTML: String) -> [String] {
        var items: [String] = []
        var cursor = listHTML.startIndex
        var nestedListDepth = 0
        var currentItemStart: String.Index?

        func flushItem(upTo endIdx: String.Index) {
            guard let startIdx = currentItemStart else { return }
            currentItemStart = nil
            guard items.count < 40 else { return }
            let text = cleanPlainText(String(listHTML[startIdx ..< endIdx]))
            if !text.isEmpty {
                items.append(text)
            }
        }

        while let tag = nextHTMLTag(in: listHTML, from: cursor) {
            cursor = tag.range.upperBound
            guard tag.kind == .opening || tag.kind == .closing else { continue }
            if tag.name == "ul" || tag.name == "ol" {
                if tag.kind == .closing {
                    nestedListDepth = max(0, nestedListDepth - 1)
                } else {
                    nestedListDepth += 1
                }
                continue
            }
            guard nestedListDepth == 0 && tag.name == "li" else { continue }
            if tag.kind == .closing {
                flushItem(upTo: tag.range.lowerBound)
            } else {
                flushItem(upTo: tag.range.lowerBound)
                if items.count >= 40 { break }
                currentItemStart = tag.range.upperBound
            }
        }

        flushItem(upTo: listHTML.endIndex)
        return items
    }

    private static func appendParagraphs(
        from rawHTML: String,
        into blocks: inout [PostContentBlock],
        nextId: inout Int
    ) {
        let plain = cleanPlainText(rawHTML)
        guard !plain.isEmpty else { return }

        let links = extractLinks(from: rawHTML)
        let attributed = buildDirectAttributedString(from: rawHTML)
        blocks.append(.paragraph(id: nextId, attributed: attributed, plainText: plain, links: links))
        nextId += 1
    }

    /// Directly constructs `AttributedString` runs from inline HTML tags (never re-parsing prose through Markdown),
    /// ensuring `.link` is assigned ONLY to validated `<a href="...">` anchors.
    private static func buildDirectAttributedString(from html: String) -> AttributedString {
        var result = AttributedString()
        var boldDepth = 0
        var italicDepth = 0
        var codeDepth = 0
        var strikeDepth = 0
        var linkStack: [URL?] = []
        var cursor = html.startIndex
        var consecutiveNewlines = 2 // trims leading newlines
        var endsWithSpace = true

        func appendTextRun(_ rawSlice: String) {
            let decoded = decodeHTMLEntities(rawSlice)
            guard !decoded.isEmpty else { return }

            // Collapse ordinary HTML source whitespace (including CRLF / LF line wraps) into single spaces
            var normalized = ""
            normalized.reserveCapacity(decoded.count)
            var lastWasSpace = false
            for ch in decoded {
                if ch.isWhitespace || ch.isNewline {
                    if !lastWasSpace {
                        normalized.append(" ")
                        lastWasSpace = true
                    }
                } else {
                    normalized.append(ch)
                    lastWasSpace = false
                }
            }
            if consecutiveNewlines > 0 || endsWithSpace {
                normalized = String(normalized.drop(while: { $0 == " " }))
            }
            guard !normalized.isEmpty else { return }
            consecutiveNewlines = 0
            endsWithSpace = (normalized.last == " ")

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
            endsWithSpace = true
        }

        while let tag = nextHTMLTag(in: html, from: cursor) {
            if tag.range.lowerBound > cursor {
                appendTextRun(String(html[cursor ..< tag.range.lowerBound]))
            }

            if tag.kind == .opening || tag.kind == .closing {
                let isClosing = (tag.kind == .closing)
                switch tag.name {
                case "br":
                    if !isClosing { appendNewlines(1) }
                case "p", "div":
                    if isClosing { appendNewlines(2) }
                case "strong", "b":
                    boldDepth = isClosing ? max(0, boldDepth - 1) : boldDepth + 1
                case "em", "i":
                    italicDepth = isClosing ? max(0, italicDepth - 1) : italicDepth + 1
                case "code":
                    codeDepth = isClosing ? max(0, codeDepth - 1) : codeDepth + 1
                case "del", "s":
                    strikeDepth = isClosing ? max(0, strikeDepth - 1) : strikeDepth + 1
                case "a":
                    if isClosing {
                        if !linkStack.isEmpty { linkStack.removeLast() }
                    } else {
                        let openTag = String(html[tag.range])
                        let rawHref = extractAttribute("href", from: openTag)
                        linkStack.append(resolveSafeHTTPSURL(rawHref, restrictToNodeSeek: false))
                    }
                default:
                    break
                }
            }

            cursor = tag.range.upperBound
        }

        if cursor < html.endIndex {
            appendTextRun(String(html[cursor ..< html.endIndex]))
        }

        // Trim trailing whitespace/newlines cleanly
        while let lastChar = result.characters.last, lastChar == "\n" || lastChar == " " {
            let idx = result.characters.index(before: result.endIndex)
            result.removeSubrange(idx ..< result.endIndex)
        }

        return result
    }

    private static func extractLinks(from html: String) -> [PostInlineLink] {
        var seen = Set<String>()
        var links: [PostInlineLink] = []
        let (tokens, closeMap) = tokenizeAndPairTags(in: html)
        var tokenIdx = 0
        var nextIdx = 0

        while links.count < 15 && tokenIdx < tokens.count {
            let tag = tokens[tokenIdx]
            guard tag.kind == .opening && tag.name == "a" else {
                tokenIdx += 1
                continue
            }
            let openTag = String(html[tag.range])
            let innerEnd: String.Index
            if let closeIdx = closeMap[tokenIdx] {
                innerEnd = tokens[closeIdx].range.lowerBound
                tokenIdx = closeIdx + 1
            } else {
                innerEnd = tag.range.upperBound
                tokenIdx += 1
            }

            let rawHref = extractAttribute("href", from: openTag)
            guard let url = resolveSafeHTTPSURL(rawHref, restrictToNodeSeek: false),
                  seen.insert(url.absoluteString).inserted
            else { continue }

            let rawLabel = stripAllHTMLTags(String(html[tag.range.upperBound ..< innerEnd]))
            let label = decodeHTMLEntities(rawLabel).trimmingCharacters(in: .whitespacesAndNewlines)
            links.append(PostInlineLink(id: nextIdx, label: label.isEmpty ? url.absoluteString : label, url: url))
            nextIdx += 1
        }
        return links
    }

    private static func stripAllHTMLTags(_ html: String) -> String {
        var out = ""
        out.reserveCapacity(html.count)
        var cursor = html.startIndex
        while let tag = nextHTMLTag(in: html, from: cursor) {
            if tag.range.lowerBound > cursor {
                out.append(contentsOf: html[cursor ..< tag.range.lowerBound])
            }
            cursor = tag.range.upperBound
        }
        if cursor < html.endIndex {
            out.append(contentsOf: html[cursor ..< html.endIndex])
        }
        return out
    }

    private static func cleanPlainText(_ html: String) -> String {
        var raw = ""
        raw.reserveCapacity(html.count)
        var cursor = html.startIndex
        while let tag = nextHTMLTag(in: html, from: cursor) {
            if tag.range.lowerBound > cursor {
                raw.append(contentsOf: html[cursor ..< tag.range.lowerBound])
            }
            if tag.kind == .opening || tag.kind == .closing {
                let isClosing = (tag.kind == .closing)
                switch tag.name {
                case "br":
                    if !isClosing { raw.append("\n") }
                case "p", "div", "li", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "tr":
                    if isClosing {
                        raw.append("\n")
                    } else if tag.name == "li" {
                        raw.append("• ")
                    }
                default:
                    break
                }
            }
            cursor = tag.range.upperBound
        }
        if cursor < html.endIndex {
            raw.append(contentsOf: html[cursor ..< html.endIndex])
        }

        let s = decodeHTMLEntities(raw)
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

    /// Parses HTML tag attributes in a single quote-aware pass so quoted attribute values cannot spoof other attributes.
    private static func parseAttributes(from tag: String) -> [String: String] {
        var attrs: [String: String] = [:]
        var idx = tag.startIndex
        let end = tag.endIndex

        if idx < end, tag[idx] == "<" {
            idx = tag.index(after: idx)
        }
        if idx < end, tag[idx] == "/" {
            idx = tag.index(after: idx)
        }
        while idx < end && !tag[idx].isWhitespace && tag[idx] != ">" && tag[idx] != "/" {
            idx = tag.index(after: idx)
        }

        while idx < end {
            while idx < end && (tag[idx].isWhitespace || tag[idx] == "/") {
                idx = tag.index(after: idx)
            }
            if idx >= end || tag[idx] == ">" { break }

            let nameStart = idx
            while idx < end && !tag[idx].isWhitespace && tag[idx] != "=" && tag[idx] != ">" && tag[idx] != "/" {
                idx = tag.index(after: idx)
            }
            let rawName = String(tag[nameStart ..< idx]).lowercased()
            guard !rawName.isEmpty else {
                idx = tag.index(after: idx)
                continue
            }

            while idx < end && tag[idx].isWhitespace {
                idx = tag.index(after: idx)
            }

            if idx < end && tag[idx] == "=" {
                idx = tag.index(after: idx)
                while idx < end && tag[idx].isWhitespace {
                    idx = tag.index(after: idx)
                }
                if idx < end && (tag[idx] == "\"" || tag[idx] == "'") {
                    let quote = tag[idx]
                    idx = tag.index(after: idx)
                    let valStart = idx
                    while idx < end && tag[idx] != quote {
                        idx = tag.index(after: idx)
                    }
                    let val = String(tag[valStart ..< idx])
                    if attrs[rawName] == nil {
                        attrs[rawName] = val
                    }
                    if idx < end && tag[idx] == quote {
                        idx = tag.index(after: idx)
                    }
                } else {
                    let valStart = idx
                    while idx < end && !tag[idx].isWhitespace && tag[idx] != ">" {
                        idx = tag.index(after: idx)
                    }
                    let val = String(tag[valStart ..< idx])
                    if attrs[rawName] == nil {
                        attrs[rawName] = val
                    }
                }
            } else if attrs[rawName] == nil {
                attrs[rawName] = ""
            }
        }

        return attrs
    }

    private static func extractAttribute(_ name: String, from tag: String) -> String? {
        parseAttributes(from: tag)[name.lowercased()]
    }

    private static func hasClassToken(_ token: String, in tag: String) -> Bool {
        guard let classValue = extractAttribute("class", from: tag) else { return false }
        let target = token.lowercased()
        return classValue
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .contains { $0 == target }
    }

    private static func lastTagStart(withClassToken token: String, in htmlSlice: String) -> String.Index? {
        var found: String.Index?
        var cursor = htmlSlice.startIndex
        while let tag = nextHTMLTag(in: htmlSlice, from: cursor) {
            cursor = tag.range.upperBound
            if tag.kind == .opening && hasClassToken(token, in: String(htmlSlice[tag.range])) {
                found = tag.range.lowerBound
            }
        }
        return found
    }

    private static func hasClassTokenInAnyTag(_ token: String, in htmlSlice: String, tokens: [HTMLTagToken]) -> Bool {
        for tag in tokens where tag.kind == .opening {
            if hasClassToken(token, in: String(htmlSlice[tag.range])) {
                return true
            }
        }
        return false
    }

    private static func lastMatchingTag(
        tagName: String?,
        requiredClassToken: String?,
        in htmlSlice: String,
        tokens: [HTMLTagToken]
    ) -> String? {
        let targetName = tagName?.lowercased()
        for tag in tokens.reversed() where tag.kind == .opening {
            if let targetName, tag.name != targetName { continue }
            let openTag = String(htmlSlice[tag.range])
            if let requiredClassToken, !hasClassToken(requiredClassToken, in: openTag) { continue }
            return openTag
        }
        return nil
    }

    private static func lastTagAttributeValue(
        tagName: String?,
        requiredClassToken: String? = nil,
        attribute: String,
        in htmlSlice: String,
        tokens: [HTMLTagToken]? = nil
    ) -> String? {
        let targetName = tagName?.lowercased()
        if let tokens {
            for tag in tokens.reversed() where tag.kind == .opening {
                if let targetName, tag.name != targetName { continue }
                let openTag = String(htmlSlice[tag.range])
                if let requiredClassToken, !hasClassToken(requiredClassToken, in: openTag) { continue }
                if let val = extractAttribute(attribute, from: openTag) {
                    return val
                }
            }
            return nil
        }

        var found: String?
        var cursor = htmlSlice.startIndex
        while let tag = nextHTMLTag(in: htmlSlice, from: cursor) {
            cursor = tag.range.upperBound
            guard tag.kind == .opening else { continue }
            if let targetName, tag.name != targetName { continue }
            let openTag = String(htmlSlice[tag.range])
            if let requiredClassToken, !hasClassToken(requiredClassToken, in: openTag) { continue }
            if let val = extractAttribute(attribute, from: openTag) {
                found = val
            }
        }
        return found
    }

    private static func lastSpaceUserId(in htmlSlice: String, index: IndexedHTMLText) -> Int? {
        guard let spaceRegex = try? NSRegularExpression(pattern: #"^/space/([0-9]+)(?:[/?#]|$)"#) else {
            return nil
        }
        for tag in index.tokens.reversed() {
            guard tag.kind == .opening && tag.name == "a" else { continue }
            let openTag = String(htmlSlice[tag.range])
            guard let href = extractAttribute("href", from: openTag) else { continue }
            let hns = href as NSString
            if let sm = spaceRegex.firstMatch(in: href, range: NSRange(location: 0, length: hns.length)),
               sm.numberOfRanges >= 2,
               let uid = Int(hns.substring(with: sm.range(at: 1))) {
                return uid
            }
        }
        return nil
    }

    private static func lastElementText(withClassToken token: String, in htmlSlice: String, index: IndexedHTMLText) -> String? {
        for idx in index.tokens.indices.reversed() {
            let tag = index.tokens[idx]
            guard tag.kind == .opening else { continue }
            let openTag = String(htmlSlice[tag.range])
            guard hasClassToken(token, in: openTag) else { continue }
            if let closeIdx = index.closeMap[idx] {
                if let text = index.rawTextIfNonEmpty(between: idx, and: closeIdx) {
                    return text
                }
            } else if let text = index.unclosedGapTextIfNonEmpty(after: idx) {
                return text
            }
        }
        return nil
    }

    private static func firstRoleTagText(in htmlSlice: String, index: IndexedHTMLText) -> String? {
        for idx in index.tokens.indices {
            let tag = index.tokens[idx]
            guard tag.kind == .opening && tag.name == "span" else { continue }
            let openTag = String(htmlSlice[tag.range])
            guard hasClassToken("role-tag", in: openTag) else { continue }
            guard let closeIdx = index.closeMap[idx] else { continue }
            let length = index.trimmedLength(between: idx, and: closeIdx)
            if length > 0 && length <= 20,
               let inner = index.trimmedText(between: idx, and: closeIdx) {
                return inner
            }
        }
        return nil
    }

    private static func lastTimeTagAndText(in htmlSlice: String, index: IndexedHTMLText) -> (tag: String, innerText: String?)? {
        for idx in index.tokens.indices.reversed() {
            let tag = index.tokens[idx]
            guard tag.kind == .opening && tag.name == "time" else { continue }
            let openTag = String(htmlSlice[tag.range])
            let innerText = index.closeMap[idx].flatMap { index.rawTextIfNonEmpty(between: idx, and: $0) }
            return (openTag, innerText)
        }
        return nil
    }
}
