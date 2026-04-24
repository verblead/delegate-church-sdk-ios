// Tests/DelegateCoreTests/ConsentTests.swift
// -----------------------------------------------------------------------------
// Verify 7-category enum + default posture + security_essential immutability.
// -----------------------------------------------------------------------------

import Testing
import Foundation
@testable import DelegateCore

private func freshDefaults(label: String = "consent") -> UserDefaults {
    let suiteName = "dc-tests-\(label)-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: suiteName)!
    d.removePersistentDomain(forName: suiteName)
    return d
}

@Test func sevenConsentCategoriesPresent() {
    let cats = Set(DCConsentCategory.allCases.map { $0.rawValue })
    #expect(cats == [
        "analytics",
        "advertising",
        "functional",
        "personalization",
        "performance",
        "preferences",
        "security_essential",
    ])
}

@Test func defaultConsentOnlyEssential() {
    let c = DCConsent(defaults: freshDefaults(label: "default"))
    #expect(c.isAllowed(.securityEssential) == true)
    #expect(c.isAllowed(.analytics) == false)
    #expect(c.isAllowed(.advertising) == false)
    #expect(c.isAllowed(.functional) == false)
    #expect(c.isAllowed(.personalization) == false)
    #expect(c.isAllowed(.performance) == false)
    #expect(c.isAllowed(.preferences) == false)
}

@Test func setConsentPersists() {
    let defaults = freshDefaults(label: "persist")
    let c = DCConsent(defaults: defaults)
    c.set(.analytics, allowed: true)
    #expect(c.isAllowed(.analytics) == true)

    // New instance should read same value.
    let c2 = DCConsent(defaults: defaults)
    #expect(c2.isAllowed(.analytics) == true)
}

@Test func securityEssentialCannotBeDisabled() {
    let c = DCConsent(defaults: freshDefaults(label: "essential"))
    c.set(.securityEssential, allowed: false)
    #expect(c.isAllowed(.securityEssential) == true)
}

@Test func bulkSetMergesWithoutClobber() {
    let c = DCConsent(defaults: freshDefaults(label: "bulk"))
    c.set(.advertising, allowed: true)
    c.setBulk([.analytics: true, .performance: true])
    #expect(c.isAllowed(.analytics) == true)
    #expect(c.isAllowed(.performance) == true)
    #expect(c.isAllowed(.advertising) == true)   // preserved
}

@Test func resetRestoresDefaults() {
    let c = DCConsent(defaults: freshDefaults(label: "reset"))
    c.set(.analytics, allowed: true)
    c.set(.advertising, allowed: true)
    c.reset()
    #expect(c.isAllowed(.analytics) == false)
    #expect(c.isAllowed(.advertising) == false)
    #expect(c.isAllowed(.securityEssential) == true)
}
