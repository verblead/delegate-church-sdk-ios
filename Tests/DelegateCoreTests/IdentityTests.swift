// Tests/DelegateCoreTests/IdentityTests.swift
// -----------------------------------------------------------------------------
// Identity store persistence + trait merge semantics.
// -----------------------------------------------------------------------------

import Testing
import Foundation
@testable import DelegateCore

private func freshDefaults() -> UserDefaults {
    let suite = "dc-identity-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite)
    return d
}

@Test func setAndReadUserId() {
    let id = DCIdentity(defaults: freshDefaults())
    #expect(id.userId == nil)
    id.setUserId("user-123")
    #expect(id.userId == "user-123")
    id.setUserId(nil)
    #expect(id.userId == nil)
}

@Test func mergeTraitsPreservesExisting() {
    let id = DCIdentity(defaults: freshDefaults())
    id.mergeTraits(["name": "Alice", "tier": "gold"])
    id.mergeTraits(["tier": "platinum"])        // override + preserve name
    let traits = id.traits
    #expect(traits["name"] as? String == "Alice")
    #expect(traits["tier"] as? String == "platinum")
}

@Test func setTraitsReplaces() {
    let id = DCIdentity(defaults: freshDefaults())
    id.mergeTraits(["a": 1, "b": 2])
    id.setTraits(["c": 3])
    let traits = id.traits
    #expect(traits["a"] == nil)
    #expect(traits["c"] as? Int == 3)
}

@Test func resetClears() {
    let id = DCIdentity(defaults: freshDefaults())
    id.setUserId("u")
    id.mergeTraits(["x": 1])
    id.reset()
    #expect(id.userId == nil)
    #expect(id.traits.isEmpty)
}
