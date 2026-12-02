# Dependency audit — 2026-12-02

Pulled origin/main over HTTPS: already current. Prepared on automation/dependencies-2026-12-02 for merge into local main from the main checkout. No push.

## Upgrades

- aws-partitions 1.1314.0 → 1.1315.0.
- aws-sdk-core 3.272.0 → 3.273.0.
- representable 3.3.1 → 3.4.0.

## Verification

- AWS partition lookup, stubbed S3 response decoding and regional endpoint/presigned URL signing passed.
- Google Play Track with nested TrackRelease JSON serialization/deserialization passed with the upgraded representable.
- Fastlane lane discovery and CocoaPods 1.17.0 startup passed.
- bundle outdated --strict: Bundle up to date.
- Queried root/full Flutter graphs and cooking, plugin API, voice and video optimizer package graphs. No additional safely verifiable Dart upgrades identified.
- Cooking npm declared inputs current; math renderer declared versions equal registry latest (not installed locally).
- git diff --check passed. No Flutter code/locks changed, so no Flutter tests run. No live uploads or device smoke tests performed.

## Blockers

- Android JNI, launcher and video upgrades remain deferred: installed Rust target list contains only aarch64-apple-darwin; Android native builds cannot be validated with that toolchain.
- Voice/WebRTC/LiveKit and aligned WebView pins need supported-platform room/playback smoke checks. Preserve reviewed HTML, WebRTC and AVFoundation forks.
- Image 4.13.1 remains deferred due to the prior ICC test regression; not retested this run.
- Authentication and desktop major migrations need platform validation. SDK/consumer constraints still limit connectivity_plus, cross_file, dbus, equatable, nm, material_color_utilities, test_api and xml.
- Unrelated concurrent test/voice_media_test.dart changes left untouched.
