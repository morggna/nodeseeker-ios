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

## Changelog
- **2026-12-03**: Initial native SwiftUI iOS client scaffolded, custom 1024x1024 AppIcon generated, core services + 4 main tabs + CI workflow implemented. Pending cross-model code review and GitHub Actions build verification.
