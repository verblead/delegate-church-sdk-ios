// Tests/DelegateCoreTests/PIIScrubberTests.swift
// -----------------------------------------------------------------------------
// Verify PIIScrubber strips PII keys when analytics consent is missing
// and passes through when granted.
// -----------------------------------------------------------------------------

import Testing
import Foundation
@testable import DelegateCore

private func freshConsent(initial: [DCConsentCategory: Bool] = [:]) -> DCConsent {
    let suite = "dc-pii-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let c = DCConsent(defaults: defaults)
    c.setBulk(initial)
    return c
}

@Test func piiStrippedWhenAnalyticsDenied() async throws {
    let consent = freshConsent(initial: [.analytics: false])
    let scrubber = PIIScrubber(consent: consent)
    let event = DCEvent(
        eventType: "checkout",
        properties: [
            "email": "alice@example.com",
            "phone_e164": "+15551234567",
            "amount_cents": 1000 as Int,
        ] as [String: any DCJSONValue],
        anonymousId: "a"
    )
    let out = try await scrubber.process(event)
    #expect(out?.properties["email"] == nil)
    #expect(out?.properties["phone_e164"] == nil)
    #expect((out?.properties["amount_cents"] as? Int) == 1000)
}

@Test func piiPreservedWhenAnalyticsGranted() async throws {
    let consent = freshConsent(initial: [.analytics: true])
    let scrubber = PIIScrubber(consent: consent)
    let event = DCEvent(
        eventType: "checkout",
        properties: [
            "email": "alice@example.com",
        ] as [String: any DCJSONValue],
        anonymousId: "a"
    )
    let out = try await scrubber.process(event)
    #expect((out?.properties["email"] as? String) == "alice@example.com")
}

@Test func idempotencyKeyAdderAssignsWhenMissing() async throws {
    let adder = IdempotencyKeyAdder()
    let event = DCEvent(eventType: "e", anonymousId: "a")
    let out = try await adder.process(event)
    #expect(out?.idempotencyKey != nil)
    #expect((out?.idempotencyKey?.count ?? 0) > 20)
}

@Test func idempotencyKeyAdderPreservesExisting() async throws {
    let adder = IdempotencyKeyAdder()
    var event = DCEvent(eventType: "e", anonymousId: "a")
    event.idempotencyKey = "preset-123"
    let out = try await adder.process(event)
    #expect(out?.idempotencyKey == "preset-123")
}
