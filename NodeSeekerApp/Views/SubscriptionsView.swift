import SwiftUI
import UIKit

struct SubscriptionsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var showCreateSheet = false
    @State private var editingSubscription: KeywordSubscription?
    @State private var viewingMatchesFor: KeywordSubscription?

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        NavigationStack {
            ZStack {
                StarfieldBackground()

                Group {
                    if store.isLoadingSubscriptions && store.subscriptions.isEmpty {
                        ProgressView("加载订阅规则…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if store.subscriptions.isEmpty {
                        ContentUnavailableView {
                            Label("暂无关键词订阅", systemImage: "bell.slash")
                        } description: {
                            Text("创建关键词、板块或作者监控规则，新帖命中时自动高亮与推送")
                        } actions: {
                            Button("新建规则") {
                                showCreateSheet = true
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    } else {
                        List {
                            Section {
                                ForEach(store.subscriptions) { sub in
                                    Button {
                                        viewingMatchesFor = sub
                                    } label: {
                                        subscriptionRow(sub, palette: palette)
                                    }
                                    .buttonStyle(.plain)
                                    .listRowBackground(palette.cardSurfaceOpaque)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(role: .destructive) {
                                            Task { await store.deleteSubscription(sub) }
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }

                                        Button {
                                            editingSubscription = sub
                                        } label: {
                                            Label("编辑", systemImage: "pencil")
                                        }
                                        .tint(palette.activeBlue)
                                    }
                                }
                            } header: {
                                Text("共 \(store.subscriptions.count) 条规则 · 点击查看命中帖子")
                            } footer: {
                                Text("同一规则内填写多个关键词时为“同时包含（AND）”匹配；左滑可编辑或删除。")
                            }
                        }
                        .listStyle(.insetGrouped)
                        .scrollContentBackground(.hidden)
                        .refreshable {
                            await store.refreshSubscriptions(showErrorToast: true)
                        }
                    }
                }
            }
            .navigationTitle("订阅")
            .toolbarBackground(palette.barBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCreateSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建订阅规则")
                }
            }
            .sheet(isPresented: $showCreateSheet) {
                SubscriptionEditorSheet(editing: nil)
                    .environmentObject(store)
            }
            .sheet(item: $editingSubscription) { sub in
                SubscriptionEditorSheet(editing: sub)
                    .environmentObject(store)
            }
            .sheet(item: $viewingMatchesFor) { sub in
                SubscriptionMatchesSheet(subscription: sub)
                    .environmentObject(store)
            }
        }
    }

    private func subscriptionRow(_ sub: KeywordSubscription, palette: AppPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                if !sub.keywords.isEmpty {
                    ForEach(Array(sub.keywords.enumerated()), id: \.offset) { idx, kw in
                        if idx > 0 {
                            Text("+")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(palette.textMuted)
                        }
                        Text(kw)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.categoryPillText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(palette.categoryPillBackground, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.categoryPillBorder, lineWidth: 0.7))
                    }
                } else {
                    Text(sub.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                }

                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textMuted)
            }

            HStack(spacing: 8) {
                if let cat = sub.category, !cat.isEmpty {
                    let meta = CategoryCatalog.meta(for: cat)
                    Label(meta.label, systemImage: meta.icon)
                        .font(.caption)
                        .foregroundStyle(palette.categoryPillText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(palette.categoryPillBackground, in: Capsule())
                }
                if let creator = sub.creator, !creator.isEmpty {
                    Label("@\(creator)", systemImage: "person.fill")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(palette.controlSurface, in: Capsule())
                }
                Spacer()
                if let created = sub.createdAt {
                    Text(NodeSeekerDateParser.relativeString(from: created))
                        .font(.caption2)
                        .foregroundStyle(palette.textMuted)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Rule Editor Sheet

struct SubscriptionEditorSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let editing: KeywordSubscription?

    @State private var draft: SubscriptionDraft
    @State private var isSaving = false
    @State private var errorText: String?

    init(editing: KeywordSubscription?) {
        self.editing = editing
        _draft = State(initialValue: editing.map(SubscriptionDraft.init(from:)) ?? SubscriptionDraft())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("关键词 1（如: 瓦工 / 搬瓦工 / DMIT）", text: $draft.keyword1)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("关键词 2（可选，与关键词 1 同时满足）", text: $draft.keyword2)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("关键词 3（可选）", text: $draft.keyword3)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("关键词条件（AND 组合）")
                } footer: {
                    Text("最多支持 3 个关键词同时匹配（不区分大小写）。也可留空关键词，仅按板块或作者监控。")
                }

                Section("附加过滤条件（可选）") {
                    Picker("限定板块", selection: $draft.category) {
                        Text("不限板块").tag("")
                        ForEach(store.availableCategories) { meta in
                            Text("\(meta.label) (\(meta.slug))").tag(meta.slug)
                        }
                    }

                    TextField("限定作者用户名（可选）", text: $draft.creator)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(editing == nil ? "新建订阅规则" : "编辑订阅规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        save()
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text("保存").fontWeight(.semibold)
                        }
                    }
                    .disabled(!draft.isValid || isSaving)
                }
            }
        }
    }

    private func save() {
        guard draft.isValid, !isSaving else { return }
        errorText = nil
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await store.saveSubscription(editingId: editing?.id, draft: draft)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

// MARK: - Matched Posts Quick View (GET /api/posts?subId=...)

struct SubscriptionMatchesSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let subscription: KeywordSubscription

    @State private var posts: [NodeSeekerPost] = []
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var hasMore = true
    @State private var page = 1
    @State private var cursor: String?
    @State private var requestGen: UInt64 = 0
    @State private var errorText: String?
    @State private var selectedPost: NodeSeekerPost?
    @State private var safariItem: SafariSheetItem?

    var body: some View {
        NavigationStack {
            ZStack {
                StarfieldBackground()

                Group {
                    if isLoading && posts.isEmpty {
                        ProgressView("查询命中帖子…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let errorText, posts.isEmpty {
                        ContentUnavailableView {
                            Label("加载失败", systemImage: "exclamationmark.triangle")
                        } description: {
                            Text(errorText)
                        } actions: {
                            Button("重试") { Task { await loadInitial() } }
                                .buttonStyle(.borderedProminent)
                        }
                    } else if posts.isEmpty {
                        ContentUnavailableView(
                            "暂无命中帖子",
                            systemImage: "sparkles",
                            description: Text("目前尚未匹配到符合“\(subscription.displayTitle)”的帖子")
                        )
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 11) {
                                ForEach(posts) { post in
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
                                        if hasMore && !isLoadingMore && post.id == posts.last?.id {
                                            await loadMore()
                                        }
                                    }
                                }
                                if isLoadingMore {
                                    ProgressView()
                                        .padding(.vertical, 14)
                                }
                            }
                            .padding(14)
                        }
                        .refreshable {
                            await loadInitial()
                        }
                    }
                }
            }
            .navigationTitle(subscription.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await loadInitial()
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

    private func loadInitial() async {
        guard let session = store.session else { return }
        let sGen = store.sessionGeneration
        requestGen &+= 1
        let rGen = requestGen
        isLoadingMore = false
        isLoading = true
        errorText = nil
        defer {
            if rGen == requestGen {
                isLoading = false
            }
        }
        do {
            let resp = try await store.api.fetchPosts(
                session: session,
                limit: 30,
                page: 1,
                subId: subscription.id
            )
            guard sGen == store.sessionGeneration, rGen == requestGen else { return }
            posts = resp.posts
            page = 1
            cursor = resp.nextCursor
            hasMore = resp.hasMore
        } catch {
            guard sGen == store.sessionGeneration, rGen == requestGen else { return }
            errorText = error.localizedDescription
            store.handleError(error, expectedGeneration: sGen, showToastOnRoot: false)
        }
    }

    private func loadMore() async {
        guard let session = store.session, hasMore, !isLoading, !isLoadingMore else { return }
        let sGen = store.sessionGeneration
        let rGen = requestGen
        isLoadingMore = true
        defer {
            if rGen == requestGen {
                isLoadingMore = false
            }
        }
        do {
            let nextPage = page + 1
            let resp = try await store.api.fetchPosts(
                session: session,
                limit: 30,
                page: nextPage,
                cursor: cursor,
                subId: subscription.id
            )
            guard sGen == store.sessionGeneration, rGen == requestGen else { return }
            let existing = Set(posts.map(\.id))
            let newItems = resp.posts.filter { !existing.contains($0.id) }
            posts.append(contentsOf: newItems)
            page = nextPage
            cursor = resp.nextCursor
            hasMore = resp.hasMore && !newItems.isEmpty
        } catch {
            guard sGen == store.sessionGeneration, rGen == requestGen else { return }
            store.handleError(error, expectedGeneration: sGen)
        }
    }

    private func openPost(_ post: NodeSeekerPost) {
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
