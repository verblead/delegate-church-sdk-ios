# Delegate iOS SDK

Native iOS SDK for the Delegate.Church tracking pipeline.

**Status:** `v0.1.0-skeleton`, in active development. Public API stable from v0.2.0.

## Install (Swift Package Manager)

In Xcode: **File → Add Package Dependencies…** and paste:

```
https://github.com/verblead/delegate-church-sdk-ios.git
```

Or add to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/verblead/delegate-church-sdk-ios.git", from: "0.1.0")
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "Delegate", package: "delegate-church-sdk-ios")
    ])
]
```

## Products

- **`DelegateCore`** — queue, transport, context, consent (no UI deps)
- **`DelegateUI`** — SwiftUI `ConsentPrompt` + deeplink helpers
- **`DelegatePush`** — APNs token forwarding (no swizzling)
- **`Delegate`** — meta product that re-exports all three

## Quick Start

```swift
import Delegate

DCTracker.shared.configure(writeKey: "dc_pk_live_...")
DCTracker.shared.track("app_opened")
```

## Docs

See [`docs/tracking/native-sdk-research.md`](../../docs/tracking/native-sdk-research.md)
in the repo for the full architecture, privacy manifest, and rollout plan.

## License

MIT — see `LICENSE`.
