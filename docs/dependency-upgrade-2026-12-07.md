# Dependency audit — 2026-12-07

Pulled origin/main over HTTPS; already current. Prepared on automation/dependencies-2026-12-07 for merge into local main from the main checkout. No push.

## Upgrades

- Root/full locks: native_toolchain_rust 1.1.1 → 1.1.2; sync_http 0.3.1 → 0.3.2.
- Cooking development lock: shelf_packages_handler 3.0.2 → 3.0.3; shelf_static 1.2.0 → 1.2.1.
- Ruby: aws-partitions 1.1316.0, aws-sdk-core 3.274.0, aws-sdk-kms 1.146.0, aws-sdk-s3 1.247.0, excon 1.13.0, google-apis-androidpublisher_v3 0.113.0, google-apis-iamcredentials_v1 0.30.0, google-apis-playcustomapp_v1 0.19.0, google-apis-storage_v1 0.72.0, google-cloud-env 2.4.3, google-cloud-storage 1.63.0, googleauth 1.17.10, jwt 3.4.0, rexml 3.4.5.

## Verification

- 51 tests passed: avif_image, image_decode, cooking_request_identity, cooking_freshness.
- Nine explicitly selected cooking test/src files: 192 passed, one Unicode timeout. Rerunning chat_corpus_test.dart passed all 89 cases including that case. No full application suite run.
- Root, full and cooking enforce-lockfile checks passed. sync_http library loading and native build hooks passed.
- AWS S3 response/presigning and KMS encryption stubs, Google API model JSON roundtrips, offline service-account credentials and Cloud Storage construction, JWT signing/verification, XML parsing passed. Excon request/response passed after correcting a missing smoke-test stub.
- Fastlane lane discovery and CocoaPods 1.17.0 startup passed. bundle outdated --strict reports current.
- Root/full and first-party Dart graphs audited. npm cooking inputs and math engine pins current.
- git diff --check passed. No live uploads or device smoke tests.

## Blockers

Android JNI/launcher/video upgrades require native verification; installed Rust targets contain only aarch64-apple-darwin. Windows launcher changes need Windows verification. Voice/WebRTC/LiveKit and aligned WebView pins require platform room/playback checks. Preserve reviewed HTML, WebRTC and AVFoundation forks.

Image 4.13.1 deferred due to prior ICC failures, not retested this run. Desktop/authentication migrations require platform validation. SDK/consumer constraints continue to limit connectivity_plus, cross_file, dbus, equatable, nm, material_color_utilities, petitparser, test_api and xml.
