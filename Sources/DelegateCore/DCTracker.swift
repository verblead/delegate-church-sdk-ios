// Sources/DelegateCore/DCTracker.swift
// -----------------------------------------------------------------------------
// Public facade. Mirrors the web SDK public surface (see packages/tracking-sdk/src/index.ts).
//
//   DCTracker.initialize(writeKey:options:)
//   DCTracker.track(_:properties:)
//   DCTracker.identify(_:traits:)
//   DCTracker.page(_:properties:)
//   DCTracker.setConsent(_:_:)
//   DCTracker.setConsentBulk(_:)
//   DCTracker.reset()
//   DCTracker.attribution()
//   DCTracker.addPlugin(_:)
//   DCTracker.enableATTPrompt() async -> AttPromptResult
//
// Design: singleton by default (matches Segment + PostHog UX; easier for
// the 95% case of one-writeKey-per-app). Internal state is behind an actor.
// -----------------------------------------------------------------------------

import Foundation

// MARK: - Options

public struct DCOptions: Sendable {
    public var endpoint: String = "https://track.delegate.church/v1/batch"
    public var enableSKAN: Bool = true
    public var debug: Bool = false
    public var batchSize: Int = 20
    public var batchInterval: TimeInterval = 30
    public var maxQueueEvents: Int = 1000
    public var encryptQueuePII: Bool = true
    public var skanConversionEndpoint: String = "https://track.delegate.church/v1/skan/conversion"
    public var deferredDeeplinkEndpoint: String = "https://track.delegate.church/v1/deferred-deeplink-resolve"
    public var purlResolveEndpoint: String = "https://track.delegate.church/v1/purl/resolve"

    public init() {}
}

// MARK: - ATT result

public enum AttPromptResult: String, Sendable {
    case notDetermined
    case restricted
    case denied
    case authorized
    case unavailable
}

// MARK: - Facade

public final class DCTracker: @unchecked Sendable {
    public static let shared = DCTracker()

    private let state = DCTrackerState()
    private init() {}

    // MARK: - Initialize

    /// Configure the SDK. Safe to call multiple times (later calls no-op
    /// unless writeKey changed, matching web SDK + PostHog behavior).
    public static func initialize(writeKey: String, options: DCOptions = .init()) {
        Task { await shared.state.configure(writeKey: writeKey, options: options) }
    }

    /// Async variant for host apps that want to wait for restoration
    /// before emitting events (rare but useful in tests).
    public static func initializeAsync(writeKey: String, options: DCOptions = .init()) async {
        await shared.state.configure(writeKey: writeKey, options: options)
    }

    // MARK: - Track API

    // Properties map type uses `any Sendable` values (not `Any`) so the dict
    // can cross Task / actor isolation boundaries without Swift 6 strict-
    // concurrency violations. Host apps migrating from pre-release builds
    // change `[String: Any]` → `[String: any Sendable]`; built-in types
    // (String, Int, Double, Bool, URL, Date) all already conform.
    public static func track(_ name: String, properties: [String: any Sendable]? = nil) {
        Task { await shared.state.track(eventType: name, properties: properties) }
    }

    public static func identify(_ userId: String, traits: [String: any Sendable]? = nil) {
        DCIdentity.shared.setUserId(userId)
        if let traits { DCIdentity.shared.mergeTraits(traits) }

        var props: [String: any Sendable] = [:]
        if let traits { props["traits"] = traits }
        Task { await shared.state.track(eventType: "$identify", properties: props) }
    }

    public static func page(_ name: String, properties: [String: any Sendable]? = nil) {
        var props: [String: any Sendable] = properties ?? [:]
        props["page_name"] = name
        Task { await shared.state.track(eventType: "$page", properties: props) }
    }

    // MARK: - Consent

    public static func setConsent(_ category: DCConsentCategory, _ allowed: Bool) {
        DCConsent.shared.set(category, allowed: allowed)
        let props: [String: any Sendable] = [
            "category": category.rawValue,
            "allowed": allowed,
        ]
        Task { await shared.state.track(eventType: "consent.updated", properties: props) }
    }

