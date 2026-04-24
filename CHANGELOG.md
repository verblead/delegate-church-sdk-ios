# Changelog

## [Unreleased]

## [0.1.0] - 2026-04-23

### Added
- SwiftPM package skeleton (Phase B.0.1)
- Privacy manifest with NSPrivacyTracking=false default
- Multi-product split: DelegateCore / DelegateUI / DelegatePush + Delegate meta
- Plugin/timeline architecture: `DCPlugin`, `DCTimeline`, `DCEvent` (B.1.1)
- Built-in plugins: `IdempotencyKeyAdder`, `ChurchContextEnricher`, `PIIScrubber`, `BatchDestination` (B.1.1)
- HTTP transport with gzip + bearer-auth write-key, retry policy (2s → 60s cap, 24h budget) (B.1.2)
- File-backed offline event queue with drop-oldest eviction at 1000 events + `mobile.queue_overflow` emission (B.1.2)
- AES-GCM encryption for PII fields, Keychain-backed symmetric key (B.1.2)
- BGTaskScheduler registration (`church.delegate.tracker.drain`) + background refresh (B.1.2)
- Context collector: IDFV, app version, bundle id, locale, screen, sdk version (B.1.2)
- Identity + consent + reset modules. 7-category consent enum (analytics, advertising, functional, personalization, performance, preferences, security_essential) (B.1.3)
- `DCTracker` facade — initialize / track / identify / page / setConsent / setConsentBulk / reset / attribution / addPlugin / enableATTPrompt (B.1.4)
- `DelegatePush.registerToken` / `handleNotificationOpen` / `handleNotificationReceived` — forwarding API (NEVER swizzles UNUserNotificationCenterDelegate) (B.1.5)
- `DelegateUI.ConsentPrompt` — SwiftUI sheet inheriting host app theme (no hard-coded colors) (B.1.5)
- `DelegateUI.DeeplinkBridge` — Universal Links + custom scheme → `tracking-purl-resolve` (B.1.5)
- `DCAttribution` context store (PURL token + UTM + first-touch), `InstallReceipt` deferred-deeplink resolver (B.1.6)
- `SKAdNetworkIntegration` with church-tuned conversion ladder (install=0 → firstBaptism=60) + AAK iOS 17.4+ path (B.1.6)
- 30+ Swift Testing test cases covering timeline ordering, queue eviction, consent defaults, identity persistence, retry backoff, PII scrubbing, context shape (B.1.7)
