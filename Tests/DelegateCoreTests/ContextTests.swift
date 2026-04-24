// Tests/DelegateCoreTests/ContextTests.swift
// -----------------------------------------------------------------------------
// Sanity-check the ContextCollector shape.
// -----------------------------------------------------------------------------

import Testing
import Foundation
@testable import DelegateCore

@Test func contextDictionaryHasRequiredKeys() {
    let ctx = ContextCollector.collect(anonymousId: "anon-test")
    let dict = ctx.asDictionary()
    #expect(dict["app"] != nil)
    #expect(dict["device"] != nil)
    #expect(dict["screen"] != nil)
    #expect(dict["locale"] != nil)
    #expect(dict["library"] != nil)
    let lib = dict["library"] as? [String: any DCJSONValue]
    #expect((lib?["name"] as? String) == "delegate-ios")
    #expect((lib?["version"] as? String) == DCVersion.string)
}

@Test func anonymousIdIsStable() {
    let suite = "dc-ctx-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let a = ContextCollector.resolveAnonymousId(defaults: defaults)
    let b = ContextCollector.resolveAnonymousId(defaults: defaults)
    #expect(a == b)
    #expect(!a.isEmpty)
}

@Test func attributionStoreRoundtrip() {
    let suite = "dc-attr-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let store = DCAttribution(defaults: defaults)
    #expect(store.current() == nil)
    let ctx = DCAttributionContext(
        purlToken: "abc",
        campaignId: "camp-1",
        utm: ["utm_source": "ig", "utm_medium": "story"],
        source: "universal_link"
    )
    store.set(ctx)
    let read = store.current()
    #expect(read?.purlToken == "abc")
    #expect(read?.campaignId == "camp-1")
    #expect(read?.utm["utm_source"] == "ig")
}

@Test func utmExtractor() {
    let url = URL(string: "https://delegate.church/p/abc?utm_source=ig&utm_medium=story&other=ignored")!
    let utm = DCAttribution.extractUTM(from: url)
    #expect(utm["utm_source"] == "ig")
    #expect(utm["utm_medium"] == "story")
    #expect(utm["other"] == nil)
}

@Test func skanMilestoneLadderIntact() {
    // Guard against accidental renumbering — server-side SKAN mapping tables
    // depend on these exact integers.
    #expect(DCSKANMilestone.install.rawValue == 0)
    #expect(DCSKANMilestone.sdkInitialized.rawValue == 1)
    #expect(DCSKANMilestone.firstAppOpen.rawValue == 5)
    #expect(DCSKANMilestone.profileComplete.rawValue == 10)
    #expect(DCSKANMilestone.firstEventAttended.rawValue == 20)
    #expect(DCSKANMilestone.firstGroupJoin.rawValue == 30)
    #expect(DCSKANMilestone.firstGiving.rawValue == 40)
    #expect(DCSKANMilestone.firstServeSignup.rawValue == 50)
    #expect(DCSKANMilestone.firstBaptism.rawValue == 60)
}
