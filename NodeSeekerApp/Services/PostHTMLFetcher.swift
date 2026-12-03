import Foundation

enum PostContentBlock: Identifiable, Equatable, Sendable {
    case paragraph(id: Int, text: String, links: [PostInlineLink])
    case code(id: Int, code: String)
    case image(id: Int, url: URL)

    var id: Int {
        switch self {
        case let .paragraph(id, _, _): return id
        case let .code(id, _): return id
        case let .image(id, _): return id
        }
    }
}

struct PostInlineLink: Identifiable, Equatable, Sendable {
    let id: Int
    let label: String
    let url: URL
}

struct ParsedPostComment: Identifiable, Equatable, Sendable {
    let id: Int
    let floor: Int
    let author: String
    let timestamp: String?
    let blocks: [PostContentBlock]
}

struct ParsedNodeSeekPost: Equatable, Sendable {
    let bodyBlocks: [PostContentBlock]
    let comments: [ParsedPostComment]
}

enum PostFetchState: Equatable {
    case idle
    case loading
    case loaded(ParsedNodeSeekPost)
    case verificationRequired(String)
    case failed(String)
}

enum PostHTMLFetcher {
    private static let maxResponseBytes = 1_572_864 // 1.5 MB cap
    private static let maxComments = 30

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 20
        cfg.httpShouldSetCookies = true
        return URLSession(configuration: cfg)
    }()

    static func fetch(postURL: URL) async -> PostFetchState {
        guard let scheme = postURL.scheme?.lowercased(), scheme == "https" else {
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

            // Early check on Cloudflare header or 403/503 status before buffering body
            let cfMitigated = http.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() ?? ""
            if cfMitigated.contains("challenge") || http.statusCode == 403 || http.statusCode == 503 {
                return .verificationRequired("NodeSeek 原帖受 Cloudflare 校验或需登录查看完整楼层与回复")
            }

            guard (200 ..< 300).contains(http.statusCode) else {
                return .failed("原帖返回状态 HTTP \(http.statusCode)")
            }

            // Bounded streaming read (capped at 1.5 MB) with cancellation checks
            var buffer = Data()
            buffer.reserveCapacity(min(65536, max(0, Int(http.expectedContentLength))))
            for try await byte in asyncBytes {
                if Task.isCancelled { return .idle }
                buffer.append(byte)
                if buffer.count >= maxResponseBytes {
                    break
                }
            }

            if Task.isCancelled { return .idle }

            let html = String(data: buffer, encoding: .utf8)
                ?? String(data: buffer, encoding: .isoLatin1)
                ?? ""

            if isStructuralCloudflareChallenge(html) {
                return .verificationRequired("NodeSeek 原帖受 Cloudflare 校验或需登录查看完整楼层与回复")
            }

            if let parsed = parseNodeSeekHTML(html), !parsed.bodyBlocks.isEmpty {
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

    // MARK: - Structural Cloudflare Gate Detection (avoids false positives on user post text)

    private static func isStructuralCloudflareChallenge(_ html: String) -> Bool {
        // Only treat as a Cloudflare gate when there is no post article markup and the <head> / challenge shell matches
        let lower = html.lowercased()
        if lower.contains("post-content") {
            return false
        }
        let headEnd = lower.range(of: "</head>")?.upperBound ?? lower.index(lower.startIndex, offsetBy: min(4096, lower.count))
        let headSlice = String(lower[..<headEnd])
        let bodyPrefix = String(lower.prefix(4096))
        return headSlice.contains("<title>just a moment")
            || headSlice.contains("<title>attention required")
            || bodyPrefix.contains("window._cf_chl_opt")
            || bodyPrefix.contains("id=\"challenge-running\"")
            || bodyPrefix.contains("id=\"challenge-form\"")
            || headSlice.contains("/cdn-cgi/challenge-platform/")
    }

    // MARK: - Nesting-Aware Safe HTML Extraction for NodeSeek Posts

    private struct ExtractedArticle {
        let range: Range<String.Index>
        let innerHTML: String
    }

    private static func parseNodeSeekHTML(_ html: String) -> ParsedNodeSeekPost? {
        // Extract up to OP + maxComments <article class="...post-content..."> blocks using tag-depth tracking
        let articles = extractPostContentArticles(from: html, limit: 1 + maxComments)
        guard let first = articles.first else {
            return nil
        }

        if Task.isCancelled { return nil }
        let bodyBlocks = parseFragmentToBlocks(first.innerHTML)
        guard !bodyBlocks.isEmpty else { return nil }

        var comments: [ParsedPostComment] = []
        comments.reserveCapacity(min(maxComments, max(0, articles.count - 1)))

        for (idx, article) in articles.dropFirst().enumerated() {
            if Task.isCancelled { return nil }
            let blocks = parseFragmentToBlocks(article.innerHTML)
            guard !blocks.isEmpty else { continue }

            // Inspect up to 1200 chars immediately preceding this reply's <article> for author & time metadata
            let lowerBound = html.index(
                article.range.lowerBound,
                offsetBy: -1200,
                limitedBy: html.startIndex
            ) ?? html.startIndex
            let headerSlice = String(html[lowerBound ..< article.range.lowerBound])

            let author = lastMatch(
                pattern: #"class="[^"]*author-name[^"]*"[^>]*>([^<]+)<"#,
                in: headerSlice
            ).map { decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }

            let timestamp = lastMatch(
                pattern: #"<time\b[^>]*title="([^"]+)"[^>]*>"#,
                in: headerSlice
            ) ?? lastMatch(
                pattern: #"<time\b[^>]*>([^<]+)</time>"#,
                in: headerSlice
            )

            let resolvedAuthor = (author?.isEmpty == false) ? author! : "回复 #\(idx + 1)"
            let resolvedTime = timestamp.map { decodeHTMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) }

            comments.append(
                ParsedPostComment(
                    id: idx + 1,
                    floor: idx + 1,
                    author: resolvedAuthor,
                    timestamp: resolvedTime,
                    blocks: blocks
                )
            )
        }

        return ParsedNodeSeekPost(bodyBlocks: bodyBlocks, comments: comments)
    }

    /// Nesting-aware extractor for `<article ... class="...post-content...">...</article>`.
    /// Does not break on nested lists (`<ul><li>`) inside replies and stops immediately once `limit` articles are found.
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
                // Malformed/unclosed <article> reaches EOF; stop scanning linearly to avoid O(N^2) rescanning
                break
            }

            let inner = ns.substring(with: NSRange(location: contentStart, length: max(0, endLoc - contentStart)))
            results.append(ExtractedArticle(range: swiftRange, innerHTML: inner))
        }

        return results
    }

    private static func parseFragmentToBlocks(_ fragment: String) -> [PostContentBlock] {
        var blocks: [PostContentBlock] = []
        var nextId = 0

        let working = replacing(pattern: #"<(script|style)\b[^>]*>[\s\S]*?</\1>"#, in: fragment, with: "")
        let tokenPattern = #"(<pre\b[^>]*>[\s\S]*?</pre>|<img\b[^>]*>)"#
        guard let regex = try? NSRegularExpression(pattern: tokenPattern, options: [.caseInsensitive]) else {
            let text = cleanPlainText(working)
            if !text.isEmpty {
                blocks.append(.paragraph(id: 0, text: text, links: extractLinks(from: working)))
            }
            return blocks
        }

        let ns = working as NSString
        let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
        var cursor = 0

        func flushTextSlice(_ rawHTML: String) {
            let text = cleanPlainText(rawHTML)
            guard !text.isEmpty else { return }
            let links = extractLinks(from: rawHTML)
            blocks.append(.paragraph(id: nextId, text: text, links: links))
            nextId += 1
        }

        for m in matches {
            if m.range.location > cursor {
                let slice = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                flushTextSlice(slice)
            }
            let token = ns.substring(with: m.range)
            if token.lowercased().hasPrefix("<pre") {
                let codeRaw = replacing(pattern: #"<[^>]+>"#, in: token, with: "")
                let code = decodeHTMLEntities(codeRaw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !code.isEmpty {
                    blocks.append(.code(id: nextId, code: code))
                    nextId += 1
                }
            } else if let src = firstMatch(pattern: #"src=["']([^"']+)["']"#, in: token) {
                let cleanedSrc = decodeHTMLEntities(src).trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: cleanedSrc), url.scheme?.lowercased() == "https" {
                    blocks.append(.image(id: nextId, url: url))
                    nextId += 1
                }
            }
            cursor = m.range.location + m.range.length
        }

        if cursor < ns.length {
            let tail = ns.substring(from: cursor)
            flushTextSlice(tail)
        }

        return blocks
    }

    private static func extractLinks(from html: String) -> [PostInlineLink] {
        let pattern = #"<a\b[^>]*href=["'](https://[^"']+)["'][^>]*>([\s\S]*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let ns = html as NSString
        let results = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        var links: [PostInlineLink] = []
        for (idx, m) in results.prefix(20).enumerated() where m.numberOfRanges >= 3 {
            let rawURL = decodeHTMLEntities(ns.substring(with: m.range(at: 1))).trimmingCharacters(in: .whitespacesAndNewlines)
            guard seen.insert(rawURL).inserted, let url = URL(string: rawURL) else { continue }
            let rawLabel = replacing(pattern: #"<[^>]+>"#, in: ns.substring(with: m.range(at: 2)), with: "")
            let label = decodeHTMLEntities(rawLabel).trimmingCharacters(in: .whitespacesAndNewlines)
            links.append(PostInlineLink(id: idx, label: label.isEmpty ? rawURL : label, url: url))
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

    /// Single-pass O(n) HTML entity decoder (named + numeric entities).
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
