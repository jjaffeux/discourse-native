# Dependency audit — 2026-12-15

Pulled current origin/main via HTTPS. Prepared on automation/dependencies-2026-12-15 for merge into local main from the main checkout. No push.

## Upgrades

- Root/full: flutter_svg 2.6.0, vector_graphics_compiler 1.3.9, synchronized 3.6.1+3. Voice standalone synchronization lock aligned.
- Cooking: markdown-it 15.1.0, argparse 3.0.4, linkify-it 6.1.2; regenerated bundle, embedded Dart sources, manifest and notices.
- Ruby: aws-sdk-core 3.276.0, aws-sdk-kms 1.147.0, aws-sdk-s3 1.248.0, bigdecimal 4.1.4, google-apis-core 1.4.5, google-apis-playcustomapp_v1 0.20.0, google-cloud-storage 1.63.1, reline 0.8.0, rexml 3.4.8.

## Verification

- 77 focused Flutter icon/sidebar/category/draft tests passed.
- 176 cooking JavaScript tests passed; generated bundle reproducibility check passed.
- 74 cooking Dart contracts/service/host-service/post corpus tests and 89 chat corpus tests passed.
- Root/full/voice enforce-lockfile checks passed.
- Fastlane lane discovery, CocoaPods 1.17.0 startup and Ruby AWS S3/KMS, Google library loading, decimal arithmetic and XML checks passed.
- Strict Ruby audit current. Math npm inputs current; cooking and plugin API standalone Dart graphs current.
- git diff --check passed. No full application suite or device tests run.

## Blockers

- Android JNI/launcher/video upgrades need Android verification; installed Rust targets only include aarch64-apple-darwin. Windows launcher needs Windows verification.
- Voice/WebRTC/LiveKit and WebView family remain pinned pending native room/playback checks. Reviewed HTML and AVFoundation forks retained.
- Image 4.13.1 deferred based on earlier ICC regression evidence; not retested this run.
- Desktop drop/authentication migrations require platform validation. Other versions remain constrained by SDK/consumers (connectivity_plus, cross_file, dbus, equatable, nm, material_color_utilities, petitparser, test_api, xml).