    public static func setConsentBulk(_ map: [DCConsentCategory: Bool]) {
        DCConsent.shared.setBulk(map)
        var props: [String: any Sendable] = [:]
        for (k, v) in map { props[k.rawValue] = v }
        Task { await shared.state.track(eventType: "consent.updated_bulk", properties: props) }
    }

    // MARK: - Reset

    public static func reset() {
        Task { await shared.state.reset() }
    }

    // MARK: - Attribution

    public static func attribution() -> DCAttributionContext? {
        DCAttribution.shared.current()
    }

    // MARK: - Plugins

    public static func addPlugin(_ plugin: DCPlugin) {
        Task { await shared.state.addPlugin(plugin) }
    }

    // MARK: - ATT

    /// Opt-in ATT prompt. By default the SDK does not prompt (first-party
    /// analytics to our own domain). Host apps running paid acquisition
    /// call this to surface the system prompt + enable IDFA capture.
    public static func enableATTPrompt() async -> AttPromptResult {
        await shared.state.enableATTPrompt()
    }

    // MARK: - Flush (test + lifecycle hook)

    /// Force an immediate flush. Called by the BackgroundDrainer and on
    /// app foreground.
    public static func flush() async {
        await shared.state.flush()
    }

    // MARK: - Deep link handoff (host -> SDK)

    /// Called by `DeeplinkBridge` when a Universal Link or custom scheme arrives.
    /// Extracts PURL token and records attribution.
    public static func handleDeepLink(_ url: URL) {
        Task { await shared.state.handleDeepLink(url) }
    }

    // MARK: - Push token forwarding (for DelegatePush)

    /// Called by the host's AppDelegate via `DelegatePush.registerToken()`.
    public static func setPushToken(_ tokenHex: String) {
        Task { await shared.state.setPushToken(tokenHex) }
    }
}

// MARK: - State actor

