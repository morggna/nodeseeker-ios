import SwiftUI

// MARK: - Nodedaily Exact Color Palette (Extracted from ns.nouo.net css/theme.css & css/nodedaily-exact.css)

struct AppPalette {
    let isDark: Bool

    // Page & Canvas
    var pageBackground: Color {
        isDark ? Color(hex: 0x0A0A0A) : Color(hex: 0xF7F8FA)
    }

    var elevatedCanvas: Color {
        isDark ? Color(hex: 0x0D111A) : Color(hex: 0xFFFFFF)
    }

    // Cards & Glass Surfaces (--nd-glass: rgba(16, 24, 40, 0.2..0.6), --nd-glass-border: rgba(54, 65, 83, 0.3..0.5))
    var cardSurface: Color {
        isDark ? Color(red: 16/255, green: 24/255, blue: 40/255, opacity: 0.62) : Color(hex: 0xFFFFFF)
    }

    var cardSurfaceOpaque: Color {
        isDark ? Color(hex: 0x101623) : Color(hex: 0xFFFFFF)
    }

    var cardBorder: Color {
        isDark ? Color(red: 54/255, green: 65/255, blue: 83/255, opacity: 0.52) : Color(hex: 0xE5E7EB)
    }

    var cardShadow: Color {
        isDark ? Color.black.opacity(0.35) : Color.black.opacity(0.05)
    }

    // Controls & Search Inputs (--nd-control: rgba(30, 41, 57, 0.6), --nd-control-border: rgba(74, 85, 101, 0.5))
    var controlSurface: Color {
        isDark ? Color(red: 30/255, green: 41/255, blue: 57/255, opacity: 0.65) : Color(hex: 0xFFFFFF)
    }

    var controlBorder: Color {
        isDark ? Color(red: 74/255, green: 85/255, blue: 101/255, opacity: 0.52) : Color(hex: 0xE5E5E5)
    }

    // Typography (--nd-foreground, --nd-muted, --nd-footer-text)
    var textPrimary: Color {
        isDark ? Color(hex: 0xFAFAFA) : Color(hex: 0x0A0A0A)
    }

    var textSecondary: Color {
        isDark ? Color(hex: 0xA1A1A1) : Color(hex: 0x666666)
    }

    var textMuted: Color {
        isDark ? Color(hex: 0x99A1AF) : Color(hex: 0x4A5565)
    }

    var placeholder: Color {
        isDark ? Color(hex: 0x99A1AF) : Color(hex: 0x6A7282)
    }

    // Signature Nodedaily Category Pill (--nd-category-bg/text/border)
    var categoryPillBackground: Color {
        isDark
            ? Color(red: 28/255, green: 57/255, blue: 142/255, opacity: 0.44)
            : Color(red: 219/255, green: 234/255, blue: 254/255, opacity: 0.85)
    }

    var categoryPillText: Color {
        isDark ? Color(hex: 0xBEDBFF) : Color(hex: 0x193CB8)
    }

    var categoryPillBorder: Color {
        isDark
            ? Color(red: 20/255, green: 71/255, blue: 230/255, opacity: 0.52)
            : Color(red: 190/255, green: 219/255, blue: 255/255, opacity: 0.65)
    }

    // Accents & Cosmic Glow (--nd-active, nodedaily-pulse-glow #818CF8)
    var activeBlue: Color {
        isDark ? Color(hex: 0x3B82F6) : Color(hex: 0x2563EB)
    }

    var indigoGlow: Color {
        Color(hex: 0x818CF8)
    }

    /// Filled button background with >= 4.5:1 WCAG AA contrast against white text in both modes.
    var primaryButtonBg: Color {
        isDark ? Color(hex: 0x1D4ED8) : Color(hex: 0x171717)
    }

    var primaryButtonFg: Color {
        Color(hex: 0xFAFAFA)
    }

    var matchedHighlightBg: Color {
        isDark ? Color(hex: 0xF59E0B).opacity(0.18) : Color(hex: 0xD97706).opacity(0.14)
    }

    var matchedHighlightText: Color {
        isDark ? Color(hex: 0xFCD34D) : Color(hex: 0xB45309)
    }

    var matchedBorder: Color {
        isDark ? Color(hex: 0xF59E0B).opacity(0.45) : Color(hex: 0xD97706).opacity(0.38)
    }

    var divider: Color {
        isDark ? Color(red: 54/255, green: 65/255, blue: 83/255, opacity: 0.35) : Color(hex: 0xE5E7EB)
    }

