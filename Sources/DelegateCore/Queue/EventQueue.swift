// Sources/DelegateCore/Queue/EventQueue.swift
// -----------------------------------------------------------------------------
// File-backed offline queue. Per spec §B.4:
//
//   - batch trigger: 20 events OR 30s, whichever first
//   - max 1000 events queued; drop-oldest with `mobile.queue_overflow` emission
//   - flush on app foreground
//   - exponential backoff retry (2s → 60s cap, stop after 24h)
//
// Thread-safety: actor-isolated. All mutating state guarded by actor reentrancy.
// -----------------------------------------------------------------------------

import Foundation

public actor EventQueue {
    // MARK: - Configuration

    public struct Config: Sendable {
        public var maxEvents: Int = 1000
        public var batchSize: Int = 20
        public var batchInterval: TimeInterval = 30
        public var retryPolicy: DCRetryPolicy = DCRetryPolicy()

        public init() {}
    }

    // MARK: - State

    private var buffer: [DCEvent] = []
    private var persistence: QueuePersistence
    private var transport: HTTPTransport?
    private var config: Config
    private var flushTask: Task<Void, Never>?
    private var lastFlushAt: Date = .distantPast
    private var overflowEmitter: (@Sendable (DCEvent) async -> Void)?

    // MARK: - Init

    public init(persistence: QueuePersistence, config: Config = Config(), transport: HTTPTransport? = nil) {
        self.persistence = persistence
        self.config = config
        self.transport = transport
    }

    /// Set the transport post-init (DCTracker initializes queue first, then
    /// transport, because the transport needs the write key).
    public func setTransport(_ transport: HTTPTransport) {
        self.transport = transport
    }

    /// Hook called when queue overflows — injected by DCTracker so the
    /// overflow event re-enters the timeline (rather than being added
    /// raw to the queue, which would recurse forever on persistent overflow).
    public func setOverflowEmitter(_ emitter: @Sendable @escaping (DCEvent) async -> Void) {
        self.overflowEmitter = emitter
    }

    /// Rehydrate in-memory buffer from disk on SDK init.
    public func restoreFromDisk() async {
        do {
            let lines = try persistence.readAllLines()
            for line in lines {
                // Attempt to decrypt (falls through to plaintext if wasn't encrypted)
                let plain: Data
                if let decrypted = try? persistence.decrypt(line) {
                    plain = decrypted
                } else {
                    plain = line
                }
                guard let event = Self.decode(plain) else { continue }
                if buffer.count < config.maxEvents {
                    buffer.append(event)
                }
            }
            DCLog.debug("restored \(buffer.count) events from disk")
        } catch {
            DCLog.warn("restoreFromDisk failed: \(error)")
        }
    }

    /// Count of in-memory events (test hook).
    public func pending() -> Int { buffer.count }

    // MARK: - Enqueue

    public func enqueue(_ event: DCEvent) async {
        // Drop-oldest eviction when queue is full.
        if buffer.count >= config.maxEvents {
            let droppedCount = buffer.count - config.maxEvents + 1
            buffer.removeFirst(droppedCount)

            // Emit a queue_overflow event via the emitter so it goes through
            // the timeline (idempotency key, enrichment, etc).
            if let emitter = overflowEmitter {
                var props: [String: any DCJSONValue] = [:]
                props["dropped_count"] = droppedCount
                props["queue_max"] = config.maxEvents
                let overflow = DCEvent(
                    eventType: "mobile.queue_overflow",
                    properties: props,
                    anonymousId: event.anonymousId
                )
                Task { await emitter(overflow) }
            }
        }

        buffer.append(event)

        // Persist to disk (eagerly — survives SIGKILL).
        do {
            var data = try Self.encode(event)
            if persistence.encryptPII {
                data = try persistence.encrypt(data)
            }
            try persistence.append(data)
        } catch {
            DCLog.warn("enqueue persist failed: \(error)")
        }

        // Trigger flush if threshold hit.
        if buffer.count >= config.batchSize {
            await flushIfDue(force: true)
        } else {
            scheduleFlush()
        }
    }

    // MARK: - Flush

    /// Flush current buffer to transport. Called on timer, foreground,
    /// BG task, and explicit DCTracker.flush().
    public func flushIfDue(force: Bool = false) async {
        guard let transport else {
            DCLog.debug("flushIfDue: no transport configured")
            return
        }
        guard !buffer.isEmpty else { return }

        // Rate-limit unless forced.
        let now = Date()
        if !force, now.timeIntervalSince(lastFlushAt) < 1 {
            return
        }
        lastFlushAt = now

        // Chunk into batches of batchSize.
        var events = buffer
        buffer.removeAll(keepingCapacity: true)

        let firstAttempt = Date()
        var attempt = 1

        while !events.isEmpty {
            let chunk = Array(events.prefix(config.batchSize))
            do {
                let result = try await transport.sendBatch(chunk)
                if result.retryable {
                    // Server wants us to back off — re-queue + break loop.
                    buffer.insert(contentsOf: events, at: 0)
                    let elapsed = Date().timeIntervalSince(firstAttempt)
                    if config.retryPolicy.shouldRetry(elapsed: elapsed) {
                        let delay = config.retryPolicy.delay(forAttempt: attempt)
                        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                        attempt += 1
                        events = buffer
                        buffer.removeAll(keepingCapacity: true)
                        continue
                    } else {
                        DCLog.warn("retry budget exhausted; keeping \(buffer.count) events queued")
                        return
                    }
                }
                // Success — drop chunk from events.
                events.removeFirst(chunk.count)
            } catch DCTransportError.nonRetryable(let status, _) {
                DCLog.warn("non-retryable transport error \(status); dropping batch of \(chunk.count)")
                events.removeFirst(chunk.count)
            } catch {
                // Network / serialization failure — re-queue + retry.
                buffer.insert(contentsOf: events, at: 0)
                let elapsed = Date().timeIntervalSince(firstAttempt)
                if config.retryPolicy.shouldRetry(elapsed: elapsed) {
                    let delay = config.retryPolicy.delay(forAttempt: attempt)
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    attempt += 1
                    events = buffer
                    buffer.removeAll(keepingCapacity: true)
                    continue
                } else {
                    DCLog.warn("retry budget exhausted after network failure")
                    return
                }
            }
        }

        // Rewrite persistence with remaining buffer.
        do {
            var encoded: [Data] = []
            for ev in buffer {
                var data = try Self.encode(ev)
                if persistence.encryptPII {
                    data = try persistence.encrypt(data)
                }
                encoded.append(data)
            }
            try persistence.rewrite(encoded)
        } catch {
            DCLog.warn("post-flush rewrite failed: \(error)")
        }
    }

    /// Schedule a deferred flush at batchInterval.
    private func scheduleFlush() {
        flushTask?.cancel()
        let interval = config.batchInterval
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await self.flushIfDue()
        }
    }

    // MARK: - Reset

    public func reset() async {
        buffer.removeAll()
        flushTask?.cancel()
        flushTask = nil
        try? persistence.clear()
    }

    // MARK: - Encode / Decode

    internal static func encode(_ event: DCEvent) throws -> Data {
        let dict = event.asJSONDictionary()
        return try JSONSerialization.data(withJSONObject: dict, options: [])
    }

    internal static func decode(_ data: Data) -> DCEvent? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let eventType = json["event_type"] as? String,
              let anonId = json["anonymous_id"] as? String else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let ts = (json["timestamp"] as? String).flatMap { iso.date(from: $0) } ?? Date()

        return DCEvent(
            eventType: eventType,
            properties: rewrapJSON(json["properties"] as? [String: Any] ?? [:]),
            timestamp: ts,
            idempotencyKey: json["idempotency_key"] as? String,
            anonymousId: anonId,
            userId: json["user_id"] as? String,
            context: rewrapJSON(json["context"] as? [String: Any] ?? [:])
        )
    }

    /// Coerce an untyped `[String: Any]` back into `[String: any DCJSONValue]`.
    private static func rewrapJSON(_ dict: [String: Any]) -> [String: any DCJSONValue] {
        var out: [String: any DCJSONValue] = [:]
        for (k, v) in dict {
            out[k] = rewrapValue(v)
        }
        return out
    }

    private static func rewrapValue(_ v: Any) -> any DCJSONValue {
        switch v {
        case let s as String: return s
        case let i as Int: return i
        case let i as Int64: return i
        case let d as Double: return d
        case let b as Bool: return b
        case is NSNull: return DCNull()
        case let arr as [Any]: return arr.map { rewrapValue($0) } as [any DCJSONValue]
        case let dict as [String: Any]: return rewrapJSON(dict)
        default: return String(describing: v)
        }
    }
}
