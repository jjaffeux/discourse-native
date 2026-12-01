# Dependency audit — 2026-12-01

Pulled origin/main over HTTPS (already current; SSH stalled). Prepared on automation/dependencies-2026-12-01 and merged into local main from the main checkout. No push.

## Upgrades

- vector_graphics 1.3.1 → 1.3.2 in both application locks: fixes pattern paint leaking into later shapes/text.
- vector_graphics_compiler 1.3.7 → 1.3.8 in both application locks: fixes empty self-closing defs with warningsAsErrors.
- aws-partitions 1.1313.0 → 1.1314.0.
- terminal-table 4.0.0 → 4.1.0.

## Verification

- 51 tests passed across explicit d_icon_test.dart, d_icon_glyph_test.dart and sidebar_icon_loader_test.dart paths.
- Both application graphs passed flutter pub get --enforce-lockfile.
- Ruby AWS partition lookup and terminal table rendering passed.
- Fastlane lanes and CocoaPods 1.17.0 startup passed.
- bundle outdated --strict reports Bundle up to date.
- Registry audits covered root and full applications plus cooking, plugin API, voice and video optimizer package graphs. Cooking and math npm declared inputs remain current (math dependencies are not installed locally).
- git diff --check passed. No full suite or device/platform smoke checks run.

## Blockers

Android JNI, launcher and video upgrades remain deferred because the installed Rust target list contains only aarch64-apple-darwin; prior Android verification could not compile the native dependencies. Voice/WebRTC/LiveKit and aligned WebView pins require supported-platform room/playback smoke checks. Reviewed HTML, WebRTC and AVFoundation forks remain intact.

Image 4.13.1 remains deferred based on the prior ICC regression; not retested today. Authentication and desktop major migrations need platform validation. SDK/consumer constraints still limit connectivity_plus, cross_file, dbus, equatable, nm, sdp_transform, material_color_utilities, test_api and xml. No speculative constraint changes made.
