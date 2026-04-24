// Tests/DelegateCoreTests/ConsentWireFormatTests.swift
// -----------------------------------------------------------------------------
// Verify the iOS DCConsentCategory wire format stays locked to the canonical
// snake_case names shared with web + Android. Server-side consent-gating
// reads the same strings regardless of platform — any drift breaks fan-out.
//
// The canonical set is locked by spec §B.3 (consent category unification):
//
//   analytics, advertising, functional, personalization,
//   performance, preferences, security_essential
// -----------------------------------------------------------------------------

import Testing
import Foundation
@testable import DelegateCore

@Test func consentWireFormatMatchesCanonicalSet() {
    // Assert the Swift case → wire-format string mapping is exact.
    let expected: [DCConsentCategory: String] = [
        .analytics: "analytics",
        .advertising: "advertising",
        .functional: "functional",
        .personalization: "personalization",
        .performance: "performance",
        .preferences: "preferences",
        .securityEssential: "security_essential",
    ]
    for (category, wire) in expected {
        #expect(category.rawValue == wire,
                "DCConsentCategory.\(category) should emit '\(wire)' on the wire, got '\(category.rawValue)'")
    }
}

@Test func consentWireFormatNoCamelCaseLeak() {
    // Regression: `securityEssential` (Swift case) must NOT leak camelCase
    // onto the wire — server-side consent-gate normalizes on snake_case.
    for cat in DCConsentCategory.allCases {
        #expect(!cat.rawValue.contains("E"),
                "Wire format must be snake_case, got: \(cat.rawValue)")
    }
}

@Test func consentWireFormatRoundTripViaRawValue() {
    // Every category must round-trip through its raw string.
    for cat in DCConsentCategory.allCases {
        let parsed = DCConsentCategory(rawValue: cat.rawValue)
        #expect(parsed == cat, "round-trip failed for \(cat.rawValue)")
    }
}

@Test func consentWireFormatHasExactlySevenCategories() {
    // Guard against accidental additions / removals. If the canonical set
    // changes, update web + Android + server-side helpers in lockstep.
    #expect(DCConsentCategory.allCases.count == 7)
}
