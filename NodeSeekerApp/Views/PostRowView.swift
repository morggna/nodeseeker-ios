import SwiftUI
import UIKit

struct PostRowView: View {
    let post: NodeSeekerPost
    let isBookmarked: Bool
    let onTap: () -> Void
    let onToggleBookmark: () -> Void
    let onOpenExternalSafari: () -> Void
    let onCopyLink: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 9) {
                // Top metadata bar: Category pill + Matched keyword pills + Relative timestamp
                HStack(spacing: 6) {
                    categoryBadge

                    if post.isMatched {
                        matchedBadge
                    }

                    Spacer(minLength: 4)

                    if isBookmarked {
                        Image(systemName: "bookmark.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                    Text(post.relativeTime)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                // Title
                Text(post.title)
                    .font(.system(.headline, design: .default).weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                // Memo preview (2-3 lines)
                if !post.cleanMemo.isEmpty {
                    Text(post.cleanMemo)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }

                // Bottom row: creator + post id + matched keywords detail
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Image(systemName: "person.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(post.creator)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text("#\(post.postId)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)

                    Spacer(minLength: 4)

                    if post.isPushed {
                        Label("已推送", systemImage: "paperplane.fill")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.green)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        post.isMatched ? Color.orange.opacity(0.35) : Color.primary.opacity(0.06),
                        lineWidth: post.isMatched ? 1.2 : 0.8
                    )
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onTap) {
                Label("应用内打开", systemImage: "safari")
            }
            Button(action: onOpenExternalSafari) {
                Label("在 Safari 中打开", systemImage: "arrow.up.right.square")
            }
            Button(action: onToggleBookmark) {
                Label(isBookmarked ? "取消收藏" : "收藏帖子", systemImage: isBookmarked ? "bookmark.slash" : "bookmark")
            }
            Button(action: onCopyLink) {
                Label("复制帖子链接", systemImage: "doc.on.doc")
            }
            if let url = post.webURL {
                ShareLink(item: url, subject: Text(post.title)) {
                    Label("分享链接", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    private var categoryBadge: some View {
        let meta = post.categoryMeta
        return HStack(spacing: 4) {
            Image(systemName: meta.icon)
                .font(.system(size: 10, weight: .semibold))
            Text(meta.label)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(meta.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(meta.color.opacity(0.13), in: Capsule())
    }

    private var matchedBadge: some View {
        let kwText = post.matchedKeywords.isEmpty
            ? "命中订阅"
            : post.matchedKeywords.joined(separator: " · ")
        return HStack(spacing: 3) {
            Image(systemName: "sparkles")
                .font(.system(size: 9, weight: .bold))
            Text(kwText)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Color.orange)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Color.orange.opacity(0.15), in: Capsule())
    }
}
