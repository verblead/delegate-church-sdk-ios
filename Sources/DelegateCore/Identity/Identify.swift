// Sources/DelegateCore/Identity/Identify.swift
// -----------------------------------------------------------------------------
// Persistent identity store. Holds the current `userId` + user traits across
// app launches. Cleared by `DCTracker.reset()`.
//
// Thread-safety: wrapped with a lock since identity can be read by any
// timeline plugin and written from main-actor-bound UI code.
// -----------------------------------------------------------------------------

import Foundation

public final class DCIdentity: @unchecked Sendable {
    public static let shared = DCIdentity()

    private let lock = NSLock()
    private let defaults: UserDefaults

    private let userIdKey = "dc.identity.user_id"
    private let traitsKey = "dc.identity.traits"

    internal init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - userId

    public var userId: String? {
        lock.lock(); defer { lock.unlock() }
        return defaults.string(forKey: userIdKey)
    }

    public func setUserId(_ id: String?) {
        lock.lock(); defer { lock.unlock() }
        if let id {
            defaults.set(id, forKey: userIdKey)
        } else {
            defaults.removeObject(forKey: userIdKey)
        }
    }

    // MARK: - traits

    public var traits: [String: Any] {
        lock.lock(); defer { lock.unlock() }
        if let data = defaults.data(forKey: traitsKey),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return dict
        }
        return [:]
    }

    // Trait dictionaries use `any Sendable` values for Swift 6 concurrency
    // safety (they may cross Task/actor boundaries via DCTracker). Built-in
    // JSON-compatible types (String, Int, Double, Bool, URL, Date) all
    // already conform, so host-app migration is a type-signature swap only.
    public func mergeTraits(_ new: [String: any Sendable]) {
        lock.lock()
        var current = (try? JSONSerialization.jsonObject(
            with: defaults.data(forKey: traitsKey) ?? Data()
        ) as? [String: Any]) ?? [:]
        for (k, v) in new { current[k] = v }
        if let data = try? JSONSerialization.data(withJSONObject: current) {
            defaults.set(data, forKey: traitsKey)
        }
        lock.unlock()
    }

    public func setTraits(_ new: [String: any Sendable]) {
        lock.lock()
        // JSONSerialization accepts Any; [String: any Sendable] implicitly
        // converts for this call.
        if let data = try? JSONSerialization.data(withJSONObject: new) {
            defaults.set(data, forKey: traitsKey)
        }
        lock.unlock()
    }

    // MARK: - reset

    public func reset() {
        lock.lock()
        defaults.removeObject(forKey: userIdKey)
        defaults.removeObject(forKey: traitsKey)
        lock.unlock()
    }
}
