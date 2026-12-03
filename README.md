# NodeSeeker for iOS

A pure native SwiftUI iOS client (`iOS 17+`) for self-hosted [NodeSeeker](https://ns.nouo.net) — zero third-party dependencies, built exclusively with Apple frameworks (`SwiftUI`, `Charts`, `SafariServices`, `Security`, `BackgroundTasks`, `UserNotifications`).

## Features

- **动态 / Feed**:
  - Dynamic NodeSeek category filter chips (`交易` / `测评` / `技术` / `日常` / `情报` / `拼车` / `推广` / `开发` / `曝光` / `问答` 等) + one-tap `仅看命中` toggle.
  - Pull-to-refresh (`sinceId` incremental sync), smooth cursor/page infinite scroll (`skipCount=1`), instant debounced FTS5 search (`X-NodeSeeker-Search-Intent: enter-v6`) with search history, and local bookmarks.
  - Tap opens posts in native **`SFSafariViewController`** (fast native in-app browser with Safari rendering & AutoFill), with optional external Safari mode (to reuse standalone Safari cookies/Passkeys for Cloudflare Challenges) and long-press share/copy/bookmark context menu.
- **订阅 / Alerts**:
  - Full keyword subscription CRUD (`keyword1..3` AND matching + optional category & creator filters), swipe-to-edit/delete, and one-tap matched posts sheet (`GET /api/posts?subId=...`).
- **统计 / Stats**:
  - Native **Swift Charts** dashboard with 4 KPI cards (`总收录帖数` / `今日新帖` / `今日命中` / `订阅规则`), 24-hour posting trend area/bar chart, and category breakdown bar/donut chart across `24h` / `7 天` / `30 天` / `全部`.
- **设置 / Settings**:
  - Secure iOS Keychain session storage (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`), session verification/renewal, password change, and manual RSS fetch trigger.
  - Server RSS & push configuration (polling interval, title-only matching, pause push, **Bark push URL + 1-tap test push**, Telegram Bot status).
  - Opt-in iOS `BGAppRefreshTask` background polling + `UNUserNotificationCenter` local alerts for newly matched posts, plus System/Light/Dark appearance.

## Build & Install Unsigned `.ipa`

### 1. Build via GitHub Actions
Push to `main` or manually trigger **Actions → iOS Unsigned IPA** to compile and package `NodeSeeker-1.0.0-<sha>-unsigned.ipa` on `macos-latest`.

### 2. One-Click Signing & Installation via `sign.nouo.net`
1. Download the `NodeSeeker-1.0.0-<sha>-unsigned.ipa` artifact from GitHub Actions (or `dist/`).
2. Open **[https://sign.nouo.net](https://sign.nouo.net)** (`zsign-web`) in Safari on your iPhone or desktop.
3. Upload the unsigned `.ipa`, choose your signing certificate / provisioning profile, and click **Sign & Install** (OTA) — or sideload directly with TrollStore / AltStore / SideStore.
4. Launch **NodeSeeker**, keep the default server URL `https://ns.nouo.net` (or enter your own HTTPS NodeSeeker URL), and sign in.
