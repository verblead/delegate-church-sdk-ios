// Sources/DelegateCore/Plugin/Builtins/ChurchContextEnricher.swift
// -----------------------------------------------------------------------------
// Built-in enrichment plugin. Adds church-specific context to every event:
//   - campus_id    (which physical/digital campus the user is affiliated with)
//   - ministry     (active ministry context, if any)
//   - plan_tier    (org's plan — determines feature gating server-side)
//
// Values are cached locally (UserDefaults under `dc.orgcontext.*`) and
// refreshed by the host app via `DCTracker.setOrgContext(...)`. If no
// cached value exists, the key is simply omitted from the event context —
// we don't pollute the payload with `null`s.
// -----------------------------------------------------------------------------

import Foundation

public struct ChurchContextEnricher: DCPlugin {
    public let type: DCPluginType = .enrichment

    // `nonisolated(unsafe)`: UserDefaults is thread-safe per Apple's docs
    // but Foundation hasn't marked it Sendable. Swift 6 strict concurrency
    // rejects storing it in a Sendable struct (DCPlugin requires Sendable).
    // Safe because UserDefaults's own reads and writes are atomic.
    nonisolated(unsafe) private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func process(_ event: DCEvent) async throws -> DCEvent? {
        var ctx = event.context
        var church: [String: any DCJSONValue] = [:]

        if let campusId = defaults.string(forKey: "dc.orgcontext.campus_id") {
            church["campus_id"] = campusId
        }
        if let ministry = defaults.string(forKey: "dc.orgcontext.ministry") {
            church["ministry"] = ministry
        }
        if let planTier = defaults.string(forKey: "dc.orgcontext.plan_tier") {
            church["plan_tier"] = planTier
        }

        if !church.isEmpty {
            ctx["church"] = church
        }

        var out = event
        out.context = ctx
        return out
    }
}

// MARK: - Setter helper

/// Namespaced org-context setter. Called by host app's startup code once
/// the org is known (e.g. after login).
public enum DCOrgContext {
    public static func set(
        campusId: String? = nil,
        ministry: String? = nil,
        planTier: String? = nil,
        defaults: UserDefaults = .standard
    ) {
        if let campusId { defaults.set(campusId, forKey: "dc.orgcontext.campus_id") }
        if let ministry { defaults.set(ministry, forKey: "dc.orgcontext.ministry") }
        if let planTier { defaults.set(planTier, forKey: "dc.orgcontext.plan_tier") }
    }

    public static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: "dc.orgcontext.campus_id")
        defaults.removeObject(forKey: "dc.orgcontext.ministry")
        defaults.removeObject(forKey: "dc.orgcontext.plan_tier")
    }
}
