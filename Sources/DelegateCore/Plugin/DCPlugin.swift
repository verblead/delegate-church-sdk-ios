// Sources/DelegateCore/Plugin/DCPlugin.swift
// -----------------------------------------------------------------------------
// Plugin protocol + types — adopts Segment Analytics-Swift's plugin/timeline
// pattern. See spec §B.2.
//
// Every event flows through the timeline in this order:
//
//   event → [.before plugins] → [.enrichment plugins] → [.destination plugins]
//
// Plugins may:
//   - return a mutated DCEvent (most common — enrich)
//   - return nil (drop the event — e.g. PIIScrubber when consent missing)
//   - throw (logged + event dropped; configurable in DCTimeline policy)
//
// Destination plugins are the terminal stage — BatchDestination posts to
// track.delegate.church/v1/batch. Host apps add their own destinations via
// DCTracker.addPlugin(MetaCAPIDestination()).
// -----------------------------------------------------------------------------

import Foundation

/// Plugin stage in the timeline. Ordered from earliest to latest.
public enum DCPluginType: Int, Sendable, Comparable {
    /// Runs first. Typical use: validation, idempotency-key assignment, drop-if-opted-out.
    case before = 0
    /// Runs second. Typical use: context enrichment (campus_id, ministry, locale),
    /// PII scrubbing when consent is missing.
    case enrichment = 1
    /// Runs last. Typical use: batch-post to server, fanout to Meta CAPI / Google Ads.
    case destination = 2

    public static func < (lhs: DCPluginType, rhs: DCPluginType) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Base plugin protocol. All plugins (built-in + host-registered) conform.
public protocol DCPlugin: Sendable {
    /// Timeline stage.
    var type: DCPluginType { get }

    /// Process a single event.
    /// - Returns: The mutated event to pass to the next plugin, or `nil` to
    ///   stop propagation (drop the event).
    /// - Throws: Implementations should throw only for genuinely exceptional
    ///   conditions (network failure, disk full). Configuration errors should
    ///   be logged + event passed through unchanged.
    func process(_ event: DCEvent) async throws -> DCEvent?
}

/// Convenience default — plugins that only operate at one stage don't need
/// to think about the others.
public extension DCPlugin {
    var type: DCPluginType { .enrichment }
}
