import SwiftUI
import UIKit

struct FeedView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    @State private var searchText = ""
    @State private var selectedPost: NodeSeekerPost?
    @State private var safariItem: SafariSheetItem?
    @State private var showBookmarksSheet = false

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        NavigationStack {
            ZStack {
                StarfieldBackground()

                VStack(spacing: 0) {
                    filterBar(palette: palette)
                    Rectangle()
                        .fill(palette.divider)
                        .frame(height: 0.6)

                    if !store.searchHistory.isEmpty && !searchText.isEmpty && searchText != store.activeSearchQuery {
                        searchHistoryStrip(palette: palette)
                    }

                    contentBody(palette: palette)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(palette.barBackground, for: .navigationBar)
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "输入搜索内容并按回车 (FTS5)"
            )
            .onSubmit(of: .search) {
                let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed != store.activeSearchQuery || store.posts.isEmpty {
                    store.applyFeedFilter(category: store.selectedCategory, search: trimmed)
                }
            }
            .onChange(of: searchText) { _, newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty && !store.activeSearchQuery.isEmpty {
                    store.applyFeedFilter(category: store.selectedCategory, search: "")
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        BrandLogoView(size: 23)
                        Text("NodeSeeker")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundStyle(palette.textPrimary)
                    }
                }

                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        showBookmarksSheet = true
                    } label: {
                        Image(systemName: store.bookmarkedPosts.isEmpty ? "bookmark" : "bookmark.fill")
                    }
                    .accessibilityLabel("本地收藏")

                    ThemeModeMenuButton()
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        store.applyFeedFilter(
                            category: store.selectedCategory,
                            matchedOnly: !store.matchedOnly
                        )
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: store.matchedOnly ? "sparkles" : "line.3.horizontal.decrease.circle")
                            Text(store.matchedOnly ? "仅看命中" : "全部")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            store.matchedOnly ? palette.matchedHighlightBg : palette.controlSurface,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    store.matchedOnly ? palette.matchedBorder : palette.controlBorder,
                                    lineWidth: 0.8
                                )
                        )
                        .foregroundStyle(store.matchedOnly ? palette.matchedHighlightText : palette.textPrimary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationDestination(item: $selectedPost) { post in
                PostDetailView(post: post)
                    .environmentObject(store)
            }
            .sheet(item: $safariItem) { item in
                SafariView(url: item.url)
                    .ignoresSafeArea()
            }
            .sheet(isPresented: $showBookmarksSheet) {
                BookmarksSheetView()
                    .environmentObject(store)
            }
        }
    }

    // MARK: - Filter Bar

    private func filterBar(palette: AppPalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "全部分类", slug: nil, palette: palette)
                ForEach(store.availableCategories) { meta in
                    categoryChip(title: meta.label, slug: meta.slug, palette: palette)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func categoryChip(title: String, slug: String?, palette: AppPalette) -> some View {
        let isSelected = store.selectedCategory == slug
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            store.applyFeedFilter(category: slug)
        } label: {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.white : palette.textSecondary)
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    isSelected ? palette.activeBlue : palette.controlSurface,
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isSelected ? Color.clear : palette.controlBorder, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }

    private func searchHistoryStrip(palette: AppPalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("历史:")
                    .font(.caption)
                    .foregroundStyle(palette.textMuted)
                ForEach(store.searchHistory, id: \.self) { term in
                    Button {
                        searchText = term
                        store.applyFeedFilter(category: store.selectedCategory, search: term)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.caption2)
                            Text(term)
                                .font(.caption)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(palette.controlSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.controlBorder, lineWidth: 0.8))
                        .foregroundStyle(palette.textPrimary)
                    }
                    .buttonStyle(.plain)
                }
                Button("清空") {
                    store.clearSearchHistory()
                }
                .font(.caption)
                .foregroundStyle(palette.textMuted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Feed Content

    @ViewBuilder
    private func contentBody(palette: AppPalette) -> some View {
        if store.isLoadingFeed && store.posts.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在拉取最新帖子…")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let err = store.feedError, store.posts.isEmpty {
            ContentUnavailableView {
                Label("加载失败", systemImage: "wifi.exclamationmark")
            } description: {
                Text(err)
            } actions: {
                Button("重试") {
                    Task { await store.refreshFeed(incremental: false) }
                }
                .buttonStyle(.borderedProminent)
            }
        } else if store.posts.isEmpty {
            ContentUnavailableView {
                Label(
                    store.activeSearchQuery.isEmpty ? "暂无帖子" : "无匹配结果",
                    systemImage: store.activeSearchQuery.isEmpty ? "tray" : "magnifyingglass"
                )
            } description: {
                Text(
                    store.activeSearchQuery.isEmpty
                        ? "下拉刷新或调整上方板块/命中筛选条件"
                        : "换个关键词试试，或清空筛选条件"
                )
            } actions: {
                if store.selectedCategory != nil || store.matchedOnly || !store.activeSearchQuery.isEmpty {
                    Button("重置筛选") {
                        searchText = ""
                        store.applyFeedFilter(category: nil, matchedOnly: false, search: "")
                    }
                    .buttonStyle(.bordered)
                }
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 11) {
                    ForEach(store.posts) { post in
                        PostRowView(
                            post: post,
                            isBookmarked: store.isBookmarked(post),
                            onTap: { openPost(post) },
                            onOpenNativeDetail: { selectedPost = post },
                            onOpenInAppSafari: {
                                if let url = post.webURL { safariItem = SafariSheetItem(url: url) }
                            },
                            onOpenExternalSafari: {
                                if let url = post.webURL { openURL(url) }
                            },
                            onToggleBookmark: { store.toggleBookmark(post) },
                            onCopyLink: {
                                if let url = post.webURL {
                                    UIPasteboard.general.string = url.absoluteString
                                    store.showToast("已复制帖子链接")
                                }
                            }
                        )
                        .task {
                            await store.loadMoreFeedIfNeeded(currentPost: post)
                        }
                    }

                    footerLoader(palette: palette)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .refreshable {
                await store.refreshFeed(incremental: true, showErrorToast: true)
            }
        }
    }

    @ViewBuilder
    private func footerLoader(palette: AppPalette) -> some View {
        if store.isLoadingMoreFeed {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在加载更多…")
                    .font(.footnote)
                    .foregroundStyle(palette.textSecondary)
            }
            .padding(.vertical, 16)
        } else if !store.hasMoreFeed && !store.posts.isEmpty {
            Text("已加载全部结果")
                .font(.caption)
                .foregroundStyle(palette.textMuted)
                .padding(.vertical, 16)
        }
    }

    private func openPost(_ post: NodeSeekerPost) {
        switch store.postOpenMode {
        case .inAppNative:
            selectedPost = post
        case .inAppSafari:
            if let url = post.webURL {
                safariItem = SafariSheetItem(url: url)
            }
        case .externalSafari:
            if let url = post.webURL {
                openURL(url)
            }
        }
    }
}

