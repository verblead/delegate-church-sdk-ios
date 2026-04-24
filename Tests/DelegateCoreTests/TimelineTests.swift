// Tests/DelegateCoreTests/TimelineTests.swift
// -----------------------------------------------------------------------------
// Verify plugin ordering + early-exit on nil + error handling.
//
// Error-isolation policy (Codex review P1):
//   - .before       → throw drops the event.
//   - .enrichment   → throw passes the event through unchanged.
//   - .destination  → throw logs + continues to the next destination.
// -----------------------------------------------------------------------------

import Testing
import Foundation
@testable import DelegateCore

// MARK: - Test fixtures

private struct StampPlugin: DCPlugin {
    let type: DCPluginType
    let stamp: String
    func process(_ event: DCEvent) async throws -> DCEvent? {
        var out = event
        var arr: [any DCJSONValue] = []
        if let existing = out.properties["stamps"] as? [any DCJSONValue] {
            arr = existing
        }
        arr.append(stamp)
        out.properties["stamps"] = arr as [any DCJSONValue]
        return out
    }
}

private struct DropPlugin: DCPlugin {
    let type: DCPluginType = .enrichment
    func process(_ event: DCEvent) async throws -> DCEvent? { nil }
}

private struct ThrowPlugin: DCPlugin {
    let type: DCPluginType
    struct Boom: Error {}
    func process(_ event: DCEvent) async throws -> DCEvent? { throw Boom() }
}

private func makeEvent() -> DCEvent {
    DCEvent(eventType: "test", anonymousId: "anon-1")
}

// MARK: - Ordering / nil short-circuit

@Test func timelineRunsPluginsInStageOrder() async {
    let t = DCTimeline()
    // Intentionally register in inverted order — timeline should sort by stage.
    await t.add(StampPlugin(type: .destination, stamp: "dest"))
    await t.add(StampPlugin(type: .before, stamp: "before"))
    await t.add(StampPlugin(type: .enrichment, stamp: "enrich"))

    let out = await t.process(makeEvent())
    let stamps = (out?.properties["stamps"] as? [any DCJSONValue])?.compactMap { $0 as? String } ?? []
    // Destinations are a fanout stage: their returned event is DISCARDED by
    // DCTimeline (see DCTimeline.swift `case .destination`) so their stamps
    // don't appear in the final pipeline event. This test asserts the
    // before + enrichment stages ran in the correct order. Destination
    // invocation is covered separately by destinationThrow_ContinuesToNextDestination.
    #expect(stamps == ["before", "enrich"])
}

@Test func timelineEarlyExitOnNil() async {
    let t = DCTimeline()
    await t.add(StampPlugin(type: .before, stamp: "before"))
    await t.add(DropPlugin())
    await t.add(StampPlugin(type: .destination, stamp: "dest"))

    let out = await t.process(makeEvent())
    #expect(out == nil)
}

@Test func timelineEmptyPassesThrough() async {
    let t = DCTimeline()
    let event = makeEvent()
    let out = await t.process(event)
    #expect(out?.eventType == event.eventType)
}

@Test func timelineRegistrationOrderWithinSameStage() async {
    let t = DCTimeline()
    await t.add(StampPlugin(type: .enrichment, stamp: "first"))
    await t.add(StampPlugin(type: .enrichment, stamp: "second"))
    await t.add(StampPlugin(type: .enrichment, stamp: "third"))

    let out = await t.process(makeEvent())
    let stamps = (out?.properties["stamps"] as? [any DCJSONValue])?.compactMap { $0 as? String } ?? []
    #expect(stamps == ["first", "second", "third"])
}

// MARK: - Error-isolation policy (Codex review P1)

@Test func beforeThrow_DropsTheEvent() async {
    let t = DCTimeline()
    await t.add(ThrowPlugin(type: .before))
    await t.add(StampPlugin(type: .enrichment, stamp: "enrich"))

    let out = await t.process(makeEvent())
    #expect(out == nil)
}

@Test func enrichmentThrow_PassesThroughUnchanged() async {
    let t = DCTimeline()
    await t.add(StampPlugin(type: .before, stamp: "before"))
    await t.add(ThrowPlugin(type: .enrichment))
    await t.add(StampPlugin(type: .enrichment, stamp: "after-throw"))
    await t.add(StampPlugin(type: .destination, stamp: "dest"))

    let out = await t.process(makeEvent())
    // Event is NOT dropped — the broken enricher is logged + skipped, but
    // subsequent enrichers and destinations still run.
    #expect(out != nil)
    let stamps = (out?.properties["stamps"] as? [any DCJSONValue])?.compactMap { $0 as? String } ?? []
    #expect(stamps == ["before", "after-throw"])
}

@Test func destinationThrow_ContinuesToNextDestination() async {
    // Two destinations — one throws, the next must still run. We track by
    // passing a class-backed probe the destination ticks on success. Probe
    // is @unchecked Sendable because this test runs serially and the `ran`
    // mutation is only observed after `t.process(...)` completes — no real
    // concurrent access, but the Swift 6 checker can't see that.
    final class Probe: @unchecked Sendable {
        var ran = false
    }
    struct RecordDestination: DCPlugin {
        let type: DCPluginType = .destination
        let probe: Probe
        func process(_ event: DCEvent) async throws -> DCEvent? {
            probe.ran = true
            return event
        }
    }
    let probe = Probe()
    let t = DCTimeline()
    await t.add(StampPlugin(type: .before, stamp: "before"))
    // First destination throws — second destination MUST still fire.
    await t.add(ThrowPlugin(type: .destination))
    await t.add(RecordDestination(probe: probe))

    let out = await t.process(makeEvent())
    #expect(out != nil, "event should not be dropped by a destination throw")
    #expect(probe.ran == true, "next destination must run after a prior destination throws")
}

@Test func destinationThrow_DoesNotDropEvent() async {
    // Solo destination that throws — event still flows through because
    // destinations are a fanout stage. The returned event is the value
    // after the last successful stage.
    let t = DCTimeline()
    await t.add(StampPlugin(type: .before, stamp: "before"))
    await t.add(StampPlugin(type: .enrichment, stamp: "enrich"))
    await t.add(ThrowPlugin(type: .destination))

    let out = await t.process(makeEvent())
    #expect(out != nil)
    let stamps = (out?.properties["stamps"] as? [any DCJSONValue])?.compactMap { $0 as? String } ?? []
    #expect(stamps == ["before", "enrich"])
}
