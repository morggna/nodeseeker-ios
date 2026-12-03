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
- **Verified Commit**: `aff9e75c5f52477a4344d420a14f1fe11b20cc8a`
- **GitHub Actions Run**: `#47039905030` (`https://github.com/morggna/nodeseeker-ios/actions/runs/47039905030`) — `success` (1m02s on `macos-latest`)
- **Artifact**: `NodeSeeker-1.0.0-aff9e75-unsigned` (`NodeSeeker-1.0.0-aff9e75-unsigned.ipa`, `1,763,346` bytes / `1.7 MB`)
- **Local Download**: `/home/claude/MONA/nodeseeker-ios/dist/NodeSeeker-1.0.0-aff9e75-unsigned/NodeSeeker-1.0.0-aff9e75-unsigned.ipa`
- **SHA256**: `ce8ec03721aa271f2dbec2840c40f88c407687ed02f57a97d3c1481bf31804fd`
- **Bundle Contents Verified**: `Payload/NodeSeeker.app/NodeSeeker` (`1,059,728` bytes), `Info.plist`, `Assets.car`, `AppIcon60x60@2x.png`, `AppIcon76x76@2x~ipad.png`, `PkgInfo`

## Changelog
- **2026-12-03**:
  - Scaffolded `nodeseeker-ios` mirroring `blinko-ios` (`net.nouo.nodeseeker`, iOS 17.0, XcodeGen, zero third-party deps) with custom 1024x1024 radar-compass AppIcon.
  - Completed two rounds of cross-model code review (`GPT-6.2 Astra`): fixed `AppStore.init()` definite-initialization, server config load/diff-PUT guard (`hasLoadedServerConfig` + `hasDraftSynced`), Keychain account-scoped Bark storage (`canonicalAccountScopeKey`), direct-only Bark test path (never sending local key to NodeSeeker or triggering 401 logout), `sinceId` multi-page fresh-cursor reset, `statsGeneration` out-of-order guard, `NotificationRouter` cold-launch deep-linking, and explicit `import Combine`.
  - Verified green GitHub Actions macOS unsigned `.ipa` build (`47039905030`) and downloaded/checksummed artifact locally in `dist/`.
