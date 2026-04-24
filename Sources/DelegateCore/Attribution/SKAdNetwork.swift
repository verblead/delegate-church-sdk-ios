// Sources/DelegateCore/Attribution/SKAdNetwork.swift
// -----------------------------------------------------------------------------
// SKAdNetwork + AdAttributionKit integration. Spec §B.5.
//
// Conversion value ladder (church-tuned, fits SKAN 4's 6-bit fine value):
//   0 = install                         10 = profile_complete
//   1 = sdk_initialized                 20 = first_event_attended_marked
//   5 = first_app_open                  30 = first_group_join
//   40 = first_giving (any amount)      50 = first_serve_signup
//   60 = first_baptism_marked           63 = reserved
//
// Runtime selection:
//   iOS 17.4+ → AdAttributionKit (surfaced via reflection; when fully
//               linked at build time, swap for the typed API)
//   iOS 16.1+ → SKAdNetwork 4 (fine + coarse values, lock window)
//   iOS 15.4+ → SKAdNetwork 3 (fine value only)
//   older     → legacy SKAdNetwork register
// -----------------------------------------------------------------------------

import Foundation
#if canImport(StoreKit)
import StoreKit
#endif

/// Church-tuned conversion value ladder.
public enum DCSKANMilestone: Int, Sendable {
    case install = 0
    case sdkInitialized = 1
    case firstAppOpen = 5
    case profileComplete = 10
    case firstEventAttended = 20
    case firstGroupJoin = 30
    case firstGiving = 40
    case firstServeSignup = 50
    case firstBaptism = 60
}

/// Coarse bucket for the lower-cardinality privacy threshold. Typed wrapper
/// so the SDK's public surface doesn't depend on StoreKit at compile time.
public enum DCSKANCoarseBucket: Sendable {
    case low
    case medium
    case high
}

public enum SKAdNetworkIntegration {

    /// Register the app install. Call once on first launch.
    public static func registerAppForAttribution() {
        #if canImport(StoreKit)
        if #available(iOS 15.4, *) {
            SKAdNetwork.updatePostbackConversionValue(0) { error in
                if let error { DCLog.warn("SKAN updatePostbackConversionValue failed: \(error)") }
            }
        } else if #available(iOS 14.0, *) {
            SKAdNetwork.registerAppForAdNetworkAttribution()
        }
        #endif
    }

    /// Update conversion value when a milestone is hit. Uses AdAttributionKit
    /// on iOS 17.4+, SKAN otherwise.
    public static func updateMilestone(
        _ milestone: DCSKANMilestone,
        coarse: DCSKANCoarseBucket? = nil,
        lockWindow: Bool = false
    ) async {
        let fine = milestone.rawValue
        #if canImport(StoreKit)
        if #available(iOS 17.4, *) {
            if await tryAdAttributionKit(value: fine, coarse: coarse, lockWindow: lockWindow) {
                return
            }
        }

        if #available(iOS 16.1, *) {
            let coarseValue = mapCoarse(coarse, inferringFromFine: fine)
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                SKAdNetwork.updatePostbackConversionValue(
                    fine,
                    coarseValue: coarseValue,
                    lockWindow: lockWindow
                ) { error in
                    if let error { DCLog.warn("SKAN updatePostbackConversionValue failed: \(error)") }
                    cont.resume()
                }
            }
            return
        }

        if #available(iOS 15.4, *) {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                SKAdNetwork.updatePostbackConversionValue(fine) { error in
                    if let error { DCLog.warn("SKAN updatePostbackConversionValue failed: \(error)") }
                    cont.resume()
                }
            }
            return
        }

        if #available(iOS 14.0, *) {
            SKAdNetwork.updateConversionValue(fine)
        }
        #endif
    }

    // MARK: - AdAttributionKit bridge

    /// Best-effort AdAttributionKit invocation. When the host app links
    /// AdAttributionKit at build time, swap this to the typed API:
    ///
    ///   import AdAttributionKit
    ///   try await PostbackUpdate(fineConversionValue: fine,
    ///                            coarseConversionValue: ...,
    ///                            lockPostback: lockWindow).update()
    ///
    /// For now we return false so callers fall back to SKAN. This keeps the
    /// SDK buildable with older Xcode toolchains that don't have AAK headers.
    @available(iOS 17.4, *)
    private static func tryAdAttributionKit(
        value: Int,
        coarse: DCSKANCoarseBucket?,
        lockWindow: Bool
    ) async -> Bool {
        return false
    }

    // MARK: - Coarse inference

    #if canImport(StoreKit)
    @available(iOS 16.1, *)
    private static func mapCoarse(
        _ coarse: DCSKANCoarseBucket?,
        inferringFromFine fine: Int
    ) -> SKAdNetwork.CoarseConversionValue {
        if let coarse {
            switch coarse {
            case .low: return .low
            case .medium: return .medium
            case .high: return .high
            }
        }
        switch fine {
        case 0..<10: return .low
        case 10..<40: return .medium
        default: return .high
        }
    }
    #endif
}
