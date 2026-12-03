import SwiftUI
import UIKit
import WebKit

struct PostDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    let post: NodeSeekerPost

    @State private var readerMode: ReaderMode = .native
    @State private var hasMountedWebView = false
    @State private var fetchState: PostFetchState = .idle
    @State private var isLoadingMoreComments = false
    @State private var loadGeneration: UInt64 = 0
    @State private var safariSheet: SafariSheetItem?
    @State private var lightboxItem: LightboxImageItem?
    @State private var manualActionTask: Task<Void, Never>?
    @StateObject private var webController = EmbeddedWebController()

    enum ReaderMode: String, CaseIterable, Identifiable {
        case native = "原生"
        case web = "网页"
        var id: String { rawValue }
    }

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        ZStack {
            StarfieldBackground()

            ZStack {
                nativeReaderContent(palette: palette)
                    .opacity(readerMode == .native ? 1 : 0)
                    .allowsHitTesting(readerMode == .native)

                if hasMountedWebView {
                    embeddedWebContent(palette: palette)
                        .opacity(readerMode == .web ? 1 : 0)
                        .allowsHitTesting(readerMode == .web)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(palette.barBackground, for: .navigationBar)
        .onChange(of: readerMode) { _, newMode in
            if newMode == .web && !hasMountedWebView {
                hasMountedWebView = true
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("阅读模式", selection: $readerMode) {
                    ForEach(ReaderMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 128)
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    store.toggleBookmark(post)
                } label: {
                    Image(systemName: store.isBookmarked(post) ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(store.isBookmarked(post) ? Color.orange : palette.textPrimary)
                }
                .accessibilityLabel(store.isBookmarked(post) ? "取消收藏" : "收藏帖子")

                Menu {
                    Button {
                        manualActionTask?.cancel()
                        manualActionTask = Task { await loadNativePost(force: true) }
                    } label: {
                        Label("刷新原帖内容", systemImage: "arrow.clockwise")
                    }

                    if let url = post.webURL {
                        Divider()
                        Button {
                            safariSheet = SafariSheetItem(url: url)
                        } label: {
                            Label("在内置 Safari 打开", systemImage: "safari")
                        }
                        Button {
                            openURL(url)
                        } label: {
                            Label("在外部 Safari 打开", systemImage: "arrow.up.right.square")
                        }
                        Button {
                            UIPasteboard.general.string = url.absoluteString
                            store.showToast("已复制帖子链接")
                        } label: {
                            Label("复制帖子链接", systemImage: "doc.on.doc")
                        }
                        ShareLink(item: url, subject: Text(post.title)) {
                            Label("分享帖子", systemImage: "square.and.arrow.up")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task(id: post.postId) {
            await loadNativePostIfNeeded()
        }
        .onDisappear {
            manualActionTask?.cancel()
            manualActionTask = nil
        }
        .sheet(item: $safariSheet) { item in
            SafariView(url: item.url)
                .ignoresSafeArea()
        }
        .fullScreenCover(item: $lightboxItem) { item in
            ImageLightboxView(item: item)
        }
    }

    // MARK: - Editorial Native Reader (Single Cohesive Reading Flow)

    private var parsedPost: ParsedNodeSeekPost? {
        if case let .loaded(parsed) = fetchState { return parsed }
        return nil
    }

    private func nativeReaderContent(palette: AppPalette) -> some View {
        let readingBg = palette.isDark
            ? Color(hex: 0x0B0F17).opacity(0.88)
            : Color(hex: 0xFFFFFF)

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 1. Editorial Article Header + OP Author Row
                articleHeader(palette: palette)
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                    .padding(.bottom, 16)

                Rectangle()
                    .fill(palette.divider)
                    .frame(height: 0.6)
                    .padding(.horizontal, 18)

                // 2. Article Body (Zero Summary Duplication!)
                articleBodySection(palette: palette)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 18)

                // 3. Comments Section (when loaded)
                if let parsed = parsedPost {
                    Rectangle()
                        .fill(palette.isDark ? Color.white.opacity(0.06) : Color(hex: 0xF1F5F9))
                        .frame(height: 8)

                    commentsSection(parsed: parsed, palette: palette)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(readingBg)
        }
        .refreshable {
            await loadNativePost(force: true)
        }
    }

    private func articleHeader(palette: AppPalette) -> some View {
        let opAuthor = parsedPost?.opAuthor
        let authorName = (opAuthor?.name.isEmpty == false) ? opAuthor!.name : post.creator
        let publishTime = parsedPost?.opTimestamp
            ?? NodeSeekerDateParser.fullString(from: post.pubDate.isEmpty ? post.createdAt : post.pubDate)

        return VStack(alignment: .leading, spacing: 14) {
            // Category & Matched Keyword Pills
            HStack(spacing: 8) {
                Text(post.categoryMeta.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.categoryPillText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(palette.categoryPillBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.categoryPillBorder, lineWidth: 0.8))

                if post.isMatched {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.caption2.weight(.bold))
                        Text(post.matchedKeywords.isEmpty ? "命中订阅" : post.matchedKeywords.joined(separator: " · "))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.matchedHighlightText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(palette.matchedHighlightBg, in: Capsule())
                }

                Spacer()

                Text("#\(post.postId)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.textMuted)
            }

            // Editorial Title
            Text(post.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(palette.textPrimary)
                .lineSpacing(4)
                .textSelection(.enabled)

            // OP Author Row with 38pt Real Avatar
            HStack(spacing: 12) {
                AvatarView(
                    name: authorName,
                    url: opAuthor?.avatarURL,
                    size: 38
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(authorName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        opBadge(palette: palette)

                        if let role = opAuthor?.roleTag, !role.isEmpty {
                            roleBadge(role, palette: palette)
                        }
                    }

                    HStack(spacing: 8) {
                        Text(publishTime)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.textMuted)

                        if let parsed = parsedPost, !parsed.comments.isEmpty {
                            Text("·")
                                .foregroundStyle(palette.textMuted)
                            Text(parsed.hasNextPage ? "\(parsed.comments.count)+ 条回复" : "\(parsed.comments.count) 条回复")
                                .font(.caption)
                                .foregroundStyle(palette.textMuted)
                        }
                    }
                }

                Spacer(minLength: 4)
            }
        }
    }

    @ViewBuilder
    private func articleBodySection(palette: AppPalette) -> some View {
        switch fetchState {
        case .idle, .loading:
            // Show RSS memo strictly as a temporary instant preview while full post is loading
            VStack(alignment: .leading, spacing: 14) {
                if !post.cleanMemo.isEmpty {
                    Text(post.memo.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.body)
                        .foregroundStyle(palette.textPrimary.opacity(0.88))
                        .lineSpacing(6)
                        .textSelection(.enabled)
                }

                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.85)
                    Text("正在加载完整正文与楼层回复…")
                        .font(.caption)
                        .foregroundStyle(palette.textMuted)
                }
                .padding(.top, 4)
            }

        case let .loaded(parsed):
            // Full post loaded: show ONLY full body (no duplicate RSS summary!)
            if !parsed.bodyBlocks.isEmpty {
                contentBlocksView(parsed.bodyBlocks, palette: palette)
            } else if !post.cleanMemo.isEmpty {
                Text(post.memo.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.body)
                    .foregroundStyle(palette.textPrimary)
                    .lineSpacing(6)
                    .textSelection(.enabled)
            } else {
                Text("（正文为空）")
                    .font(.subheadline)
                    .foregroundStyle(palette.textMuted)
            }

        case let .verificationRequired(reason):
            VStack(alignment: .leading, spacing: 16) {
                if !post.cleanMemo.isEmpty {
                    Text(post.memo.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.body)
                        .foregroundStyle(palette.textPrimary)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                }
                verificationBanner(message: reason, isError: false, palette: palette)
            }

        case let .failed(reason):
            VStack(alignment: .leading, spacing: 16) {
                if !post.cleanMemo.isEmpty {
                    Text(post.memo.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.body)
                        .foregroundStyle(palette.textPrimary)
                        .lineSpacing(6)
                        .textSelection(.enabled)
                }
                verificationBanner(message: reason, isError: true, palette: palette)
            }
        }
    }

    // MARK: - Editorial Comments Section

    private func commentsSection(parsed: ParsedNodeSeekPost, palette: AppPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("评论 · \(parsed.comments.count)\(parsed.hasNextPage ? "+" : "")")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Button {
                    switchToEmbeddedWeb()
                } label: {
                    Label("去网页回复", systemImage: "bubble.left.and.text.bubble.right")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.activeBlue)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Rectangle()
                .fill(palette.divider)
                .frame(height: 0.6)

            if parsed.comments.isEmpty {
                Text("暂无回复")
                    .font(.subheadline)
                    .foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(parsed.comments.enumerated()), id: \.element.id) { idx, comment in
                        commentRow(comment, palette: palette)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 14)

                        if idx < parsed.comments.count - 1 {
                            Rectangle()
                                .fill(palette.divider)
                                .frame(height: 0.5)
                                .padding(.leading, 62)
                                .padding(.trailing, 18)
                        }
                    }
                }
            }

            if parsed.wasTruncated {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(palette.activeBlue)
                    Text("当前页内容较长，原生视图已截断展示，可切换至「网页」查看完整楼层。")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }

            if parsed.hasNextPage {
                Button {
                    manualActionTask?.cancel()
                    manualActionTask = Task { await loadNextCommentsPage() }
                } label: {
                    HStack(spacing: 8) {
                        Spacer()
                        if isLoadingMoreComments {
                            ProgressView()
                                .scaleEffect(0.85)
                            Text("正在加载第 \(parsed.loadedPage + 1) 页评论…")
                                .font(.subheadline.weight(.medium))
                        } else {
                            Text("加载第 \(parsed.loadedPage + 1) 页评论（共 \(parsed.totalPages) 页）")
                                .font(.subheadline.weight(.medium))
                        }
                        Spacer()
                    }
                    .foregroundStyle(palette.activeBlue)
                    .padding(.vertical, 12)
                    .background(palette.controlSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(palette.controlBorder, lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isLoadingMoreComments)
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            } else if !parsed.comments.isEmpty {
                Text("已显示全部楼层")
                    .font(.caption)
                    .foregroundStyle(palette.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
            }
        }
    }

    private func commentRow(_ comment: ParsedPostComment, palette: AppPalette) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(
                name: comment.author.name,
                url: comment.author.avatarURL,
                size: 32
            )
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(comment.author.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    if comment.author.isOP {
                        opBadge(palette: palette)
                    }

                    if let role = comment.author.roleTag, !role.isEmpty {
                        roleBadge(role, palette: palette)
                    }

                    Spacer(minLength: 4)

                    if let floor = comment.floor {
                        Text("#\(floor)")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(palette.textMuted)
                    }
                }

                contentBlocksView(comment.blocks, palette: palette, isCompact: true)

                if let ts = comment.timestamp, !ts.isEmpty {
                    Text(ts)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.textMuted)
                        .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Rich Block Renderer

    @ViewBuilder
    private func contentBlocksView(
        _ blocks: [PostContentBlock],
        palette: AppPalette,
        isCompact: Bool = false
    ) -> some View {
        LazyVStack(alignment: .leading, spacing: isCompact ? 8 : 12) {
            ForEach(blocks) { block in
                switch block {
                case let .heading(_, level, text):
                    Text(text)
                        .font(level <= 2 ? .headline.weight(.bold) : .subheadline.weight(.bold))
                        .foregroundStyle(palette.textPrimary)
                        .padding(.top, isCompact ? 2 : 6)
                        .textSelection(.enabled)

                case let .paragraph(_, attributed, _, _):
                    Text(attributed)
                        .font(isCompact ? .subheadline : .body)
                        .foregroundStyle(palette.textPrimary)
                        .tint(palette.activeBlue)
                        .lineSpacing(isCompact ? 4.5 : 6)
                        .textSelection(.enabled)
                        .environment(\.openURL, OpenURLAction { url in
                            if let safe = PostHTMLFetcher.resolveSafeHTTPSURL(url.absoluteString) {
                                safariSheet = SafariSheetItem(url: safe)
                                return .handled
                            }
                            return .discarded
                        })

                case let .quote(_, text):
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(palette.activeBlue.opacity(0.85))
                            .frame(width: 3)

                        Text(text)
                            .font(isCompact ? .footnote : .subheadline)
                            .foregroundStyle(palette.textSecondary)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    .background(
                        palette.isDark
                            ? palette.controlSurface.opacity(0.65)
                            : Color(hex: 0xF8FAFC),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )

                case let .list(_, items, ordered):
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            HStack(alignment: .top, spacing: 8) {
                                Text(ordered ? "\(idx + 1)." : "•")
                                    .font(isCompact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                                    .foregroundStyle(palette.activeBlue)
                                    .frame(minWidth: ordered ? 20 : 10, alignment: .leading)
                                Text(item)
                                    .font(isCompact ? .subheadline : .body)
                                    .foregroundStyle(palette.textPrimary)
                                    .lineSpacing(4)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }

                case let .code(_, code):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("代码")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.textMuted)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = code
                                store.showToast("已复制代码块")
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.activeBlue)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.isDark ? Color.white.opacity(0.04) : Color(hex: 0xF1F5F9))

                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(code)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(palette.textPrimary)
                                .textSelection(.enabled)
                                .padding(12)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.controlSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(palette.controlBorder, lineWidth: 0.8)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                case let .image(_, url, autoLoad):
                    CachedPostImageView(
                        url: url,
                        allowAutoLoad: autoLoad,
                        onTapImage: { image, imageURL in
                            lightboxItem = LightboxImageItem(previewImage: image, url: imageURL)
                        },
                        onOpenExternalURL: { externalURL in
                            if let safe = PostHTMLFetcher.resolveSafeHTTPSURL(externalURL.absoluteString) {
                                safariSheet = SafariSheetItem(url: safe)
                            }
                        }
                    )
                }
            }
        }
    }

    // MARK: - Badges & Fallback Banner

    private func opBadge(palette: AppPalette) -> some View {
        Text("楼主")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(palette.categoryPillText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(palette.categoryPillBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(palette.categoryPillBorder, lineWidth: 0.6))
    }

    private func roleBadge(_ role: String, palette: AppPalette) -> some View {
        Text(role)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(palette.matchedHighlightText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(palette.matchedHighlightBg, in: Capsule())
    }

    private func verificationBanner(message: String, isError: Bool, palette: AppPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isError ? "wifi.exclamationmark" : "shield.lefthalf.filled")
                    .font(.title3)
                    .foregroundStyle(isError ? Color.orange : palette.categoryPillText)
                VStack(alignment: .leading, spacing: 4) {
                    Text(isError ? "原帖正文加载受限" : "需在网页原帖中查看完整内容")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(palette.textSecondary)
                }
            }

            HStack(spacing: 10) {
                Button {
                    switchToEmbeddedWeb()
                } label: {
                    Label("切换到网页原帖", systemImage: "globe")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(palette.primaryButtonFg)
                }
                .buttonStyle(.plain)

                if let url = post.webURL {
                    Button {
                        openURL(url)
                    } label: {
                        Label("Safari", systemImage: "safari")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(palette.controlSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(palette.controlBorder, lineWidth: 1)
                            )
                            .foregroundStyle(palette.textPrimary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(palette.categoryPillBorder, lineWidth: 0.9)
        )
    }

    // MARK: - Embedded WKWebView (Retained Across Mode Switches, Origin-Restricted)

    @ViewBuilder
    private func embeddedWebContent(palette: AppPalette) -> some View {
        if let url = post.webURL {
            VStack(spacing: 0) {
                if webController.isLoading && webController.estimatedProgress < 1.0 {
                    ProgressView(value: max(0.08, webController.estimatedProgress))
                        .tint(palette.activeBlue)
                        .progressViewStyle(.linear)
                }

                NodeSeekEmbeddedWebView(
                    url: url,
                    controller: webController,
                    onOpenExternalLink: { externalURL in
                        safariSheet = SafariSheetItem(url: externalURL)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 24) {
                    Button {
                        webController.goBack()
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .disabled(!webController.canGoBack)

                    Button {
                        webController.goForward()
                    } label: {
                        Image(systemName: "chevron.forward")
                    }
                    .disabled(!webController.canGoForward)

                    Spacer()

                    Button {
                        webController.reload()
                    } label: {
                        Image(systemName: webController.isLoading ? "xmark" : "arrow.clockwise")
                    }

                    Button {
                        openURL(webController.currentURL ?? url)
                    } label: {
                        Image(systemName: "safari")
                    }
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(palette.textPrimary)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(palette.barBackground)
                .overlay(alignment: .top) {
                    Rectangle().fill(palette.divider).frame(height: 0.6)
                }
            }
        } else {
            ContentUnavailableView("帖子链接无效", systemImage: "exclamationmark.triangle")
        }
    }

    // MARK: - Data Loading & Multi-Page Comments

    private func switchToEmbeddedWeb() {
        hasMountedWebView = true
        withAnimation(.easeInOut(duration: 0.2)) {
            readerMode = .web
        }
    }

    private func loadNativePostIfNeeded() async {
        if case .loaded = fetchState { return }
        await loadNativePost(force: false)
    }

    private func loadNativePost(force: Bool) async {
        if !force, case .loaded = fetchState { return }

        loadGeneration &+= 1
        let gen = loadGeneration
        isLoadingMoreComments = false
        fetchState = .loading

        defer {
            if gen == loadGeneration, case .loading = fetchState {
                fetchState = .idle
            }
        }

        let result = await PostHTMLFetcher.fetch(
            postId: post.postId,
            page: 1,
            knownOPName: post.creator
        )
        guard gen == loadGeneration else { return }
        if Task.isCancelled || result == .idle { return }
        fetchState = result
    }

    private func loadNextCommentsPage() async {
        guard !isLoadingMoreComments,
              case let .loaded(current) = fetchState,
              current.hasNextPage
        else { return }

        let gen = loadGeneration
        let nextPage = current.loadedPage + 1
        isLoadingMoreComments = true
        defer {
            if gen == loadGeneration {
                isLoadingMoreComments = false
            }
        }

        let result = await PostHTMLFetcher.fetch(
            postId: post.postId,
            page: nextPage,
            knownOPName: current.opAuthor?.name ?? post.creator,
            knownOPUserId: current.opAuthor?.userId
        )
        guard gen == loadGeneration, !Task.isCancelled else { return }

        switch result {
        case let .loaded(nextParsed):
            let existingStableKeys = Set(current.comments.compactMap(\.stableKey))
            let appended = nextParsed.comments.filter { comment in
                guard let key = comment.stableKey else { return true }
                return !existingStableKeys.contains(key)
            }
            let merged = ParsedNodeSeekPost(
                opAuthor: current.opAuthor,
                opTimestamp: current.opTimestamp,
                bodyBlocks: current.bodyBlocks,
                comments: current.comments + appended,
                loadedPage: nextPage,
                totalPages: max(current.totalPages, nextParsed.totalPages),
                wasTruncated: current.wasTruncated || nextParsed.wasTruncated
            )
            fetchState = .loaded(merged)
        case let .verificationRequired(msg):
            store.showToast(msg, isError: true)
        case let .failed(msg):
            store.showToast(msg, isError: true)
        case .idle, .loading:
            break
        }
    }
}

// MARK: - Embedded WKWebView Controller & Representable

@MainActor
final class EmbeddedWebController: ObservableObject {
    @Published var isLoading = false
    @Published var estimatedProgress: Double = 0
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var currentURL: URL?

    weak var webView: WKWebView?

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func reload() {
        guard let webView else { return }
        if webView.isLoading {
            webView.stopLoading()
        } else {
            webView.reload()
        }
    }
}

struct NodeSeekEmbeddedWebView: UIViewRepresentable {
    let url: URL
    let controller: EmbeddedWebController
    let onOpenExternalLink: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, onOpenExternalLink: onOpenExternalLink)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear

        context.coordinator.observe(webView: webView)
        controller.webView = webView
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.invalidate()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
        uiView.stopLoading()
    }

    static func isTrustedTopLevelURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "about" {
            return url.absoluteString.lowercased() == "about:blank"
        }
        guard scheme == "https",
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased()
        else { return false }
        return host == "nodeseek.com"
            || host.hasSuffix(".nodeseek.com")
            || host == "challenges.cloudflare.com"
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let controller: EmbeddedWebController
        private let onOpenExternalLink: (URL) -> Void
        private var observations: [NSKeyValueObservation] = []

        init(controller: EmbeddedWebController, onOpenExternalLink: @escaping (URL) -> Void) {
            self.controller = controller
            self.onOpenExternalLink = onOpenExternalLink
        }

        func observe(webView: WKWebView) {
            observations = [
                webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in
                        self?.controller.isLoading = wv.isLoading
                        self?.controller.canGoBack = wv.canGoBack
                        self?.controller.canGoForward = wv.canGoForward
                        self?.controller.currentURL = wv.url
                    }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in
                        self?.controller.estimatedProgress = wv.estimatedProgress
                    }
                },
                webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in
                        self?.controller.canGoBack = wv.canGoBack
                    }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                    Task { @MainActor in
                        self?.controller.canGoForward = wv.canGoForward
                    }
                },
            ]
        }

        func invalidate() {
            observations.forEach { $0.invalidate() }
            observations.removeAll()
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let targetURL = navigationAction.request.url,
                  let scheme = targetURL.scheme?.lowercased()
            else {
                decisionHandler(.cancel)
                return
            }

            if let frame = navigationAction.targetFrame, !frame.isMainFrame {
                decisionHandler((scheme == "https" || scheme == "about") ? .allow : .cancel)
                return
            }

            if NodeSeekEmbeddedWebView.isTrustedTopLevelURL(targetURL) {
                decisionHandler(.allow)
                return
            }

            if scheme == "https" && navigationAction.navigationType == .linkActivated {
                let handler = onOpenExternalLink
                Task { @MainActor in
                    handler(targetURL)
                }
            }
            decisionHandler(.cancel)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            guard navigationAction.targetFrame == nil,
                  navigationAction.navigationType == .linkActivated,
                  let targetURL = navigationAction.request.url
            else {
                return nil
            }
            if NodeSeekEmbeddedWebView.isTrustedTopLevelURL(targetURL) {
                webView.load(URLRequest(url: targetURL))
            } else if targetURL.scheme?.lowercased() == "https" {
                let handler = onOpenExternalLink
                Task { @MainActor in
                    handler(targetURL)
                }
            }
            return nil
        }
    }
}
