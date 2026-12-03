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
- **Verified Commit**: `a10a91422fef361d79bc340fa313cba47ddefef2` (v1.1.1 build 3 — editorial `PostDetailView`, `AvatarAndImageViews` with `RemoteImageLoader` + ImageIO downsampling, linear quote-aware `PostHTMLFetcher`, enlarged AppIcons)
- **GitHub Actions Run**: `#47055910827` (`https://github.com/morggna/nodeseeker-ios/actions/runs/47055910827`) — `success` (1m42s on `macos-latest`)
- **Reviewer Verdict (`GPT-6.2 Astra`)**: Round 10 Pass on source review — zero confirmed High or Medium issues (`git diff 785e633` across 10 review rounds)
- **Artifact**: `NodeSeeker-1.1.1-a10a914-unsigned` (`NodeSeeker-1.1.1-a10a914-unsigned.ipa`, `2,443,073` bytes / `2.4 MB`)
- **Local Download**: `/home/claude/MONA/nodeseeker-ios/dist/NodeSeeker-1.1.1-a10a914-unsigned/NodeSeeker-1.1.1-a10a914-unsigned.ipa`
- **SHA256**: `dafd407d591c06056171765da72270da307b5e30e7be91ee7c20d888e9afb510`
- **Bundle Contents Verified**: `Payload/NodeSeeker.app/NodeSeeker` (`1,797,600` bytes), `Info.plist` (`net.nouo.nodeseeker`, `1.1.1` / build `3`, `MinimumOSVersion: 17.0`), `Assets.car` (`1,764,168` bytes, Light + Dark AppIcon), `AppIcon60x60@2x.png` (`10,944` bytes), `AppIcon76x76@2x~ipad.png` (`15,506` bytes), `PkgInfo` (`8` bytes)

## Extracted Nodedaily Design Tokens (`SG-Oracle` `css/theme.css` + `css/nodedaily-exact.css` + `favicon.svg`)
- **Dark Mode (`[data-theme="dark"]`)**: page `#0A0A0A`, glass card `rgba(16, 24, 40, 0.62)` / opaque `#101623`, border `rgba(54, 65, 83, 0.52)` (`#364153`), control `rgba(30, 41, 57, 0.65)` / border `rgba(74, 85, 101, 0.52)`, foreground `#FAFAFA`, secondary `#A1A1A1`, muted `#99A1AF`, category pill `rgba(28, 57, 142, 0.44)` / text `#BEDBFF` / border `rgba(20, 71, 230, 0.52)`, accent `#3B82F6`, WCAG AA button `#1D4ED8`, cosmic glow `#818CF8`, starfield `#FFFFFF`.
- **Light Mode (`:root`)**: page `#F7F8FA`, card `#FFFFFF`, border `#E5E7EB`, foreground `#0A0A0A`, secondary `#666666`, muted `#4A5565`, category pill `rgba(219, 234, 254, 0.85)` / text `#193CB8` / border `rgba(190, 219, 255, 0.65)`, accent `#2563EB`, primary button `#171717`.
- **Brand Icon**: exact `favicon.svg` rocket-"A" + flame (`viewBox="0 0 128 128"`) rendered into dual Light (`AppIcon.png`) + Dark (`AppIcon-Dark.png`) 1024×1024 RGB PNGs and native SwiftUI `NodedailyLogoShape`.

## Changelog
- **2026-12-03**:
  - **v1.0.0 (`12d78b0` / Run `47041722686`)**: Initial SwiftUI client scaffolded, full parity with live SG-Oracle `20261203T051023Z` (masked Bark secrets, `rssTask` scheduler, `change-password`).
  - **v1.1.0 (`e3470df` -> `785e633` / Run `47047197223`)**: Replicated exact Nodedaily Light & Dark starry aesthetic (`AppTheme.swift`, `StarfieldBackground`, `NodedailyLogoShape`, dual Light/Dark 1024×1024 AppIcon, 1-tap theme toggle, System default); added native pushed `PostDetailView` (Native Reader + persistent embedded `WKWebView` with trusted HTTPS origin allowlist, `PostHTMLFetcher` 1.5MB bounded parser, 3-way `PostOpenMode` preference); cleared all High & Medium reviewer (`GPT-6.2 Astra`) findings; verified green macOS CI build and downloaded/checksummed `.ipa`.
  - **v1.1.1 (`e3298d4` -> `a10a914` / Run `47055910827`)**: Editorial single-flow `PostDetailView` without duplicate RSS summary; real NodeSeek avatars + inline images + zoomable `ImageLightboxView` (`AvatarAndImageViews.swift`, ImageIO downsampling, `ephemeral` cookie-less sessions, global 4-slot download concurrency gate, per-post auto-image budget `8`/`4`, vetted first-party/single-operator image hosts with Safari fallback for unvetted hosts); enlarged 73% AppIcons; replaced regex HTML scanning in `PostHTMLFetcher.swift` with a single-pass quote-aware linear HTML tag tokenizer (`HTMLTagKind` rejecting comments & raw/inert `<script>`/`<style>`/`<textarea>`/`<title>`/`<iframe>`/`<template>`, O(N) tag pairing, and `IndexedHTMLText` O(1) trimmed role/author/time lookup); cleared all High & Medium `GPT-6.2 Astra` reviewer findings (Round 10 Pass); verified green `macos-latest` CI build (`NodeSeeker-1.1.1-a10a914-unsigned.ipa`, `2,443,073` bytes, SHA256 `dafd407d591c06056171765da72270da307b5e30e7be91ee7c20d888e9afb510`).
