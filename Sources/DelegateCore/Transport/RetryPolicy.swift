// Sources/DelegateCore/Transport/RetryPolicy.swift
// -----------------------------------------------------------------------------
// Exponential backoff retry policy per spec §B.4:
//
//   attempt 1 → 2s
//   attempt 2 → 4s
//   attempt 3 → 8s
//   attempt 4 → 16s
//   attempt 5 → 32s
//   attempt 6+ → 60s (cap)
//
// Stop retrying after 24h continuous failure (queue persists; retries on
// next app open).
// -----------------------------------------------------------------------------

import Foundation

public struct DCRetryPolicy: Sendable {
    /// Max attempts before the current drain cycle gives up. Queue stays
    /// intact — next foreground/BG-task attempt tries again.
    public let maxDuration: TimeInterval
    /// Jitter ±20% to avoid thundering-herd after network outages.
    public let jitterFraction: Double

    public init(maxDuration: TimeInterval = 24 * 60 * 60, jitterFraction: Double = 0.2) {
        self.maxDuration = maxDuration
        self.jitterFraction = jitterFraction
    }

    /// Compute delay for a 1-indexed attempt number.
    public func delay(forAttempt attempt: Int) -> TimeInterval {
        let base: Double
        switch attempt {
        case ..<1: base = 0
        case 1: base = 2
        case 2: base = 4
        case 3: base = 8
        case 4: base = 16
        case 5: base = 32
        default: base = 60
        }
        let jitter = base * jitterFraction * Double.random(in: -1...1)
        return max(0, base + jitter)
    }

    /// Should we keep retrying given the elapsed time since first failure?
    public func shouldRetry(elapsed: TimeInterval) -> Bool {
        elapsed < maxDuration
    }
}
