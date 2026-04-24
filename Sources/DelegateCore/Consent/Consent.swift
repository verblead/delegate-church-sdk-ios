// Sources/DelegateCore/Consent/Consent.swift
// -----------------------------------------------------------------------------
// 7-category consent model mirroring the web SDK contract (see spec §B.3).
//
// Default posture on first launch: only `.securityEssential` is allowed. All
// other categories default to `false` until the host app obtains explicit
// consent — either programmatically via `DCTracker.setConsent(...)` or by
// showing the `DelegateUI.ConsentPrompt` view.
//
// Persistence: UserDefaults with key prefix `dc.consent.`. Each category
// stored as a separate Bool so partial upgrades don't require migration.
// -----------------------------------------------------------------------------

import Foundation

/// Seven consent categories. Names locked by spec §B.3.
///
/// Mapping rationale (from CMP best practices + GDPR/CCPA):
/// - `.analytics` — product analytics (our own tracking pipeline)
/// - `.advertising` — cross-context ads (Meta CAPI, Google Ads fanout)
/// - `.functional` — functional cookies / app state (saved prefs)
/// - `.personalization` — content personalization (recommended groups)
/// - `.performance` — performance monitoring (crash reports, timing)
/// - `.preferences` — user-controlled settings (theme, language)
/// - `.securityEssential` — strictly necessary (always allowed)
public enum DCConsentCategory: String, CaseIterable, Sendable, Hashable {
    case analytics
    case advertising
    case functional
    case personalization
    case performance
    case preferences
    case securityEssential = "security_essential"
}

/// Thread-safe consent store. Backed by UserDefaults for persistence.
public final class DCConsent: @unchecked Sendable {
    public static let shared = DCConsent()

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let defaultsKeyPrefix = "dc.consent."

    /// In-memory cache — avoids UserDefaults IO on every event.
    private var cache: [DCConsentCategory: Bool]

    internal init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        // Default: only security_essential is allowed.
        var initial: [DCConsentCategory: Bool] = [:]
        for cat in DCConsentCategory.allCases {
            let key = "dc.consent." + cat.rawValue
            if defaults.object(forKey: key) != nil {
                initial[cat] = defaults.bool(forKey: key)
            } else {
                initial[cat] = (cat == .securityEssential)
            }
        }
        self.cache = initial
    }

    /// Whether the given category is currently allowed.
    public func isAllowed(_ category: DCConsentCategory) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cache[category] ?? false
    }

    /// Set a single consent category.
    public func set(_ category: DCConsentCategory, allowed: Bool) {
        lock.lock()
        // securityEssential cannot be disabled — it's the baseline for SDK
        // functioning (anon ID, queue, etc.). This matches web SDK behavior.
        let final = (category == .securityEssential) ? true : allowed
        cache[category] = final
        defaults.set(final, forKey: defaultsKeyPrefix + category.rawValue)
        lock.unlock()
    }

    /// Bulk set. Unmentioned categories stay at their current value.
    public func setBulk(_ map: [DCConsentCategory: Bool]) {
        for (cat, allowed) in map {
            set(cat, allowed: allowed)
        }
    }

    /// Full snapshot — used by DelegateUI ConsentPrompt to render current state.
    public func snapshot() -> [DCConsentCategory: Bool] {
        lock.lock(); defer { lock.unlock() }
        return cache
    }

    /// Reset to defaults (only security_essential allowed).
    public func reset() {
        lock.lock()
        for cat in DCConsentCategory.allCases {
            let final = (cat == .securityEssential)
            cache[cat] = final
            defaults.set(final, forKey: defaultsKeyPrefix + cat.rawValue)
        }
        lock.unlock()
    }
}
