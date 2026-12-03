import Darwin
import ImageIO
import SwiftUI
import UIKit

// MARK: - Image Loading Profiles & Public-Address Validation

enum ImageLoadProfile: String, Sendable {
    case avatar
    case inlineImage
    case lightbox

    var maxBytes: Int {
        switch self {
        case .avatar: return 2 * 1024 * 1024
        case .inlineImage: return 8 * 1024 * 1024
        case .lightbox: return 10 * 1024 * 1024
        }
    }

    var maxPixelDimension: Int {
        switch self {
        case .avatar: return 160
        case .inlineImage: return 1080
        case .lightbox: return 2400
        }
    }

    var restrictToNodeSeekHosts: Bool {
        self == .avatar
    }
}

enum PublicNetworkGuard {
    private static let firstPartyImageDomains: [String] = [
        "nodeseek.com",
        "nodeseek.cc",
    ]

    /// Individually vetted single-operator public image CDN hosts (excludes multi-tenant worker/pages/bucket platforms).
    private static let vettedThirdPartyImageHosts: Set<String> = [
        "i.imgur.com",
        "s2.loli.net",
        "i.ibb.co",
        "i.postimg.cc",
        "files.catbox.moe",
        "telegra.ph",
        "pic.imgdb.cn",
    ]

    static func isNodeSeekHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "nodeseek.com" || lower.hasSuffix(".nodeseek.com")
    }

    static func isTrustedAutoImageHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        if firstPartyImageDomains.contains(where: { lower == $0 || lower.hasSuffix(".\($0)") }) {
            return true
        }
        return vettedThirdPartyImageHosts.contains(lower)
    }

    static func isAllowedURL(_ url: URL, restrictToNodeSeek: Bool, requireTrustedAutoImageHost: Bool = false) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "https",
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased(),
              !host.isEmpty
        else { return false }

        if restrictToNodeSeek {
            return isNodeSeekHost(host)
        }
        if requireTrustedAutoImageHost {
            return isTrustedAutoImageHost(host)
        }
        return !isObviouslyNonPublicHostName(host)
    }

    static func isObviouslyNonPublicHostName(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h.isEmpty
            || h == "localhost"
            || h.hasSuffix(".localhost")
            || h.hasSuffix(".local")
            || h.hasSuffix(".internal") {
            return true
        }
        // Check IPv4 / IPv6 literals directly
        var addr4 = in_addr()
        if inet_pton(AF_INET, h, &addr4) == 1 {
            return !isPublicIPv4(UInt32(bigEndian: addr4.s_addr))
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, h, &addr6) == 1 {
            return !isPublicIPv6(addr6)
        }
        return false
    }

    private static func isPublicIPv4(_ ip: UInt32) -> Bool {
        let b0 = (ip >> 24) & 0xFF
        let b1 = (ip >> 16) & 0xFF
        // 0.0.0.0/8, 10.0.0.0/8, 127.0.0.0/8
        if b0 == 0 || b0 == 10 || b0 == 127 { return false }
        // 100.64.0.0/10 (CGNAT)
        if b0 == 100 && (b1 & 0xC0) == 64 { return false }
        // 169.254.0.0/16 (link-local)
        if b0 == 169 && b1 == 254 { return false }
        // 172.16.0.0/12
        if b0 == 172 && (16 ... 31).contains(b1) { return false }
        // 192.168.0.0/16
        if b0 == 192 && b1 == 168 { return false }
        // 192.0.0.0/24, 192.0.2.0/24, 198.18.0.0/15, 224.0.0.0/4+, broadcast
        if b0 == 198 && (b1 == 18 || b1 == 19) { return false }
        if b0 >= 224 { return false }
        return true
    }

    private static func isPublicIPv6(_ addr: in6_addr) -> Bool {
        let bytes: [UInt8] = withUnsafeBytes(of: addr) { Array($0) }
        guard bytes.count == 16 else { return false }

        // Unspecified :: or loopback ::1
        let prefix15Zero = bytes[0 ..< 15].allSatisfy { $0 == 0 }
        if prefix15Zero && (bytes[15] == 0 || bytes[15] == 1) { return false }

        // IPv4-mapped ::ffff:a.b.c.d
        if bytes[0 ..< 10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let v4 = (UInt32(bytes[12]) << 24)
                | (UInt32(bytes[13]) << 16)
                | (UInt32(bytes[14]) << 8)
                | UInt32(bytes[15])
            return isPublicIPv4(v4)
        }

        // Unique local fc00::/7, link-local fe80::/10, multicast ff00::/8
        if (bytes[0] & 0xFE) == 0xFC { return false }
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return false }
        if bytes[0] == 0xFF { return false }
        // Documentation 2001:db8::/32
        if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8 { return false }

        return true
    }
}

