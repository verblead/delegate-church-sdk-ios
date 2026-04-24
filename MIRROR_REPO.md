# iOS SDK Mirror Repo

## Why this exists

Swift Package Manager (SwiftPM) only resolves `Package.swift` at the **git
repository root** when consumers reference a tag. Our `Package.swift` lives at
`packages/tracking-sdk-ios/` inside this monorepo, so a consumer who runs:

```swift
.package(url: "https://github.com/verblead/delegate.church.git", from: "0.1.0")
```

…fails with `manifest not found at Package.swift`. SPM has no equivalent of
Cargo's `path = "subdir"` or npm's workspaces for git URL deps.

## How we fix it

We publish a **mirror repo** that contains *only* the contents of
`packages/tracking-sdk-ios/`, with `Package.swift` at its root. Consumers
import from the mirror, never from the monorepo:

```swift
.package(url: "https://github.com/verblead/delegate-church-sdk-ios.git", from: "0.2.0")
```

The mirror is **derived** — it has no human committers. Every `ios-sdk-v*`
tag pushed to this monorepo triggers a sync of `packages/tracking-sdk-ios/`
to the mirror's `main` branch and re-tags it there.

## Source of truth vs. consumer surface

| Repo | Role | Who edits |
|---|---|---|
| `verblead/delegate.church` (this monorepo) | Source of truth. All SDK code lives in `packages/tracking-sdk-ios/`. | Platform engineers (PRs, reviews, CI) |
| `verblead/delegate-church-sdk-ios` (mirror) | Public consumer surface. SwiftPM tag store. | Nobody — CI overwrites on every release |

## Sync mechanism

`.github/workflows/release-ios-sdk.yml` includes a **Publish to mirror repo**
step that runs on every `ios-sdk-v*` tag push. It:

1. `git init`s a fresh repo from `packages/tracking-sdk-ios/`.
2. Force-pushes that tree as `main` of the mirror.
3. Mirrors the release tag (e.g. `ios-sdk-v0.2.0`).

The mirror's history is intentionally non-linear — every release is a fresh
root commit. SPM only cares about `Package.swift` resolving at the tag, not
about commit ancestry.

## DO NOT

- **Do not commit directly to the mirror repo.** Any local edits will be
  obliterated by the next release sync.
- **Do not delete published tags from the mirror.** SPM consumers pin to
  specific versions via `Package.resolved`; deleting a tag breaks every
  downstream build that pinned to it.
- **Do not rename or remove the mirror.** The README, the in-app install
  snippets (`MobileSdksTab.jsx`), and the `docs/operations/sdk-publishing.md`
  runbook all hardcode the mirror URL. A rename would silently break SPM
  resolution on every consumer who runs `swift package update`.

## See also

- `docs/operations/sdk-publishing.md` §1.5 — one-time mirror repo setup +
  `MIRROR_REPO_TOKEN` provisioning.
- `.github/workflows/release-ios-sdk.yml` — the workflow that performs the
  mirror sync.