    var barBackground: Color {
        isDark ? Color(red: 10/255, green: 14/255, blue: 23/255, opacity: 0.92) : Color.white.opacity(0.92)
    }
}

enum AppTheme {
    static func palette(for colorScheme: ColorScheme) -> AppPalette {
        AppPalette(isDark: colorScheme == .dark)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }
}

// MARK: - Exact Nodedaily Rocket-"A" + Flame Vector Shape (from SG-Oracle favicon.svg viewBox 0 0 128 128)

struct NodedailyLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let scale = side / 128.0
        let dx = rect.minX + (rect.width - side) * 0.5
        let dy = rect.minY + (rect.height - side) * 0.5

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: dx + x * scale, y: dy + y * scale)
        }

        var p = Path()
        // Upper Rocket-"A" hull
        p.move(to: pt(50.40, 78.50))
        p.addCurve(to: pt(21.90, 85.40), control1: pt(40.54, 78.90), control2: pt(30.85, 81.25))
        p.addLine(to: pt(46.10, 19.70))
        p.addCurve(to: pt(49.50, 16.50), control1: pt(46.80, 17.70), control2: pt(48.00, 16.50))
        p.addLine(to: pt(78.50, 16.50))
        p.addCurve(to: pt(81.90, 19.70), control1: pt(80.00, 16.50), control2: pt(81.20, 17.70))
        p.addLine(to: pt(106.10, 85.40))
        p.addCurve(to: pt(77.60, 78.40), control1: pt(106.10, 85.40), control2: pt(94.50, 78.40))
        p.addLine(to: pt(67.00, 45.50))
        p.addCurve(to: pt(64.10, 42.70), control1: pt(66.60, 43.80), control2: pt(65.40, 42.70))
        p.addCurve(to: pt(61.20, 45.40), control1: pt(62.80, 42.70), control2: pt(61.60, 43.80))
        p.addLine(to: pt(50.40, 78.50))
        p.closeSubpath()

        // Lower Rocket flame plume
        p.move(to: pt(45.10, 86.50))
        p.addCurve(to: pt(49.30, 106.70), control1: pt(43.10, 93.10), control2: pt(44.50, 102.30))
        p.addCurve(to: pt(49.50, 106.00), control1: pt(49.36, 106.47), control2: pt(49.43, 106.23))
        p.addCurve(to: pt(55.20, 101.50), control1: pt(50.00, 103.28), control2: pt(52.44, 101.35))
        p.addCurve(to: pt(59.90, 106.20), control1: pt(58.00, 101.60), control2: pt(59.50, 103.00))
        p.addCurve(to: pt(60.10, 109.70), control1: pt(60.10, 107.30), control2: pt(60.10, 108.50))
        p.addLine(to: pt(60.10, 110.10))
        p.addCurve(to: pt(62.30, 117.50), control1: pt(60.10, 112.80), control2: pt(60.80, 115.30))
        p.addCurve(to: pt(68.00, 122.40), control1: pt(63.68, 119.66), control2: pt(65.66, 121.36))
        p.addLine(to: pt(68.00, 122.10))
        p.addLine(to: pt(67.80, 121.80))
        p.addCurve(to: pt(72.20, 109.00), control1: pt(66.00, 116.20), control2: pt(67.30, 112.30))
        p.addLine(to: pt(73.70, 108.00))
        p.addCurve(to: pt(76.90, 105.80), control1: pt(74.79, 107.30), control2: pt(75.85, 106.56))
        p.addCurve(to: pt(83.70, 94.40), control1: pt(80.71, 103.16), control2: pt(83.19, 99.01))
        p.addCurve(to: pt(83.10, 88.40), control1: pt(84.00, 92.40), control2: pt(83.80, 90.40))
        p.addLine(to: pt(82.30, 89.00))
        p.addLine(to: pt(80.70, 90.00))
        p.addCurve(to: pt(58.30, 92.70), control1: pt(73.70, 93.21), control2: pt(65.87, 94.15))
        p.addCurve(to: pt(45.10, 86.50), control1: pt(53.30, 92.00), control2: pt(48.60, 90.70))
        p.closeSubpath()

        return p
    }
}

