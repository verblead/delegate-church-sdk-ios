// Sources/DelegateCore/Plugin/DCTimeline.swift
// -----------------------------------------------------------------------------
// Ordered plugin executor. See DCPlugin.swift for the stage order.
//
// Thread-safety: timeline mutations (add/remove plugin) happen behind an
// actor so the DCTracker facade stays main-actor-agnostic while guaranteeing
// single-writer semantics for the plugin array.
//
// Error-isolation policy (spec §B.2, Codex review P1):
//   - .before       → a thrown error drops the event. `.before` plugins are
//                     gates (consent, idempotency, validation) and a failure
//                     means "we couldn't establish a precondition".
//   - .enrichment   → a thrown error is logged and the event passes through
//                     UNCHANGED. Enrichment is non-essential context; one
//                     broken enricher must not drop the whole event.
//   - .destination  → a thrown error is logged and we continue to the NEXT
//                     destination. Destinations are a fanout stage, so a
//                     failed Meta CAPI post must not block a GA4 post.
//
// Returning `nil` (explicit short-circuit) is always honored regardless of
// stage — that's how plugins signal "drop this event on purpose" (PII
// scrubber with no consent, drop-by-event-type, etc.).
// -----------------------------------------------------------------------------

import Foundation

public actor DCTimeline {
    private var plugins: [DCPlugin] = []

    public init() {}

    /// Register a plugin. Plugins within the same stage execute in registration
    /// order. Different stages execute in `DCPluginType` order.
    public func add(_ plugin: DCPlugin) {
        plugins.append(plugin)
        // Stable-sort by stage so enrichments always run before destinations
        // regardless of registration order.
        plugins.sort { $0.type < $1.type }
    }

    /// Remove all plugins of a given reference-identity (by class + protocol
    /// conformance). Rare in practice — used by Reset in tests.
    public func removeAll() {
        plugins.removeAll()
    }

    /// Current plugin count (test hook).
    public func count() -> Int { plugins.count }

    /// Run an event through all registered plugins in stage order, applying
    /// the per-stage error-isolation policy described at the top of this file.
    ///
    /// - Returns: The final enriched event, or `nil` if a plugin at any stage
    ///   explicitly short-circuited the event (returned `nil`).
    public func process(_ event: DCEvent) async -> DCEvent? {
        var current: DCEvent = event
        for plugin in plugins {
            switch plugin.type {
            case .before:
                do {
                    guard let next = try await plugin.process(current) else {
                        return nil
                    }
                    current = next
                } catch {
                    // BEFORE is a gate — any failure drops the event.
                    DCLog.warn(".before plugin \(String(describing: plugin)) threw: \(error) — dropping event")
                    return nil
                }

            case .enrichment:
                do {
                    guard let next = try await plugin.process(current) else {
                        // Explicit nil still drops — that's a plugin choice.
                        return nil
                    }
                    current = next
                } catch {
                    // ENRICHMENT is best-effort. Log + pass the current event
                    // through unchanged to the next plugin.
                    DCLog.warn(".enrichment plugin \(String(describing: plugin)) threw: \(error) — passing event through unchanged")
                    // `current` is already the value we want to keep.
                }

            case .destination:
                do {
                    // Destinations are a fanout stage — they usually return
                    // the event unchanged (success) or nil (drop). Either
                    // way, we keep `current` and continue so the next
                    // destination still fires.
                    _ = try await plugin.process(current)
                } catch {
                    DCLog.warn(".destination plugin \(String(describing: plugin)) threw: \(error) — continuing with next destination")
                    // Continue loop — one failed destination must not block
                    // the fanout.
                }
            }
        }
        return current
    }
}

// MARK: - Logging helper

/// Internal log helper. Always prefixes `[delegate-sdk]`. Gated by
/// `DCOptions.debug` at runtime in production builds; tests can observe via
/// overriding the sink (see `DCLog.Sink`).
internal enum DCLog {
    /// Test hook — tests set this to capture emitted log lines.
    nonisolated(unsafe) internal static var sink: (@Sendable (_ level: String, _ message: String) -> Void)?
    nonisolated(unsafe) internal static var debugEnabled: Bool = false

    static func debug(_ msg: @autoclosure () -> String) {
        guard debugEnabled else { return }
        let m = msg()
        sink?("debug", m)
        print("[delegate-sdk][debug] \(m)")
    }

    static func warn(_ msg: @autoclosure () -> String) {
        let m = msg()
        sink?("warn", m)
        print("[delegate-sdk][warn] \(m)")
    }

    static func error(_ msg: @autoclosure () -> String) {
        let m = msg()
        sink?("error", m)
        print("[delegate-sdk][error] \(m)")
    }
}
