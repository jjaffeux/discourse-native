# Dependency audit — 2026-11-26

Origin/main was already current; checkout started clean. Changes prepared on automation/dependencies-2026-11-26 and merged into local main from the main checkout. No push.

## Upgrades

Both app lockfiles: asn1lib 1.6.8 → 1.6.9; flutter_svg 2.5.0 → 2.5.1.
Ruby: aws-partitions 1.1311.0 → 1.1312.0; jwt 3.3.0 → 3.3.1.
The ASN.1 changelog includes malformed/truncated DER handling fixes and OID encoding fixes. SVG fixes diagnostic clip behavior.

## Verification

- 79 focused tests passed: test/d_icon_test.dart, test/d_icon_glyph_test.dart, test/sidebar_icon_loader_test.dart, test/user_api_key_test.dart.
- Both application graphs passed flutter pub get --enforce-lockfile.
- Fastlane lanes and CocoaPods 1.17.0 startup passed.
- JWT HS256 encode/decode and AWS partition region lookup passed.
- bundle outdated --strict: Bundle up to date.
- Cooking and math renderer npm registry checks: declared inputs current; no changes.
- git diff --check passed. No full suite or device smoke tests run.

## Deferred

Android JNI, launcher and video upgrades still lack native verification: rustup lists only aarch64-apple-darwin, with no Android targets installed.
WebView 1.5.2 and LiveKit 2.14.0 require supported-platform media smoke tests, as documented by the existing pins. Keep reviewed WebRTC, HTML and AVFoundation overrides.
Image 4.13.1 remains deferred following the ICC failures recorded in the prior audit; not retested today. Desktop/authentication major changes require API migration and platform verification. cross_file, dbus, equatable, nm and sdp_transform remain constrained by their consumers. Flutter SDK pins test_api/material_color_utilities; vector_graphics_compiler caps xml at 7.0.1. No speculative constraint or fork changes made.