struct BrandLogoView: View {
    @Environment(\.colorScheme) private var colorScheme
    var size: CGFloat = 28
    var showBadgeContainer: Bool = false

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)
        if showBadgeContainer {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(
                        palette.isDark
                            ? Color(hex: 0x0D1322)
                            : Color(hex: 0xFFFFFF)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                            .strokeBorder(
                                palette.isDark
                                    ? palette.indigoGlow.opacity(0.35)
                                    : palette.cardBorder,
                                lineWidth: 1
                            )
                    )
                    .shadow(
                        color: palette.isDark ? palette.indigoGlow.opacity(0.28) : Color.black.opacity(0.08),
                        radius: palette.isDark ? 12 : 6,
                        y: palette.isDark ? 0 : 2
                    )
                NodedailyLogoShape()
                    .fill(palette.textPrimary)
                    .frame(width: size * 0.74, height: size * 0.74)
            }
            .frame(width: size, height: size)
        } else {
            NodedailyLogoShape()
                .fill(palette.textPrimary)
                .frame(width: size, height: size)
        }
    }
}

// MARK: - GPU-Friendly Nodedaily Starfield Background (Dark Mode Cosmic Canvas / Crisp Light Surface)

private struct StarSpec: Sendable {
    let x: Double
    let y: Double
    let radius: Double
    let baseAlpha: Double
    let vx: Double
    let vy: Double
    let phase: Double
    let blueTinted: Bool
}

struct StarfieldBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let stars: [StarSpec] = {
        var seed: UInt64 = 0x5EED_2026_1203
        func nextUnit() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }
        return (0 ..< 64).map { _ in
            StarSpec(
                x: nextUnit(),
                y: nextUnit(),
                radius: 0.7 + nextUnit() * 1.15,
                baseAlpha: 0.22 + nextUnit() * 0.58,
                vx: (nextUnit() - 0.5) * 0.0032,
                vy: (nextUnit() - 0.5) * 0.0028,
                phase: nextUnit() * .pi * 2,
                blueTinted: nextUnit() > 0.72
            )
        }
    }()

    var body: some View {
        let palette = AppTheme.palette(for: colorScheme)
        ZStack {
            palette.pageBackground
                .ignoresSafeArea()

            if palette.isDark {
                // Subtle cosmic blue/indigo ambient halo matching nodedaily-pulse-glow (#818CF8 / #3080FF)
                RadialGradient(
                    colors: [
                        palette.indigoGlow.opacity(0.14),
                        palette.activeBlue.opacity(0.06),
                        Color.clear,
                    ],
                    center: .top,
                    startRadius: 20,
                    endRadius: 480
                )
                .ignoresSafeArea()

                if reduceMotion {
                    staticStarsCanvas
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        Canvas(rendersAsynchronously: true) { ctx, size in
                            drawStars(in: ctx, size: size, time: t)
                        }
                        .ignoresSafeArea()
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    private var staticStarsCanvas: some View {
        Canvas { ctx, size in
            drawStars(in: ctx, size: size, time: 0)
        }
        .ignoresSafeArea()
    }

    private func drawStars(in ctx: GraphicsContext, size: CGSize, time: TimeInterval) {
        let w = max(1, size.width)
        let h = max(1, size.height)
        for s in Self.stars {
            let nx = (s.x + s.vx * time).truncatingRemainder(dividingBy: 1.0)
            let ny = (s.y + s.vy * time).truncatingRemainder(dividingBy: 1.0)
            let px = (nx < 0 ? nx + 1.0 : nx) * w
            let py = (ny < 0 ? ny + 1.0 : ny) * h
            let twinkle = time == 0 ? 1.0 : (0.76 + 0.24 * sin(time * 0.9 + s.phase))
            let alpha = s.baseAlpha * twinkle
            let rect = CGRect(x: px - s.radius, y: py - s.radius, width: s.radius * 2, height: s.radius * 2)
            let color = s.blueTinted
                ? Color(hex: 0xBEDBFF, opacity: alpha)
                : Color.white.opacity(alpha)
            ctx.fill(Path(ellipseIn: rect), with: .color(color))
        }
    }
}

// MARK: - Quick 1-Tap Appearance Menu Button (System / Light / Dark)

struct ThemeModeMenuButton: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Menu {
            ForEach(AppearanceMode.allCases) { mode in
                Button {
                    store.appearanceMode = mode
                } label: {
                    Label(mode.label, systemImage: store.appearanceMode == mode ? "checkmark" : mode.iconName)
                }
            }
        } label: {
            Image(systemName: colorScheme == .dark ? "sun.max" : "moon.stars")
                .font(.system(size: 16, weight: .medium))
        }
        .accessibilityLabel("切换亮暗色模式")
    }
}
