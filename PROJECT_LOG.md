# NodeSeeker iOS — Project Log

## Architecture & Conventions
- Mirrors `/home/claude/MONA/blinko-ios`:
  - Bundle ID: `net.nouo.nodeseeker` (`bundleIdPrefix: net.nouo`)
  - Deployment Target: `iOS 17.0`, `SWIFT_VERSION: 5.0`, zero third-party SPM dependencies
  - XcodeGen (`project.yml`) + GitHub Actions `macos-latest` unsigned `.ipa` packaging (`.github/workflows/ios-unsigned.yml`)
  - GitHub repository: `morggna/nodeseeker-ios` (`PUBLIC`, matching `morggna/blinko-ios`)
- Backend API compatibility verified against live `https://ns.nouo.net` (`SG-Oracle` `/opt/docker/nodeseeker/ui/current/dist/server.js`) and future upgraded contract:
  - `POST /auth/login`: decodes both top-level `{ sessionId, user }` and `data`-nested `{ data: { sessionId, user } }`.
  - `GET /auth/me` with graceful 404/405 fallback to `POST /auth/verify`.
  - `POST /auth/change-password`: sends `{ token, oldPassword, currentPassword, newPassword }` + `Authorization: Bearer <sessionId>`.
  - `GET /api/posts`: sends `skipCount=1`, `cursor`, `page`, `sinceId`, `pushStatusIn=1,3` (matched-only), `X-NodeSeeker-Search-Intent: enter-v6` when `search` is non-empty.
  - `POST /api/push/test-bark`: calls server endpoint first, falls back to direct HTTPS Bark POST (without leaking NodeSeeker Bearer token) when server returns 404/405.
  - `POST /api/scheduler/rss/run` with fallback to `POST /api/rss/fetch`.
  - `BGAppRefreshTask` (`net.nouo.nodeseeker.refresh`) + `UNUserNotificationCenter` local notifications for newly matched posts.

## Verified Build & Artifacts
- **GitHub Repository**: `https://github.com/morggna/nodeseeker-ios` (`PUBLIC`, `main`)
- **Verified Commit**: `785e633a117b1fbe64d30d3022f4a5f681a7dfa0` (v1.1.0 build 2 — exact Nodedaily Light/Dark theme + dual AppIcon + native `PostDetailView`)
- **GitHub Actions Run**: `#47047197223` (`https://github.com/morggna/nodeseeker-ios/actions/runs/47047197223`) — `success` (1m14s on `macos-latest`)
- **Artifact**: `NodeSeeker-1.1.0-785e633-unsigned` (`NodeSeeker-1.1.0-785e633-unsigned.ipa`, `2,210,198` bytes / `2.2 MB`)
- **Local Download**: `/home/claude/MONA/nodeseeker-ios/dist/NodeSeeker-1.1.0-785e633-unsigned/NodeSeeker-1.1.0-785e633-unsigned.ipa`
- **SHA256**: `af7b938260b0a8fd7c5e9ffdb4a61c255932dc305c561241bef74439059acc55`
- **Bundle Contents Verified**: `Payload/NodeSeeker.app/NodeSeeker` (`1,499,248` bytes), `Info.plist` (`1.1.0` / build `2`), `Assets.car` (`1,669,192` bytes, Light + Dark AppIcon), `AppIcon60x60@2x.png`, `AppIcon76x76@2x~ipad.png`, `PkgInfo`

## Extracted Nodedaily Design Tokens (`SG-Oracle` `css/theme.css` + `css/nodedaily-exact.css` + `favicon.svg`)
- **Dark Mode (`[data-theme="dark"]`)**: page `#0A0A0A`, glass card `rgba(16, 24, 40, 0.62)` / opaque `#101623`, border `rgba(54, 65, 83, 0.52)` (`#364153`), control `rgba(30, 41, 57, 0.65)` / border `rgba(74, 85, 101, 0.52)`, foreground `#FAFAFA`, secondary `#A1A1A1`, muted `#99A1AF`, category pill `rgba(28, 57, 142, 0.44)` / text `#BEDBFF` / border `rgba(20, 71, 230, 0.52)`, accent `#3B82F6`, WCAG AA button `#1D4ED8`, cosmic glow `#818CF8`, starfield `#FFFFFF`.
- **Light Mode (`:root`)**: page `#F7F8FA`, card `#FFFFFF`, border `#E5E7EB`, foreground `#0A0A0A`, secondary `#666666`, muted `#4A5565`, category pill `rgba(219, 234, 254, 0.85)` / text `#193CB8` / border `rgba(190, 219, 255, 0.65)`, accent `#2563EB`, primary button `#171717`.
- **Brand Icon**: exact `favicon.svg` rocket-"A" + flame (`viewBox="0 0 128 128"`) rendered into dual Light (`AppIcon.png`) + Dark (`AppIcon-Dark.png`) 1024×1024 RGB PNGs and native SwiftUI `NodedailyLogoShape`.

## Changelog
- **2026-12-03**:
  - **v1.0.0 (`12d78b0` / Run `47041722686`)**: Initial SwiftUI client scaffolded, full parity with live SG-Oracle `20261203T051023Z` (masked Bark secrets, `rssTask` scheduler, `change-password`).
  - **v1.1.0 (`e3470df` -> `785e633` / Run `47047197223`)**: Replicated exact Nodedaily Light & Dark starry aesthetic (`AppTheme.swift`, `StarfieldBackground`, `NodedailyLogoShape`, dual Light/Dark 1024×1024 AppIcon, 1-tap theme toggle, System default); added native pushed `PostDetailView` (Native Reader + persistent embedded `WKWebView` with trusted HTTPS origin allowlist, `PostHTMLFetcher` 1.5MB bounded parser, 3-way `PostOpenMode` preference); cleared all High & Medium reviewer (`GPT-6.2 Astra`) findings; verified green macOS CI build and downloaded/checksummed `.ipa`.
