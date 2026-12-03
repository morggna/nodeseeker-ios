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
- **Verified Commit**: `12d78b05d3f75ad29d5dcbb225b10c2443750069` (full parity with live SG-Oracle release `20261203T051023Z`)
- **GitHub Actions Run**: `#47041722686` (`https://github.com/morggna/nodeseeker-ios/actions/runs/47041722686`) — `success` (1m20s on `macos-latest`)
- **Artifact**: `NodeSeeker-1.0.0-12d78b0-unsigned` (`NodeSeeker-1.0.0-12d78b0-unsigned.ipa`, `1,783,855` bytes / `1.8 MB`)
- **Local Download**: `/home/claude/MONA/nodeseeker-ios/dist/NodeSeeker-1.0.0-12d78b0-unsigned/NodeSeeker-1.0.0-12d78b0-unsigned.ipa`
- **SHA256**: `727f38cb741332233a164e226cb9dd3d75b1fd1e6e20fe03d0d64c492a7d6c5d`
- **Bundle Contents Verified**: `Payload/NodeSeeker.app/NodeSeeker` (`1,093,512` bytes), `Info.plist`, `Assets.car`, `AppIcon60x60@2x.png`, `AppIcon76x76@2x~ipad.png`, `PkgInfo`

## Changelog
- **2026-12-03**:
  - Scaffolded `nodeseeker-ios` mirroring `blinko-ios` (`net.nouo.nodeseeker`, iOS 17.0, XcodeGen, zero third-party deps) with custom 1024x1024 radar-compass AppIcon.
  - Completed two rounds of cross-model code review (`GPT-6.2 Astra`) on initial client (`aff9e75` / Run `47039905030`).
  - Audited end-to-end API/schema parity against live upgraded SG-Oracle backend (`20261203T051023Z`): fixed masked Bark credential protection (`bark_url`/`bark_key`/`bark_configured`/`bark_group`/`bark_sound` never echoed back as `****`), `POST /api/push/test-bark` omitting overrides to test saved server secrets, `GET /api/scheduler/status` nested `data.rssTask.{running, intervalSeconds}` decoding, `bot_token_configured` & `webhook_*` status display, clean `POST /auth/change-password` payload `{ oldPassword, newPassword }`, and in-flight save input lock (`12d78b0`).
  - Re-reviewed by `GPT-6.2 Astra` (zero High findings) and verified green macOS build (`47041722686`) with local `.ipa` SHA256 confirmation.
