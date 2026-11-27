# Dependency audit — 2026-11-27

Fetched origin/main; local main already contained that revision. Prepared on automation/dependencies-2026-11-27 and merged into local main from the main checkout. No push.

## Upgrades

The standalone cooking package lockfile updates cli_util 0.6.0 → 0.6.1 and coverage 1.16.0 → 1.16.2. These are transitive development tooling dependencies; application locks and runtime dependencies remain unchanged.

## Verification

- 193 cooking tests passed across all nine explicitly selected test/src files using dart test.
- Cooking flutter pub get --enforce-lockfile passed.
- Updated coverage format_coverage CLI startup passed.
- Root and full-profile pub outdated, plus local cooking, plugin API, voice and video optimizer graphs reviewed.
- bundle outdated --strict reports Bundle up to date. Newer incompatible gem versions remain constrained by tooling consumers; Fastlane and CocoaPods pins are current.
- npm outdated reports declared cooking and math engine inputs current. Math node_modules is absent, so its wanted entries reflect missing installations rather than newer releases.
- git diff --check passed. No full application suite or device smoke tests run.

## Blockers

Android JNI, launcher and video upgrades require native verification; installed Rust target list still contains only aarch64-apple-darwin. dart_webrtc 1.9.0 and webrtc_interface 1.6.0 also need voice media verification alongside the reviewed WebRTC fork. WebView 1.5.2 and LiveKit 2.14.0 retain explicit platform smoke-test requirements. Full-profile transitive WebView upgrades were not applied independently of its pinned umbrella package.

Image 4.13.1 remains deferred based on the prior audit's ICC regressions, not retested today. Desktop/authentication upgrades need API migration and supported-platform verification. SDK and consumer constraints continue to limit connectivity_plus, cross_file, dbus, equatable, nm, sdp_transform, material_color_utilities, test_api and xml. Reviewed HTML, WebRTC and AVFoundation forks retained.
