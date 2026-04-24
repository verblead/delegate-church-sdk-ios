// Sources/DelegateCore/Attribution/InstallReceipt.swift
// -----------------------------------------------------------------------------
// Deferred deeplink resolution on first launch (spec §B.8).
//
// On first launch after install, we POST a device-fingerprint hash to the
// `tracking-deferred-deeplink-resolve` edge fn. The server looks up whether
// anyone clicked a PURL matching this fingerprint within the last 24h
// (fingerprint = HMAC(IP_prefix + UA_family + viewport_bucket + hour, server-secret)).
//
// Matching is probabilistic (no IDFA post-ATT), but good enough for the
// hour-bucketed use case. If no match, we just emit `mobile.install_receipt_checked`
// with `resolved=false` and move on.
//
// If the endpoint is not yet deployed (returns 404), we log a warning and
// mark the receipt as checked so we don't hammer the edge fn on every launch.
// -----------------------------------------------------------------------------

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

public enum InstallReceipt {
    private static let checkedKey = "dc.install_receipt.checked_at"

    /// Run once per install. Idempotent — no-ops if already resolved.
    public static func checkIfNeeded() async {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: checkedKey) != nil {
            return // already checked
        }

        let fingerprint = buildFingerprint()
        let endpoint = DCAttribution.shared.deferredDeeplinkEndpoint
        guard let url = URL(string: endpoint) else {
            defaults.set(Date(), forKey: checkedKey)
            return
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "fingerprint_hash": fingerprint,
            "platform": "ios",
        ])

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                defaults.set(Date(), forKey: checkedKey)
                return
            }

            if http.statusCode == 404 {
                DCLog.warn("deferred-deeplink-resolve endpoint not deployed (404) — skipping install receipt")
                defaults.set(Date(), forKey: checkedKey)
                return
            }

            guard (200..<300).contains(http.statusCode) else {
                // Don't mark checked — try again next launch
                DCLog.warn("install_receipt non-2xx: \(http.statusCode)")
                return
            }

            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let resolved = json["resolved"] as? Bool, resolved,
               let purlToken = json["purl_token"] as? String {
                let campaignId = json["campaign_id"] as? String ?? ""
                let utm = json["utm"] as? [String: String] ?? [:]
                let ctx = DCAttributionContext(
                    purlToken: purlToken,
                    campaignId: campaignId,
                    utm: utm,
                    source: "deferred_deeplink"
                )
                DCAttribution.shared.set(ctx)
                DCTracker.track("mobile.install_attributed", properties: [
                    "purl_token": purlToken,
                    "campaign_id": campaignId,
                    "resolution": "deferred_fingerprint",
                ])
            } else {
                DCTracker.track("mobile.install_receipt_checked", properties: [
                    "resolved": false,
                ])
            }

            defaults.set(Date(), forKey: checkedKey)
        } catch {
            DCLog.warn("install_receipt network error: \(error)")
            // don't mark — try again next launch
        }
    }

    // MARK: - Fingerprint

    /// Build a coarse, consent-respecting device fingerprint. We deliberately
    /// avoid persistent identifiers; this is a one-shot probabilistic match
    /// bucketed to the hour.
    private static func buildFingerprint() -> String {
        let locale = Locale.current.identifier
        let tz = TimeZone.current.identifier
        let platform = "ios"
        let hourBucket = Int(Date().timeIntervalSince1970 / 3600)
        let input = "\(platform)|\(locale)|\(tz)|\(hourBucket)"
        #if canImport(CryptoKit)
        let hash = SHA256.hash(data: Data(input.utf8))
        return hash.compactMap { String(format: "%02x", $0) }.joined()
        #else
        return input
        #endif
    }
}