internal actor DCTrackerState {
    private var writeKey: String?
    private var options: DCOptions = .init()
    private var timeline: DCTimeline?
    private var queue: EventQueue?
    private var transport: HTTPTransport?
    private var anonymousId: String = ""
    private var context: DCContext?
    private var configured: Bool = false

    // MARK: - Configure

    func configure(writeKey: String, options: DCOptions) async {
        if configured, self.writeKey == writeKey { return }

        self.writeKey = writeKey
        self.options = options
        DCLog.debugEnabled = options.debug

        // Resolve anonymous ID + context
        self.anonymousId = ContextCollector.resolveAnonymousId()
        self.context = ContextCollector.collect(anonymousId: self.anonymousId)

        // Propagate resolver endpoints to the attribution layer
        DCAttribution.shared.purlResolveEndpoint = options.purlResolveEndpoint
        DCAttribution.shared.deferredDeeplinkEndpoint = options.deferredDeeplinkEndpoint

        // Queue + persistence
        let dir = Self.queueDirectory()
        let persistence = QueuePersistence(directory: dir, encryptPII: options.encryptQueuePII)
        var qconfig = EventQueue.Config()
        qconfig.batchSize = options.batchSize
        qconfig.batchInterval = options.batchInterval
        qconfig.maxEvents = options.maxQueueEvents
        let queue = EventQueue(persistence: persistence, config: qconfig)
        self.queue = queue

        // Transport
        if let url = URL(string: options.endpoint) {
            let transport = HTTPTransport(endpoint: url, writeKey: writeKey)
            self.transport = transport
            await queue.setTransport(transport)
        }

        // Timeline + default plugins
        let timeline = DCTimeline()
        await timeline.add(IdempotencyKeyAdder())
        await timeline.add(ChurchContextEnricher())
        await timeline.add(PIIScrubber())
        await timeline.add(BatchDestination(queue: queue))
        self.timeline = timeline

        // Overflow emitter routes back through the timeline
        let tl = timeline
        await queue.setOverflowEmitter { [weak tl] event in
            _ = await tl?.process(event)
        }

        // Restore any events persisted from a prior session
        await queue.restoreFromDisk()

        // Register BG task
        BackgroundDrainer.register { [weak self] in
            await self?.flush()
        }

        configured = true

        // Fire sdk_initialized event
        await track(eventType: "mobile.sdk_initialized", properties: [
            "sdk_version": DCVersion.string,
        ])
    }

    // MARK: - Track

    func track(eventType: String, properties: [String: any Sendable]?) async {
        guard configured, let timeline, let context else {
            DCLog.debug("track before initialize — dropping \(eventType)")
            return
        }

        // Gate: if analytics consent missing AND event isn't a consent event itself, drop.
        // security_essential events (like sdk_initialized) still pass.
        let allowedPrefixes = ["consent.", "mobile.sdk_initialized"]
        let isAllowedWithoutAnalytics = allowedPrefixes.contains(where: { eventType.hasPrefix($0) })
        if !isAllowedWithoutAnalytics && !DCConsent.shared.isAllowed(.analytics) {
            DCLog.debug("dropped \(eventType) (analytics consent not granted)")
            return
        }

        // wrapProps takes [String: Any] — [String: any Sendable] implicitly
        // converts to it (Sendable is-a Any), no cast required.
        let wrapped = wrapProps(properties ?? [:])
        let event = DCEvent(
            eventType: eventType,
            properties: wrapped,
            anonymousId: anonymousId,
            userId: DCIdentity.shared.userId,
            context: context.asDictionary()
        )

        _ = await timeline.process(event)
    }

    // MARK: - Lifecycle

    func flush() async {
        await queue?.flushIfDue(force: true)
    }

    func reset() async {
        guard let queue else { return }
        await DCReset.perform(queue: queue)
    }

    // MARK: - Plugins

    func addPlugin(_ plugin: DCPlugin) async {
        await timeline?.add(plugin)
    }

    // MARK: - ATT

    func enableATTPrompt() async -> AttPromptResult {
        #if canImport(AppTrackingTransparency) && os(iOS)
        return await DCATT.requestAuthorization()
        #else
        return .unavailable
        #endif
    }

    // MARK: - Deep link

    func handleDeepLink(_ url: URL) async {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let token = components.queryItems?.first(where: { $0.name == "purl_token" || $0.name == "p" })?.value
        if let token, !token.isEmpty {
            DCAttribution.shared.recordDeeplink(purlToken: token, url: url)
            let props: [String: any Sendable] = [
                "url": url.absoluteString,
                "purl_token": token,
            ]
            await track(eventType: "mobile.deeplink_opened", properties: props)
        } else {
            let props: [String: any Sendable] = ["url": url.absoluteString]
            await track(eventType: "mobile.deeplink_opened", properties: props)
        }
    }

    // MARK: - Push

    func setPushToken(_ tokenHex: String) async {
        context?.pushToken = tokenHex
        // Persist so subsequent sessions remember it.
        UserDefaults.standard.set(tokenHex, forKey: "dc.push_token")
    }

    // MARK: - Helpers

    private func wrapProps(_ dict: [String: Any]) -> [String: any DCJSONValue] {
        var out: [String: any DCJSONValue] = [:]
        for (k, v) in dict {
            out[k] = coerce(v)
        }
        return out
    }

    private func coerce(_ v: Any) -> any DCJSONValue {
        switch v {
        case let s as String: return s
        case let i as Int: return i
        case let i as Int64: return i
        case let d as Double: return d
        case let b as Bool: return b
        case is NSNull: return DCNull()
        case let arr as [Any]: return arr.map { coerce($0) } as [any DCJSONValue]
        case let d as [String: Any]:
            var inner: [String: any DCJSONValue] = [:]
            for (k, vv) in d { inner[k] = coerce(vv) }
            return inner
        default: return String(describing: v)
        }
    }

    private static func queueDirectory() -> URL {
        let fm = FileManager.default
        let base = (try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fm.temporaryDirectory
        return base.appendingPathComponent("Delegate/Queue", isDirectory: true)
    }
}
