// Sources/DelegateUI/DeeplinkBridge.swift
// -----------------------------------------------------------------------------
// Universal Link + custom URL scheme bridge. Host app calls these two entry
// points from `application(_:continue:restorationHandler:)` (Universal Link)
// and `application(_:open:options:)` / SwiftUI `.onOpenURL` (custom scheme).
//
// Responsibilities:
//   1. Extract `purl_token` query param.
//   2. Emit `mobile.deeplink_opened` event (handled in DCTracker).
//   3. Call `tracking-purl-resolve` edge fn to hydrate attribution context.
//   4. Surface the resolved campaign context to host via callback.
//
// The bridge is a thin wrapper — the heavy lifting happens server-side.
// -----------------------------------------------------------------------------

import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif
import DelegateCore

public enum DeeplinkBridge {
    /// Host-facing callback. Called with the resolved attribution context (if any).
    public typealias ResolvedHandler = @Sendable (DCAttributionContext?) -> Void

    /// Process a Universal Link from `NSUserActivity.webpageURL`.
    public static func handleUniversalLink(_ url: URL, onResolved: ResolvedHandler? = nil) {
        DCTracker.handleDeepLink(url)
        resolveAsync(url: url, onResolved: onResolved)
    }

    /// Process a custom scheme URL (e.g. `delegatechurch://open?purl_token=abc`).
    public static func handleCustomScheme(_ url: URL, onResolved: ResolvedHandler? = nil) {
        DCTracker.handleDeepLink(url)
        resolveAsync(url: url, onResolved: onResolved)
    }

    // MARK: - Resolver

    private static func resolveAsync(url: URL, onResolved: ResolvedHandler?) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            onResolved?(nil)
            return
        }
        let token = components.queryItems?.first(where: { $0.name == "purl_token" || $0.name == "p" })?.value
        guard let token, !token.isEmpty else {
            onResolved?(nil)
            return
        }

        let endpoint = DCAttribution.shared.purlResolveEndpoint
        guard let resolveURL = URL(string: endpoint) else {
            onResolved?(nil)
            return
        }

        var req = URLRequest(url: resolveURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["purl_token": token, "source": "ios_deeplink"]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        Task {
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                guard let http = response as? HTTPURLResponse, http.statusCode < 400 else {
                    onResolved?(nil)
                    return
                }
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                let campaignId = (json?["campaign_id"] as? String) ?? ""
                let context = DCAttributionContext(
                    purlToken: token,
                    campaignId: campaignId,
                    utm: json?["utm"] as? [String: String] ?? [:],
                    firstTouchAt: Date()
                )
                DCAttribution.shared.set(context)
                onResolved?(context)
            } catch {
                onResolved?(nil)
            }
        }
    }
}

// MARK: - SwiftUI convenience

#if canImport(SwiftUI)
@available(iOS 16.0, *)
public extension View {
    /// Attach the Delegate deeplink bridge to any view. Routes both
    /// `onOpenURL` (custom scheme) and `onContinueUserActivity` (Universal
    /// Link) to the bridge.
    func delegateDeeplinks(onResolved: DeeplinkBridge.ResolvedHandler? = nil) -> some View {
        self
            .onOpenURL { url in
                DeeplinkBridge.handleCustomScheme(url, onResolved: onResolved)
            }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                if let url = activity.webpageURL {
                    DeeplinkBridge.handleUniversalLink(url, onResolved: onResolved)
                }
            }
    }
}
#endif
