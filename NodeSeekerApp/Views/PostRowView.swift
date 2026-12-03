import SwiftUI
import UIKit

struct PostRowView: View {
    @Environment(\.colorScheme) private var colorScheme

    let post: NodeSeekerPost
    let isBookmarked: Bool
    let onTap: () -> Void
    let onOpenNativeDetail: () -> Void
    let onOpenInAppSafari: () -> Void
    let onOpenExternalSafari: () -> Void
    let onToggleBookmark: () -> Void
    let onCopyLink: () -> Void

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)

        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                // Header: Title (left) + Signature Nodedaily Blue Category Pill (right)
                HStack(alignment: .top, spacing: 10) {
                    Text(post.title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    categoryBadge(palette: palette)
                }

                // Matched keyword pill row (only when matched by a subscription rule)
                if post.isMatched {
                    HStack(spacing: 6) {
                        matchedBadge(palette: palette)
                        if post.isPushed {
                            Label("已推送", systemImage: "paperplane.fill")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.isDark ? Color(hex: 0x4ADE80) : Color(hex: 0x15803D))
                        }
                    }
                }

                // Memo preview (2 lines, matching Nodedaily muted slate hierarchy with Dynamic Type)
                if !post.cleanMemo.isEmpty {
                    Text(post.cleanMemo)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(2)
                        .lineSpacing(2)
                        .multilineTextAlignment(.leading)
                }

                // Footer: Author left, Nodedaily timestamp ("今天 13:46") right
                HStack(spacing: 8) {
                    Text(post.creator)
                        .font(.caption)
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)

                    if isBookmarked {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.orange)
                    }

                    Spacer(minLength: 8)

                    Text(post.nodedailyTime)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.textMuted)
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                palette.cardSurface,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        post.isMatched ? palette.matchedBorder : palette.cardBorder,
                        lineWidth: post.isMatched ? 1.15 : 1.0
                    )
            )
            .shadow(color: palette.cardShadow, radius: palette.isDark ? 6 : 3, y: 2)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: onOpenNativeDetail) {
                Label("应用内原生阅读", systemImage: "doc.richtext")
            }
            Button(action: onOpenInAppSafari) {
                Label("在内置 Safari 打开", systemImage: "safari")
            }
            Button(action: onOpenExternalSafari) {
                Label("在外部 Safari 打开", systemImage: "arrow.up.right.square")
            }
            Divider()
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

    private func categoryBadge(palette: AppPalette) -> some View {
        Text(post.categoryMeta.label)
            .font(.caption.weight(.medium))
            .foregroundStyle(palette.categoryPillText)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(palette.categoryPillBackground, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(palette.categoryPillBorder, lineWidth: 0.8)
            )
    }

    private func matchedBadge(palette: AppPalette) -> some View {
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
        .foregroundStyle(palette.matchedHighlightText)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(palette.matchedHighlightBg, in: Capsule())
    }
}
