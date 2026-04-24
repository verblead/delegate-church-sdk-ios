// Tests/DelegateCoreTests/TransportTests.swift
// -----------------------------------------------------------------------------
// Retry policy semantics + gzip sanity.
// -----------------------------------------------------------------------------

import Testing
import Foundation
@testable import DelegateCore

@Test func retryPolicyLadder() {
    let p = DCRetryPolicy(jitterFraction: 0)
    #expect(p.delay(forAttempt: 1) == 2)
    #expect(p.delay(forAttempt: 2) == 4)
    #expect(p.delay(forAttempt: 3) == 8)
    #expect(p.delay(forAttempt: 4) == 16)
    #expect(p.delay(forAttempt: 5) == 32)
    #expect(p.delay(forAttempt: 6) == 60)
    #expect(p.delay(forAttempt: 7) == 60)
    #expect(p.delay(forAttempt: 99) == 60)
}

@Test func retryBudgetStopsAfter24h() {
    let p = DCRetryPolicy()
    #expect(p.shouldRetry(elapsed: 60 * 60) == true)
    #expect(p.shouldRetry(elapsed: 23 * 60 * 60) == true)
    #expect(p.shouldRetry(elapsed: 24 * 60 * 60) == false)
    #expect(p.shouldRetry(elapsed: 48 * 60 * 60) == false)
}

@Test func gzipRoundtripStructure() {
    let payload = Data(String(repeating: "abcde", count: 100).utf8)
    let gzipped = HTTPTransport.gzip(payload)
    #expect(gzipped != nil)
    // gzip magic: 0x1f 0x8b
    if let g = gzipped {
        #expect(g.count >= 2)
        #expect(g[0] == 0x1f)
        #expect(g[1] == 0x8b)
    }
}