// MARK: - Local Bookmarks Sheet

struct BookmarksSheetView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var selectedPost: NodeSeekerPost?
    @State private var safariItem: SafariSheetItem?

    var body: some View {
        NavigationStack {
            ZStack {
                StarfieldBackground()

                if store.bookmarkedPosts.isEmpty {
                    ContentUnavailableView(
                        "暂无收藏",
                        systemImage: "bookmark",
                        description: Text("在动态列表长按或帖子详情右上角即可加入本地收藏")
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 11) {
                            ForEach(store.bookmarkedPosts) { post in
                                PostRowView(
                                    post: post,
                                    isBookmarked: true,
                                    onTap: { openBookmark(post) },
                                    onOpenNativeDetail: { selectedPost = post },
                                    onOpenInAppSafari: {
                                        if let url = post.webURL { safariItem = SafariSheetItem(url: url) }
                                    },
                                    onOpenExternalSafari: {
                                        if let url = post.webURL { openURL(url) }
                                    },
                                    onToggleBookmark: { store.toggleBookmark(post) },
                                    onCopyLink: {
                                        if let url = post.webURL {
                                            UIPasteboard.general.string = url.absoluteString
                                            store.showToast("已复制帖子链接")
                                        }
                                    }
                                )
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .navigationTitle("本地收藏 (\(store.bookmarkedPosts.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .navigationDestination(item: $selectedPost) { post in
                PostDetailView(post: post)
                    .environmentObject(store)
            }
            .sheet(item: $safariItem) { item in
                SafariView(url: item.url)
                    .ignoresSafeArea()
            }
        }
    }

    private func openBookmark(_ post: NodeSeekerPost) {
        switch store.postOpenMode {
        case .inAppNative:
            selectedPost = post
        case .inAppSafari:
            if let url = post.webURL { safariItem = SafariSheetItem(url: url) }
        case .externalSafari:
            if let url = post.webURL { openURL(url) }
        }
    }
}
