// Sources/DelegateCore/Consent/ATT.swift
// -----------------------------------------------------------------------------
// App Tracking Transparency opt-in. Only prompts when the host app explicitly
// calls `DCTracker.enableATTPrompt()`. Default posture is NO prompt (see spec
// §B.6) — first-party analytics to our own domain does not meet Apple's
// cross-company tracking definition.
// -----------------------------------------------------------------------------

import Foundation
#if canImport(AppTrackingTransparency)
import AppTrackingTransparency
import AdSupport
#endif

public enum DCATT {
    /// Present the system prompt. Returns the user's decision.
    public static func requestAuthorization() async -> AttPromptResult {
        #if canImport(AppTrackingTransparency) && os(iOS)
        if #available(iOS 14.5, *) {
            let status = await ATTrackingManager.requestTrackingAuthorization()
            switch status {
            case .notDetermined: return .notDetermined
            case .restricted: return .restricted
            case .denied: return .denied
            case .authorized: return .authorized
            @unknown default: return .unavailable
            }
        }
        return .unavailable
        #else
        return .unavailable
        #endif
    }

    /// Current IDFA if ATT authorized, else nil. Never prompts — read-only.
    public static func currentIDFA() -> String? {
        #if canImport(AppTrackingTransparency) && os(iOS)
        if #available(iOS 14.5, *) {
            guard ATTrackingManager.trackingAuthorizationStatus == .authorized else { return nil }
            let idfa = ASIdentifierManager.shared().advertisingIdentifier
            // All-zeros UUID means the user opted out even though status reports authorized.
            if idfa.uuidString == "00000000-0000-0000-0000-000000000000" { return nil }
            return idfa.uuidString
        }
        #endif
        return nil
    }
}
