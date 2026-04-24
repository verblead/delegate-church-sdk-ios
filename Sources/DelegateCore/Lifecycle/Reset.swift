// Sources/DelegateCore/Lifecycle/Reset.swift
// -----------------------------------------------------------------------------
// Clear identity + queue + consent. Does NOT clear plugins — the timeline
// stays intact so the next `track()` after reset still goes through the
// usual enrichment + destination chain.
//
// Used by the host app on user logout.
// -----------------------------------------------------------------------------

import Foundation

public enum DCReset {
    public static func perform(
        queue: EventQueue,
        identity: DCIdentity = .shared,
        consent: DCConsent = .shared,
        defaults: UserDefaults = .standard
    ) async {
        identity.reset()
        consent.reset()
        await queue.reset()

        // Clear cached anonymous ID so the next launch picks a fresh one
        // (IDFV can't actually rotate without app reinstall, but any
        // fallback UUID will).
        defaults.removeObject(forKey: "dc.anonymous_id")
        DCOrgContext.clear(defaults: defaults)
    }
}
