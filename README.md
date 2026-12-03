# NodeSeeker for iOS

A pure native SwiftUI iOS client (`iOS 17+`) for self-hosted [NodeSeeker / Nodedaily](https://ns.nouo.net) — zero third-party dependencies, built exclusively with Apple frameworks (`SwiftUI`, `Charts`, `WebKit`, `SafariServices`, `Security`, `BackgroundTasks`, `UserNotifications`).

## Highlights (v1.1.0)

- **Nodedaily Exact Visual Identity (Light & Dark)**:
  - Replicates `ns.nouo.net`'s exact design tokens: **暗夜星空 (Dark)** cosmic canvas (`#0A0A0A`) with GPU-friendly Canvas starfield + `#818CF8` / `#3080FF` ambient halo, dark slate frosted cards (`rgba(16, 24, 40, 0.62)` + `#364153` border), signature blue category pills (`#1C398E` / `#BEDBFF`), and crisp **浅色模式 (Light)** (`#F7F8FA` / `#FFFFFF` + `#DBEAFE` / `#193CB8` pills).
  - Defaults to **跟随系统 (System)** with a 1-tap Light / Dark / System switcher in the top bar and Settings.
  - **Dual Light & Dark AppIcon** (`1024×1024`): exact Nodedaily rocket-"A" + flame vector silhouette (`#0A0A0A` on crisp light ceramic in Light Mode, `#FAFAFA` on cosmic starry dark in Dark Mode).
- **Native In-App Post Reader (`PostDetailView`)**:
  - Tapping a post pushes a native SwiftUI detail page onto `NavigationStack` (with swipe-back gesture) — showing full metadata and RSS summary immediately, attempting a standard read of the NodeSeek post body & comments natively, and providing a 1-tap **网页原帖** embedded `WKWebView` tab (with persistent cookies for Cloudflare verification, login, and replies) right inside the app.
  - Configurable default tap behavior in Settings: **应用内原生详情（默认）** / **内置 Safari** / **外部 Safari**.
- **Full Monitoring Suite**:
  - **动态 / Feed**: Dynamic category chips (`每日` / `交易` / `测评` / `技术` / `情报` / `拼车` 等), `仅看命中` toggle, `sinceId` pull-to-refresh, cursor/page infinite scroll (`skipCount=1`), explicit Enter FTS5 search (`X-NodeSeeker-Search-Intent: enter-v6`), account-scoped search history & bookmarks.
  - **订阅 / Alerts**: Full keyword rules CRUD (`keyword1..3` AND matching + category/creator filters) and matched posts quick view (`GET /api/posts?subId=...`).
  - **统计 / Stats**: Native **Swift Charts** KPI cards, 24h posting trend area/line/bar chart, and category breakdown bar/donut chart (`24h` / `7 天` / `30 天` / `全部`).
  - **设置 / Settings**: iOS Keychain session storage, masked-secret-safe `GET/PUT /api/config` & `POST /api/push/test-bark`, Telegram/Webhook & RSS scheduler status, opt-in `BGAppRefreshTask` background polling + local notifications.

## Build & Install Unsigned `.ipa`

1. Push to `main` or manually trigger **Actions → iOS Unsigned IPA** to build `NodeSeeker-1.1.0-<sha>-unsigned.ipa` on `macos-latest`.
2. Download the `.ipa` from GitHub Actions (or local `dist/`).
3. Open **[https://sign.nouo.net](https://sign.nouo.net)** (`zsign-web`) to sign and OTA-install (cleanly upgrades over `1.0.0`), or sideload via TrollStore / AltStore / SideStore.
