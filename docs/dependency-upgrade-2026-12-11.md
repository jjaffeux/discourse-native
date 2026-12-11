# Dependency audit — 2026-12-11

Pulled current origin main over HTTPS. Prepared on automation/dependencies-2026-12-11, merged into local main from the main checkout. No push.

## Upgrades

- Root/full: http 1.7.0, html 0.15.8, http_parser 4.1.3, synchronized 3.6.1+2, uuid 4.7.0.
- Voice standalone: synchronized 3.6.1+2.
- Cooking standalone: http_parser 4.1.3, test 1.34.0, test_api 0.7.16, test_core 0.6.22; obsolete node_preamble removed by resolver.
- Ruby: aws-partitions 1.1320.0, aws-sdk-core 3.275.0, drb 2.3.0, erb 6.1.0, faraday 2.16.0, google-apis-core 1.4.3, io-console 0.9.6, jmespath 1.7.0, net-http 0.11.0, prism 2.2.0, rbs 4.3.0, retriable 5.0.2, rexml 3.4.7, signet 0.22.4, uri 1.1.3. Google API core now permits retriable 5.

## Verification

- 414 focused Flutter tests passed: discourse_api, plugin_api_http, cooked_html, html_default_styles_cache, search_html_preparation, composer_uploads, draft_store.
- Cooking contracts/service/host-service/chat corpus: 123 passed, one Unicode source-limit timeout. Isolated corpus: 88 passed, same timeout. The exact failing case also fails with the original cooking lockfile; baseline issue, not changed here.
- Root/full/cooking/voice enforce-lockfile checks passed.
- Ruby offline AWS response/presigning, Google API JSON model, Signet construction, Retriable retry, Faraday request/response, XML and ERB checks passed.
- Fastlane lane discovery and CocoaPods 1.17.0 startup passed. Strict Ruby outdated audit current.
- npm declared math and cooking inputs current. First-party Dart package graphs audited. git diff --check passed.

## Blockers

- Android JNI/launcher/video changes require Android native verification; installed Rust targets still only aarch64-apple-darwin. Windows launcher changes need Windows verification.
- Preserve aligned WebView pins, voice/WebRTC/LiveKit pins and reviewed HTML/AVFoundation/WebRTC forks pending platform playback/room validation.
- Image 4.13.1 remains deferred based on earlier ICC regression evidence; not retested this run.
- Desktop drop/authentication migrations require platform validation. SDK/consumer constraints limit connectivity_plus, cross_file, dbus, equatable, nm, material_color_utilities, petitparser, test_api and xml.
- No device smoke tests, uploads, or full application test suite run.
