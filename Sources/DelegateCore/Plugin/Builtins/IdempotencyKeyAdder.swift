// Sources/DelegateCore/Plugin/Builtins/IdempotencyKeyAdder.swift
// -----------------------------------------------------------------------------
// Built-in `.before` plugin. Assigns a UUIDv4 idempotency_key to every event
// if one isn't already set. The server dedups via this key inside a sliding
// window (see tracking-helpers.ts).
//
// Runs at `.before` stage so downstream enrichment plugins can read the key
// if they need to correlate.
// -----------------------------------------------------------------------------

import Foundation

public struct IdempotencyKeyAdder: DCPlugin {
    public let type: DCPluginType = .before

    public init() {}

    public func process(_ event: DCEvent) async throws -> DCEvent? {
        if event.idempotencyKey != nil {
            return event
        }
        var out = event
        out.idempotencyKey = UUID().uuidString.lowercased()
        return out
    }
}