// MARK: - Redirect Guard (Re-validates Public Host + Scopes Referer on Every Hop)

private final class PublicImageRedirectDelegate: NSObject, URLSessionTaskDelegate {
    private let restrictToNodeSeek: Bool

    init(restrictToNodeSeek: Bool) {
        self.restrictToNodeSeek = restrictToNodeSeek
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let nextURL = request.url,
              let host = nextURL.host?.lowercased(),
              PublicNetworkGuard.isAllowedURL(
                  nextURL,
                  restrictToNodeSeek: restrictToNodeSeek,
                  requireTrustedAutoImageHost: true
              )
        else {
            completionHandler(nil)
            return
        }

        var sanitized = request
        if PublicNetworkGuard.isNodeSeekHost(host) {
            sanitized.setValue("https://www.nodeseek.com/", forHTTPHeaderField: "Referer")
        } else {
            sanitized.setValue(nil, forHTTPHeaderField: "Referer")
        }
        completionHandler(sanitized)
    }
}

// MARK: - Bounded, Downsampled, Waiter-Aware Remote Image Loader

actor RemoteImageLoader {
    static let shared = RemoteImageLoader()

    private static let maxSourcePixels = 36_000_000 // 36 MP decompression bomb guard
    private static let maxSourceEdge = 12_000
    private static let maxConcurrentDownloads = 4

    private final class InFlightEntry {
        let task: Task<UIImage?, Never>
        var waiterIDs: Set<UUID> = []
        init(task: Task<UIImage?, Never>) {
            self.task = task
        }
    }

    private enum WaiterState {
        case pending
        case cancelled
        case queued(CheckedContinuation<Bool, Never>)
    }

    private let cache = NSCache<NSString, UIImage>()
    private let avatarSession: URLSession
    private let generalSession: URLSession
    private let avatarRedirectDelegate = PublicImageRedirectDelegate(restrictToNodeSeek: true)
    private let generalRedirectDelegate = PublicImageRedirectDelegate(restrictToNodeSeek: false)
    private var inFlight: [String: InFlightEntry] = [:]
    private var cacheGeneration: UInt64 = 0
    private var activeDownloadCount = 0
    private var downloadWaitQueue: [UUID] = []
    private var pendingWaiters: [UUID: WaiterState] = [:]

    private init() {
        cache.countLimit = 120
        cache.totalCostLimit = 32 * 1024 * 1024

        let sharedCache = URLCache(memoryCapacity: 12 * 1024 * 1024, diskCapacity: 60 * 1024 * 1024)

        let avatarCfg = Self.makeImageSessionConfiguration(cache: sharedCache)
        avatarSession = URLSession(configuration: avatarCfg, delegate: avatarRedirectDelegate, delegateQueue: nil)

        let generalCfg = Self.makeImageSessionConfiguration(cache: sharedCache)
        generalSession = URLSession(configuration: generalCfg, delegate: generalRedirectDelegate, delegateQueue: nil)
    }

    private static func makeImageSessionConfiguration(cache: URLCache) -> URLSessionConfiguration {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 25
        cfg.urlCache = cache
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpCookieStorage = nil
        return cfg
    }

    func load(url: URL, profile: ImageLoadProfile) async -> UIImage? {
        guard PublicNetworkGuard.isAllowedURL(
            url,
            restrictToNodeSeek: profile.restrictToNodeSeekHosts,
            requireTrustedAutoImageHost: true
        ),
              let host = url.host?.lowercased()
        else { return nil }

        let key = "\(profile.rawValue)|\(url.absoluteString)"
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }

        let gen = cacheGeneration
        let entry: InFlightEntry
        if let existing = inFlight[key] {
            entry = existing
        } else {
            let activeSession = profile.restrictToNodeSeekHosts ? avatarSession : generalSession
            let task = Task<UIImage?, Never> {
                await self.performBoundedDownload(
                    url: url,
                    host: host,
                    profile: profile,
                    session: activeSession
                )
            }
            entry = InFlightEntry(task: task)
            inFlight[key] = entry
        }
        let waiterID = UUID()
        entry.waiterIDs.insert(waiterID)

        let result = await withTaskCancellationHandler {
            await entry.task.value
        } onCancel: {
            Task { await self.releaseWaiter(key: key, entry: entry, waiterID: waiterID) }
        }

        releaseWaiter(key: key, entry: entry, waiterID: waiterID)

        if let image = result, gen == cacheGeneration {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: key as NSString, cost: max(1024, cost))
        }
        return result
    }

    private func performBoundedDownload(
        url: URL,
        host: String,
        profile: ImageLoadProfile,
        session: URLSession
    ) async -> UIImage? {
        let acquired = await acquireDownloadSlot()
        guard acquired else { return nil }
        defer { releaseDownloadSlot() }
        return await Self.downloadAndDownsample(url: url, host: host, profile: profile, session: session)
    }

    private func acquireDownloadSlot() async -> Bool {
        if Task.isCancelled { return false }
        if activeDownloadCount < Self.maxConcurrentDownloads {
            activeDownloadCount += 1
            return true
        }
        let waiterID = UUID()
        pendingWaiters[waiterID] = .pending
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                Task { await self.enqueueDownloadWaiter(id: waiterID, continuation: continuation) }
            }
        } onCancel: {
            Task { await self.cancelQueuedDownload(id: waiterID) }
        }
    }

    private func enqueueDownloadWaiter(id: UUID, continuation: CheckedContinuation<Bool, Never>) {
        guard let state = pendingWaiters.removeValue(forKey: id) else {
            continuation.resume(returning: false)
            return
        }
        if case .cancelled = state {
            continuation.resume(returning: false)
            return
        }
        if Task.isCancelled {
            continuation.resume(returning: false)
            return
        }
        if activeDownloadCount < Self.maxConcurrentDownloads {
            activeDownloadCount += 1
            continuation.resume(returning: true)
            return
        }
        pendingWaiters[id] = .queued(continuation)
        downloadWaitQueue.append(id)
    }

    private func cancelQueuedDownload(id: UUID) {
        guard let state = pendingWaiters[id] else { return }
        switch state {
        case .pending:
            pendingWaiters[id] = .cancelled
        case .cancelled:
            break
        case let .queued(continuation):
            pendingWaiters.removeValue(forKey: id)
            continuation.resume(returning: false)
        }
    }

    private func releaseDownloadSlot() {
        while !downloadWaitQueue.isEmpty {
            let nextID = downloadWaitQueue.removeFirst()
            if case let .queued(continuation)? = pendingWaiters.removeValue(forKey: nextID) {
                continuation.resume(returning: true)
                return
            }
        }
        activeDownloadCount = max(0, activeDownloadCount - 1)
    }

    private func releaseWaiter(key: String, entry: InFlightEntry, waiterID: UUID) {
        guard let current = inFlight[key], current === entry else { return }
        guard entry.waiterIDs.remove(waiterID) != nil else { return }
        if entry.waiterIDs.isEmpty {
            entry.task.cancel()
            inFlight.removeValue(forKey: key)
        }
    }

    func clearAll() {
        cacheGeneration &+= 1
        for (_, entry) in inFlight {
            entry.task.cancel()
        }
        inFlight.removeAll()
        cache.removeAllObjects()
        avatarSession.configuration.urlCache?.removeAllCachedResponses()
        generalSession.configuration.urlCache?.removeAllCachedResponses()
    }

    private static func downloadAndDownsample(
        url: URL,
        host: String,
        profile: ImageLoadProfile,
        session: URLSession
    ) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("image/webp,image/png,image/jpeg,image/*;q=0.8,*/*;q=0.5", forHTTPHeaderField: "Accept")
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        if PublicNetworkGuard.isNodeSeekHost(host) {
            req.setValue("https://www.nodeseek.com/", forHTTPHeaderField: "Referer")
        }

        do {
            let (asyncBytes, resp) = try await session.bytes(for: req)
            guard let http = resp as? HTTPURLResponse,
                  (200 ..< 300).contains(http.statusCode),
                  http.expectedContentLength <= Int64(profile.maxBytes)
            else { return nil }

            var data = Data()
            data.reserveCapacity(min(32768, max(0, Int(http.expectedContentLength))))
            for try await byte in asyncBytes {
                if Task.isCancelled { return nil }
                data.append(byte)
                if data.count > profile.maxBytes {
                    return nil
                }
            }
            guard !data.isEmpty, !Task.isCancelled else { return nil }

            return downsampleSafely(data: data, maxPixelDimension: profile.maxPixelDimension)
        } catch {
            return nil
        }
    }

    /// Inspects image dimensions via Image I/O before decoding, rejects pixel bombs, and downsamples to bounded size.
    private static func downsampleSafely(data: Data, maxPixelDimension: Int) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) else {
            return nil
        }
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              width <= maxSourceEdge, height <= maxSourceEdge,
              width <= maxSourcePixels / max(1, height)
        else {
            return nil
        }

        let targetMax = min(maxPixelDimension, max(width, height))
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMax,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - Reusable Circular Avatar View with Deterministic Monogram Fallback

