# Dependency audit — 2026-11-30

Pulled origin/main (already current). Prepared in automation/dependencies-2026-11-30, then merged into local main from the main checkout. Unrelated voice edits preserved. No push.

## Upgrades

- cli_util 0.6.1 → 0.6.2 in root, full-profile and standalone cooking locks. Adds Flutter executable discovery.
- aws-partitions 1.1312.0 → 1.1313.0.
- aws-sdk-s3 1.245.2 → 1.246.0.
- jwt 3.3.1 → 3.3.2.
- rubyzip 3.7.0 → 3.7.1.

## Verification

- 14 focused build_profile_packaging tests passed.
- 193 cooking tests passed across nine explicitly selected test/src files.
- All three updated graphs passed flutter pub get --enforce-lockfile; coverage CLI startup passed.
- JWT HS256 encode/decode, AWS partition lookup, stubbed S3 list_buckets and in-memory ZIP write/read passed.
- Fastlane lanes and CocoaPods 1.17.0 startup passed.
- bundle outdated --strict reports Bundle up to date.
- Registry audits covered root/full applications and cooking, plugin API, voice and video optimizer graphs.
- Cooking and math npm declared dependencies are current.
- git diff --check passed. No full suite or device smoke checks run.

## Blockers

Android JNI/launcher/video upgrades remain deferred: rustup target list --installed still contains only aarch64-apple-darwin. WebView 1.5.2, LiveKit 2.14.0 and WebRTC/interface upgrades require the supported-platform media smoke checks documented by the pins. Retained reviewed WebRTC, HTML and AVFoundation forks.

Image 4.13.1 remains deferred because of prior ICC regression evidence; not retested today. Desktop/authentication major upgrades require migrations and platform checks. Consumer/SDK constraints still limit connectivity_plus, cross_file, dbus, equatable, nm, sdp_transform, material_color_utilities, test_api and xml. No speculative constraint changes made.
