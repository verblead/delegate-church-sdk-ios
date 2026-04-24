// Sources/DelegateCore/Plugin/Builtins/BatchDestination.swift
// -----------------------------------------------------------------------------
// Terminal destination plugin. Does NOT POST directly — instead, appends the
// event to the `EventQueue`, which batches + drains via `HTTPTransport` on
// trigger (20 events OR 30s, whichever first, per spec §B.4).
//
// Decoupling the timeline from the network lets us stay pure-async in the
// process chain while the transport handles retry/backoff/offline/BG drain
// as its own concern.
// -----------------------------------------------------------------------------

import Foundation

public final class BatchDestination: DCPlugin, @unchecked Sendable {
    public let type: DCPluginType = .destination
    private let queue: EventQueue

    public init(queue: EventQueue) {
        self.queue = queue
    }

    public func process(_ event: DCEvent) async throws -> DCEvent? {
        await queue.enqueue(event)
        // Destinations return the event (for chainable multi-destination
        // setups like Meta CAPI + Google Ads). We return it even though
        // nothing downstream reads it — keeps the contract uniform.
        return event
    }
}