struct AvatarView: View {
    @Environment(\.colorScheme) private var colorScheme

    let name: String
    let url: URL?
    var size: CGFloat = 34

    @State private var loadedPair: (url: URL, image: UIImage)?

    private static let monogramPalette: [UInt32] = [
        0x2563EB,
        0x4F46E5,
        0x0891B2,
        0x0D9488,
        0x7C3AED,
        0x0284C7,
        0x3B82F6,
        0x6366F1,
    ]

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)
        let matchingImage = (loadedPair?.url == url) ? loadedPair?.image : nil

        ZStack {
            Circle()
                .fill(monogramColor.opacity(palette.isDark ? 0.24 : 0.14))

            if let matchingImage {
                Image(uiImage: matchingImage)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity.animation(.easeIn(duration: 0.18)))
            } else {
                Text(initialLetter)
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.isDark ? Color(hex: 0xE2ECFF) : monogramColor)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
        )
        .task(id: url) {
            guard let url else {
                loadedPair = nil
                return
            }
            if loadedPair?.url != url {
                loadedPair = nil
            }
            let img = await RemoteImageLoader.shared.load(url: url, profile: .avatar)
            if !Task.isCancelled, let img {
                loadedPair = (url, img)
            }
        }
        .onDisappear {
            loadedPair = nil
        }
    }

    private var initialLetter: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    private var monogramColor: Color {
        var hash: UInt64 = 5381
        for scalar in name.unicodeScalars {
            hash = ((hash << 5) &+ hash) &+ UInt64(scalar.value)
        }
        let hex = Self.monogramPalette[Int(hash % UInt64(Self.monogramPalette.count))]
        return Color(hex: hex)
    }
}

