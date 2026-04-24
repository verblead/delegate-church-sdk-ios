// Sources/DelegateCore/Event/DCEvent.swift
// -----------------------------------------------------------------------------
// Canonical event struct matching the server `tracking_events` schema.
//
// Mirrors the web SDK payload:
//   { event_type, properties, timestamp, idempotency_key,
//     anonymous_id, user_id?, context }
//
// The Timeline (see DCTimeline.swift) mutates this struct as it flows through
// registered plugins — plugins may enrich properties, rewrite context, or
// return `nil` to drop the event (see PIIScrubber for an example of why).
// -----------------------------------------------------------------------------

import Foundation

/// Canonical in-flight event. Values stored in heterogenous dictionaries because
/// the server schema accepts arbitrary JSON for `properties` / `context`. We
/// serialize to JSON at flush time via `JSONSerialization`.
public struct DCEvent: Sendable {
    /// Event name (e.g. "app_opened", "mobile.sdk_initialized"). Must be registered
    /// in `tracking_schemas` for the org, else the ingest endpoint will log
    /// and drop.
    public var eventType: String

    /// Arbitrary event properties. Keys should be snake_case to match server
    /// conventions. Values must be JSON-encodable (String, Int, Double, Bool,
    /// Array of same, nested Dictionary of same, or nil).
    public var properties: [String: any DCJSONValue]

    /// ISO-8601 UTC timestamp of the event (set at creation by Track/Identify/Page).
    public var timestamp: Date

    /// Server-dedupe key. Set by `IdempotencyKeyAdder` plugin (UUIDv4 per event).
    public var idempotencyKey: String?

    /// Anonymous device ID (IDFV). Always set — stable per app install.
    public var anonymousId: String

    /// Authenticated user ID if `DCTracker.identify(...)` has been called.
    public var userId: String?

    /// Device + app + library context. Populated by `ContextCollector` in the
    /// Track facade before plugins run.
    public var context: [String: any DCJSONValue]

    public init(
        eventType: String,
        properties: [String: any DCJSONValue] = [:],
        timestamp: Date = Date(),
        idempotencyKey: String? = nil,
        anonymousId: String,
        userId: String? = nil,
        context: [String: any DCJSONValue] = [:]
    ) {
        self.eventType = eventType
        self.properties = properties
        self.timestamp = timestamp
        self.idempotencyKey = idempotencyKey
        self.anonymousId = anonymousId
        self.userId = userId
        self.context = context
    }
}

// MARK: - JSON value marker

/// Marker for values that can safely round-trip through `JSONSerialization`.
/// `DCEvent.properties` / `DCEvent.context` use this so plugins can't accidentally
/// stuff a non-serializable value into the payload and crash at flush time.
///
/// Conforming types: String, Int, Int64, Double, Bool, DCNull, [any DCJSONValue],
/// [String: any DCJSONValue]. Host code passing arbitrary [String: Any] goes
/// through DCTracker.coerce which converts safely.
public protocol DCJSONValue: Sendable {}

extension String: DCJSONValue {}
extension Int: DCJSONValue {}
extension Int64: DCJSONValue {}
extension Double: DCJSONValue {}
extension Bool: DCJSONValue {}
extension Array: DCJSONValue where Element == any DCJSONValue {}
extension Dictionary: DCJSONValue where Key == String, Value == any DCJSONValue {}

/// Explicit null sentinel. Use `DCNull` instead of `NSNull` so we don't
/// drag an Obj-C class conformance across module boundaries (which requires
/// `@retroactive` in Swift 6 strict mode).
public struct DCNull: DCJSONValue, Hashable, Sendable {
    public init() {}
}

// MARK: - JSON serialization helpers

extension DCEvent {
    /// Convert to a plain `[String: Any]` dictionary suitable for JSONSerialization.
    /// Used by `BatchDestination` when serializing the outbound batch body.
    public func asJSONDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "event_type": eventType,
            "timestamp": Self.iso8601Formatter.string(from: timestamp),
            "anonymous_id": anonymousId,
            "properties": Self.unwrapJSON(properties),
            "context": Self.unwrapJSON(context),
        ]
        if let userId { dict["user_id"] = userId }
        if let idempotencyKey { dict["idempotency_key"] = idempotencyKey }
        return dict
    }

    /// ISO-8601 with fractional seconds — matches what the Postgres
    /// `timestamp with time zone` column expects.
    /// `nonisolated(unsafe)`: ISO8601DateFormatter is thread-safe per Apple's
    /// docs (read-only options after init), but Foundation hasn't marked it
    /// Sendable. Swift 6 strict concurrency rejects the implicit-shared-state
    /// without this annotation. Safe because the formatter is never mutated
    /// after the closure runs.
    nonisolated(unsafe) fileprivate static let iso8601Formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    fileprivate static func unwrapJSON(_ dict: [String: any DCJSONValue]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in dict {
            out[k] = unwrapValue(v)
        }
        return out
    }

    fileprivate static func unwrapValue(_ v: any DCJSONValue) -> Any {
        switch v {
        case let s as String: return s
        case let i as Int: return i
        case let i as Int64: return i
        case let d as Double: return d
        case let b as Bool: return b
        case is DCNull: return NSNull()
        case let arr as [any DCJSONValue]: return arr.map { unwrapValue($0) }
        case let d as [String: any DCJSONValue]: return unwrapJSON(d)
        default: return "\(v)"
        }
    }
}
