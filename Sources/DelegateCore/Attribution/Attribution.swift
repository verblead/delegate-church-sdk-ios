// Sources/DelegateCore/Attribution/Attribution.swift
// -----------------------------------------------------------------------------
// Attribution context store. Persists PURL token + UTM + first-touch identity
// across app launches in UserDefaults.
//
// Filled from three sources:
//   1. DeeplinkBridge (Universal Link / custom scheme with `?purl_token=`)
//   2. InstallReceipt (deferred deeplink fingerprint resolved on first launch)
//   3. Host app setting manual attribution (rare, but useful for QR+SMS)
// -----------------------------------------------------------------------------

import Foundation

public struct DCAttributionContext: Sendable, Codable, Equatable {
    public let purlToken: String
    public let campaignId: String
    public let utm: [String: String]
    public let firstTouchAt: Date
    public var source: String?

    public init(
        purlToken: String,
        campaignId: String,
        utm: [String: String] = [:],
        firstTouchAt: Date = Date(),
        source: String? = nil
    ) {
        self.purlToken = purlToken
        self.campaignId = campaignId
        self.utm = utm
        self.firstTouchAt = firstTouchAt
        self.source = source
    }
}

public final class DCAttribution: @unchecked Sendable {
    public static let shared = DCAttribution()

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let storageKey = "dc.attribution.context"

    /// Endpoint configured by DCTracker on init. Guarded by `lock` so writes
    /// from the DCTracker actor can race with reads from DeeplinkBridge tasks.
    private var _purlResolveEndpoint: String = "https://track.delegate.church/v1/purl/resolve"
    private var _deferredDeeplinkEndpoint: String = "https://track.delegate.church/v1/deferred-deeplink-resolve"

    public var purlResolveEndpoint: String {
        get { lock.lock(); defer { lock.unlock() }; return _purlResolveEndpoint }
        set { lock.lock(); _purlResolveEndpoint = newValue; lock.unlock() }
    }
    public var deferredDeeplinkEndpoint: String {
        get { lock.lock(); defer { lock.unlock() }; return _deferredDeeplinkEndpoint }
        set { lock.lock(); _deferredDeeplinkEndpoint = newValue; lock.unlock() }
    }

    internal init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func current() -> DCAttributionContext? {
        lock.lock(); defer { lock.unlock() }
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(DCAttributionContext.self, from: data)
    }

    public func set(_ context: DCAttributionContext) {
        lock.lock(); defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(context) {
            defaults.set(data, forKey: storageKey)
        }
    }

    /// Record a fresh deeplink hit. Preserves first-touch if already set.
    public func recordDeeplink(purlToken: String, url: URL) {
        if current() != nil { return }
        let utm = Self.extractUTM(from: url)
        let ctx = DCAttributionContext(
            purlToken: purlToken,
            campaignId: utm["utm_campaign"] ?? "",
            utm: utm,
            source: "universal_link"
        )
        set(ctx)
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        defaults.removeObject(forKey: storageKey)
    }

    // MARK: - UTM extraction

    internal static func extractUTM(from url: URL) -> [String: String] {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else { return [:] }
        var utm: [String: String] = [:]
        for item in items where item.name.hasPrefix("utm_") {
            if let v = item.value { utm[item.name] = v }
        }
        return utm
    }
}