// MARK: - Inline Cached Post Image View

struct LightboxImageItem: Identifiable {
    let id = UUID()
    let previewImage: UIImage
    let url: URL
}

struct CachedPostImageView: View {
    @Environment(\.colorScheme) private var colorScheme

    let url: URL
    var allowAutoLoad: Bool = true
    let onTapImage: (UIImage, URL) -> Void
    let onOpenExternalURL: (URL) -> Void

    @State private var loadedPair: (url: URL, image: UIImage)?
    @State private var didFail = false
    @State private var userRequestedURL: URL?

    private var isTrustedAutoHost: Bool {
        PublicNetworkGuard.isAllowedURL(url, restrictToNodeSeek: false, requireTrustedAutoImageHost: true)
    }

    private var shouldAutoLoad: Bool {
        isTrustedAutoHost && (allowAutoLoad || userRequestedURL == url)
    }

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)
        let matchingImage = (loadedPair?.url == url) ? loadedPair?.image : nil

        Group {
            if !isTrustedAutoHost {
                imageActionCard(
                    icon: "photo.badge.arrow.down",
                    title: "外链图片（点击查看）",
                    trailingIcon: "arrow.up.right",
                    palette: palette
                ) {
                    onOpenExternalURL(url)
                }
            } else if !shouldAutoLoad {
                imageActionCard(
                    icon: "photo.on.rectangle.angled",
                    title: "点击加载图片",
                    trailingIcon: "arrow.down.circle",
                    palette: palette
                ) {
                    userRequestedURL = url
                }
            } else if let matchingImage {
                Button {
                    onTapImage(matchingImage, url)
                } label: {
                    Image(uiImage: matchingImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 360)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
            } else if didFail {
                EmptyView()
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.controlSurface)
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
                    .overlay(ProgressView())
            }
        }
        .task(id: "\(url.absoluteString)|\(userRequestedURL == url)") {
            if loadedPair?.url != url {
                loadedPair = nil
            }
            didFail = false
            guard shouldAutoLoad else { return }
            let img = await RemoteImageLoader.shared.load(url: url, profile: .inlineImage)
            if !Task.isCancelled {
                if let img {
                    loadedPair = (url, img)
                } else {
                    didFail = true
                }
            }
        }
        .onDisappear {
            loadedPair = nil
        }
    }

    private func imageActionCard(
        icon: String,
        title: String,
        trailingIcon: String,
        palette: AppPalette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(palette.activeBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text(url.host ?? url.absoluteString)
                        .font(.caption2)
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Image(systemName: trailingIcon)
                    .font(.caption)
                    .foregroundStyle(palette.textMuted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.controlSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(palette.controlBorder, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Fullscreen Zoomable Image Lightbox (Clamped Panning + Hi-Res Upgrade)

struct ImageLightboxView: View {
    @Environment(\.dismiss) private var dismiss

    let item: LightboxImageItem

    @State private var displayImage: UIImage?
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            GeometryReader { proxy in
                Image(uiImage: displayImage ?? item.previewImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let next = lastScale * value
                                scale = min(max(next, 1.0), 4.0)
                                offset = clampedOffset(offset, in: proxy.size, scale: scale)
                            }
                            .onEnded { _ in
                                if scale <= 1.02 {
                                    withAnimation(.spring(response: 0.25)) {
                                        scale = 1.0
                                        lastScale = 1.0
                                        offset = .zero
                                        lastOffset = .zero
                                    }
                                } else {
                                    lastScale = scale
                                    lastOffset = clampedOffset(offset, in: proxy.size, scale: scale)
                                    offset = lastOffset
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                guard scale > 1.01 else { return }
                                let proposed = CGSize(
                                    width: lastOffset.width + value.translation.width,
                                    height: lastOffset.height + value.translation.height
                                )
                                offset = clampedOffset(proposed, in: proxy.size, scale: scale)
                            }
                            .onEnded { _ in
                                if scale > 1.01 {
                                    lastOffset = offset
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            if scale > 1.1 {
                                scale = 1.0
                                lastScale = 1.0
                                offset = .zero
                                lastOffset = .zero
                            } else {
                                scale = 2.4
                                lastScale = 2.4
                                offset = .zero
                                lastOffset = .zero
                            }
                        }
                    }
            }

            HStack(spacing: 12) {
                ShareLink(item: item.url) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                }

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .padding(.top, 16)
            .padding(.trailing, 16)
        }
        .task(id: item.url) {
            if let hiRes = await RemoteImageLoader.shared.load(url: item.url, profile: .lightbox),
               !Task.isCancelled {
                displayImage = hiRes
            }
        }
    }

    private func clampedOffset(_ raw: CGSize, in container: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max(0, (container.width * (scale - 1.0)) * 0.5)
        let maxY = max(0, (container.height * (scale - 1.0)) * 0.5)
        return CGSize(
            width: min(max(raw.width, -maxX), maxX),
            height: min(max(raw.height, -maxY), maxY)
        )
    }
}
