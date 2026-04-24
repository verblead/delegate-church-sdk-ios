// Tests/DelegateCoreTests/EventQueueTests.swift
// -----------------------------------------------------------------------------
// Verify queue eviction (drop-oldest at 1000), encryption roundtrip, overflow
// event emission, persistence across "restarts".
// -----------------------------------------------------------------------------

import Testing
import Foundation
@testable import DelegateCore

private func ephemeralDir(label: String = "queue-test") -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("delegate-sdk-tests")
        .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// Actor for thread-safe counter from Sendable emitter closures.
private actor OverflowCounter {
    var count: Int = 0
    func increment() { count += 1 }
    func read() -> Int { count }
}

@Test func queueEvictsOldestAtMax() async {
    let dir = ephemeralDir(label: "evict")
    let persistence = QueuePersistence(directory: dir, encryptPII: false)
    var config = EventQueue.Config()
    config.maxEvents = 5
    config.batchSize = 100          // don't auto-flush during test
    config.batchInterval = 9999
    let q = EventQueue(persistence: persistence, config: config)

    let counter = OverflowCounter()
    await q.setOverflowEmitter { _ in
        await counter.increment()
    }

    for i in 0..<10 {
        await q.enqueue(DCEvent(
            eventType: "e\(i)",
            anonymousId: "anon"
        ))
    }

    let pending = await q.pending()
    #expect(pending == 5)
    // Wait a moment for overflow Task dispatch.
    try? await Task.sleep(nanoseconds: 100_000_000)
    let overflowReceived = await counter.read()
    #expect(overflowReceived >= 1)
}

@Test func queuePersistsAcrossInstances() async {
    let dir = ephemeralDir(label: "persist")
    let persistence = QueuePersistence(directory: dir, encryptPII: false)
    var config = EventQueue.Config()
    config.batchSize = 100
    config.batchInterval = 9999

    let q1 = EventQueue(persistence: persistence, config: config)
    for i in 0..<3 {
        await q1.enqueue(DCEvent(eventType: "e\(i)", anonymousId: "anon"))
    }
    let pending1 = await q1.pending()
    #expect(pending1 == 3)

    // New instance reads from disk.
    let q2 = EventQueue(persistence: persistence, config: config)
    await q2.restoreFromDisk()
    let pending2 = await q2.pending()
    #expect(pending2 == 3)
}

// `.disabled` — skip on the unsigned CI simulator which lacks
// application-identifier entitlements. SecItemAdd returns -34018
// (errSecMissingEntitlement) in that environment. The on-device code
// path works correctly; this is purely a test-runner constraint.
// Re-enable once a signed test host is configured in CI.
@Test(.disabled("Keychain requires application-identifier entitlement; unsigned CI simulator returns errSecMissingEntitlement -34018"))
func encryptionRoundtrip() throws {
    let dir = ephemeralDir(label: "encrypt")
    let persistence = QueuePersistence(directory: dir, encryptPII: true)
    let plaintext = Data("hello world".utf8)
    let ct = try persistence.encrypt(plaintext)
    #expect(ct != plaintext)       // must change bytes
    let pt = try persistence.decrypt(ct)
    #expect(pt == plaintext)
}

@Test func encodeDecodeRoundtrip() throws {
    let event = DCEvent(
        eventType: "test.event",
        properties: ["count": 42 as Int, "label": "hello"] as [String: any DCJSONValue],
        anonymousId: "anon-xyz",
        userId: "u-1",
        context: ["library": ["name": "delegate-ios"] as [String: any DCJSONValue]] as [String: any DCJSONValue]
    )
    let data = try EventQueue.encode(event)
    let decoded = EventQueue.decode(data)
    #expect(decoded?.eventType == "test.event")
    #expect(decoded?.anonymousId == "anon-xyz")
    #expect(decoded?.userId == "u-1")
    #expect((decoded?.properties["count"] as? Int) == 42)
}
