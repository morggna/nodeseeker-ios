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
    @State private var loadGeneration: UInt64 = 0
    @State private var safariSheet: SafariSheetItem?
    @StateObject private var webController = EmbeddedWebController()

    enum ReaderMode: String, CaseIterable, Identifiable {
        case native = "原生阅读"
        case web = "网页原帖"
        var id: String { rawValue }
    }

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        ZStack {
            StarfieldBackground()

            VStack(spacing: 0) {
                modePickerBar(palette: palette)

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
        }
        .navigationTitle("帖子详情")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: readerMode) { _, newMode in
            if newMode == .web && !hasMountedWebView {
                hasMountedWebView = true
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    store.toggleBookmark(post)
                } label: {
                    Image(systemName: store.isBookmarked(post) ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(store.isBookmarked(post) ? Color.orange : palette.textPrimary)
                }
                .accessibilityLabel(store.isBookmarked(post) ? "取消收藏" : "收藏帖子")

                Menu {
                    if let url = post.webURL {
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
        .sheet(item: $safariSheet) { item in
            SafariView(url: item.url)
                .ignoresSafeArea()
        }
    }

    // MARK: - Top Mode Switcher

    private func modePickerBar(palette: AppPalette) -> some View {
        HStack(spacing: 10) {
            Picker("阅读模式", selection: $readerMode) {
                ForEach(ReaderMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(palette.barBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.divider)
                .frame(height: 0.6)
        }
    }

    // MARK: - Native Reader

    private func nativeReaderContent(palette: AppPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Hero Metadata Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text(post.categoryMeta.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.categoryPillText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(palette.categoryPillBackground, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(palette.categoryPillBorder, lineWidth: 0.8)
                            )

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

                    Text(post.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(palette.textPrimary)
                        .textSelection(.enabled)

                    HStack(spacing: 12) {
                        Label(post.creator, systemImage: "person.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.textSecondary)

                        Spacer()

                        Text(NodeSeekerDateParser.fullString(from: post.pubDate.isEmpty ? post.createdAt : post.pubDate))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.textMuted)
                    }
                }
                .padding(16)
                .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: 1)
                )

                // Stored RSS Summary Card (instant 0ms load)
                if !post.cleanMemo.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("RSS 摘要", systemImage: "text.alignleft")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.textMuted)

                        Text(post.memo.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.body)
                            .foregroundStyle(palette.textPrimary)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 1)
                    )
                }

                // Live Full Post & Comments Section
                fullPostSection(palette: palette)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
        }
        .refreshable {
            await loadNativePost(force: true)
        }
    }

    @ViewBuilder
    private func fullPostSection(palette: AppPalette) -> some View {
        switch fetchState {
        case .idle, .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("正在获取 NodeSeek 原帖正文与评论…")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary)
                Spacer()
            }
            .padding(16)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 1)
            )

        case let .loaded(parsed):
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("原帖正文", systemImage: "doc.richtext")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textMuted)
                    Spacer()
                    Button("网页原帖 / 回复") {
                        switchToEmbeddedWeb()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.activeBlue)
                }

                contentBlocksView(parsed.bodyBlocks, palette: palette)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 1)
            )

            if !parsed.comments.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("楼层回复（已加载 \(parsed.comments.count) 条）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                        .padding(.horizontal, 4)

                    ForEach(parsed.comments) { comment in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(comment.author)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.textPrimary)
                                Text("#\(comment.floor)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.categoryPillText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(palette.categoryPillBackground, in: Capsule())
                                Spacer()
                                if let ts = comment.timestamp, !ts.isEmpty {
                                    Text(ts)
                                        .font(.caption2)
                                        .foregroundStyle(palette.textMuted)
                                }
                            }
                            contentBlocksView(comment.blocks, palette: palette)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.9)
                        )
                    }
                }
            }

        case let .verificationRequired(reason):
            verificationBanner(message: reason, isError: false, palette: palette)

        case let .failed(reason):
            verificationBanner(message: reason, isError: true, palette: palette)
        }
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
        .padding(16)
        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(palette.categoryPillBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func contentBlocksView(_ blocks: [PostContentBlock], palette: AppPalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                switch block {
                case let .paragraph(_, text, links):
                    Text(text)
                        .font(.body)
                        .foregroundStyle(palette.textPrimary)
                        .lineSpacing(5)
                        .textSelection(.enabled)

                    if !links.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(links) { link in
                                Button {
                                    safariSheet = SafariSheetItem(url: link.url)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "link")
                                            .font(.caption2)
                                        Text(link.label)
                                            .font(.caption)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    .foregroundStyle(palette.activeBlue)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                case let .code(_, code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(palette.textPrimary)
                            .textSelection(.enabled)
                            .padding(12)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.controlSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(palette.controlBorder, lineWidth: 0.8)
                    )

                case let .image(_, url):
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .empty:
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(palette.controlSurface)
                                .frame(height: 160)
                                .overlay(ProgressView())
                        case let .success(image):
                            image
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        case .failure:
                            EmptyView()
                        @unknown default:
                            EmptyView()
                        }
                    }
                }
            }
        }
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

                // Compact native browser bar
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

    // MARK: - Helpers & Loading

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
        guard let url = post.webURL else {
            fetchState = .failed("帖子链接无效")
            return
        }
        if !force, case .loaded = fetchState { return }

        loadGeneration &+= 1
        let gen = loadGeneration
        fetchState = .loading

        defer {
            if gen == loadGeneration, case .loading = fetchState {
                fetchState = .idle
            }
        }

        let result = await PostHTMLFetcher.fetch(postURL: url)
        guard gen == loadGeneration else { return }

        if Task.isCancelled || result == .idle {
            return
        }
        fetchState = result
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

            // Allow legitimate HTTPS / about subframes (e.g. Cloudflare Turnstile widgets)
            if let frame = navigationAction.targetFrame, !frame.isMainFrame {
                decisionHandler((scheme == "https" || scheme == "about") ? .allow : .cancel)
                return
            }

            // Restrict top-level embedded navigation strictly to trusted NodeSeek / Cloudflare HTTPS origins
            if NodeSeekEmbeddedWebView.isTrustedTopLevelURL(targetURL) {
                decisionHandler(.allow)
                return
            }

            // Open user-clicked external HTTPS links in Safari sheet so the real hostname is clearly shown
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
