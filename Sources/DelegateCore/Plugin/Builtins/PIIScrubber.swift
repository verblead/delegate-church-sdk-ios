// Sources/DelegateCore/Plugin/Builtins/PIIScrubber.swift
// -----------------------------------------------------------------------------
// Built-in enrichment plugin. Strips email + phone fields from event
// properties + context when `DCConsent.analytics == false`.
//
// This is the belt-and-suspenders layer below ConsentGate — if a host app
// somehow lets a PII-bearing event into the timeline after consent was
// revoked, this plugin quietly removes the sensitive fields before the
// batch leaves the device.
// -----------------------------------------------------------------------------

import Foundation

public struct PIIScrubber: DCPlugin {
    public let type: DCPluginType = .enrichment
    private let consent: DCConsent

    /// Keys considered PII. Matches the web SDK scrub list in tracking-helpers.ts.
    private static let piiKeys: Set<String> = [
        "email", "email_address",
        "phone", "phone_number", "phone_e164", "phone_display",
        "ssn", "credit_card", "card_number",
    ]

    public init(consent: DCConsent = .shared) {
        self.consent = consent
    }

    public func process(_ event: DCEvent) async throws -> DCEvent? {
        // If analytics consent is granted, pass-through.
        if consent.isAllowed(.analytics) {
            return event
        }

        var out = event
        out.properties = Self.scrubDict(out.properties)
        out.context = Self.scrubDict(out.context)
        return out
    }

    // MARK: - Helpers

    internal static func scrubDict(_ dict: [String: any DCJSONValue]) -> [String: any DCJSONValue] {
        var filtered: [String: any DCJSONValue] = [:]
        for (k, v) in dict {
            if piiKeys.contains(k.lowercased()) {
                continue
            }
            // Recurse into nested dicts — event context often has `user`
            // sub-objects that may carry email/phone.
            if let nested = v as? [String: any DCJSONValue] {
                filtered[k] = scrubDict(nested)
            } else {
                filtered[k] = v
            }
        }
        return filtered
    }
}
