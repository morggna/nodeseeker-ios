import SwiftUI
import UIKit

struct FeedView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL

    @State private var searchText = ""
    @State private var safariItem: SafariSheetItem?
    @State private var showBookmarksSheet = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar
                Divider().opacity(0.45)

                if !store.searchHistory.isEmpty && !searchText.isEmpty && searchText != store.activeSearchQuery {
                    searchHistoryStrip
                }

                contentBody
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("动态")
            .navigationBarTitleDisplayMode(.large)
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "输入关键词后按回车搜索 (FTS5)"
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
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showBookmarksSheet = true
                    } label: {
                        Image(systemName: store.bookmarkedPosts.isEmpty ? "bookmark" : "bookmark.fill")
                    }
                    .accessibilityLabel("本地收藏")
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
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            store.matchedOnly ? Color.orange.opacity(0.18) : Color.secondary.opacity(0.12),
                            in: Capsule()
                        )
                        .foregroundStyle(store.matchedOnly ? Color.orange : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(item: $safariItem) { item in
                SafariView(url: item.url)
                    .ignoresSafeArea()
            }
            .sheet(isPresented: $showBookmarksSheet) {
                BookmarksSheetView(onOpenPost: openPost)
                    .environmentObject(store)
            }
        }
    }

    // MARK: - Filter Bar

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "全部", slug: nil, tint: .accentColor)
                ForEach(store.availableCategories) { meta in
                    categoryChip(title: meta.label, slug: meta.slug, tint: meta.color)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func categoryChip(title: String, slug: String?, tint: Color) -> some View {
        let isSelected = store.selectedCategory == slug
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            store.applyFeedFilter(category: slug)
        } label: {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? .white : .primary)
                .padding(.horizontal, 13)
                .padding(.vertical, 6.5)
                .background(
                    isSelected ? tint : Color(uiColor: .secondarySystemGroupedBackground),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isSelected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }

    private var searchHistoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("历史:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                        .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                }
                Button("清空") {
                    store.clearSearchHistory()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    // MARK: - Feed Content

    @ViewBuilder
    private var contentBody: some View {
        if store.isLoadingFeed && store.posts.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在拉取最新帖子…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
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
                LazyVStack(spacing: 10) {
                    if !store.searchHistory.isEmpty && store.activeSearchQuery.isEmpty && searchText.isEmpty {
                        // Subtle quick history row only when user wants fast access? Keep feed clean!
                        EmptyView()
                    }

                    ForEach(store.posts) { post in
                        PostRowView(
                            post: post,
                            isBookmarked: store.isBookmarked(post),
                            onTap: { openPost(post) },
                            onToggleBookmark: { store.toggleBookmark(post) },
                            onOpenExternalSafari: {
                                if let url = post.webURL { openURL(url) }
                            },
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

                    footerLoader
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
    private var footerLoader: some View {
        if store.isLoadingMoreFeed {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在加载更多…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 16)
        } else if !store.hasMoreFeed && !store.posts.isEmpty {
            Text("已加载全部结果")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.vertical, 16)
        }
    }

    private func openPost(_ post: NodeSeekerPost) {
        guard let url = post.webURL else { return }
        if store.openInExternalSafari {
            openURL(url)
        } else {
            safariItem = SafariSheetItem(url: url)
        }
    }
}

// MARK: - Local Bookmarks Sheet

struct BookmarksSheetView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let onOpenPost: (NodeSeekerPost) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if store.bookmarkedPosts.isEmpty {
                    ContentUnavailableView(
                        "暂无收藏",
                        systemImage: "bookmark",
                        description: Text("在动态列表中长按任意帖子即可加入本地收藏")
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(store.bookmarkedPosts) { post in
                                PostRowView(
                                    post: post,
                                    isBookmarked: true,
                                    onTap: {
                                        dismiss()
                                        onOpenPost(post)
                                    },
                                    onToggleBookmark: { store.toggleBookmark(post) },
                                    onOpenExternalSafari: {
                                        if let url = post.webURL { openURL(url) }
                                    },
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
                    .background(Color(uiColor: .systemGroupedBackground))
                }
            }
            .navigationTitle("本地收藏 (\(store.bookmarkedPosts.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
