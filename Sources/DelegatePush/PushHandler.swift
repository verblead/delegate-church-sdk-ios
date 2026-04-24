// Sources/DelegatePush/PushHandler.swift
// -----------------------------------------------------------------------------
// APNs token + notification handling — FORWARDING API ONLY.
//
// This module NEVER swizzles UNUserNotificationCenterDelegate. Delegate
// hijacking is the #1 thing that breaks when two SDKs both want push. Host
// apps call these methods from their own AppDelegate / NotificationDelegate
// and retain full control.
//
// Usage:
//
//   class AppDelegate: UIResponder, UIApplicationDelegate {
//       func application(_ app: UIApplication,
//                        didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
//           DelegatePush.registerToken(token)
//       }
//   }
//
//   class NotifDelegate: UNUserNotificationCenterDelegate {
//       func userNotificationCenter(_ center: UNUserNotificationCenter,
//                                    didReceive response: UNNotificationResponse,
//                                    withCompletionHandler completionHandler: @escaping () -> Void) {
//           DelegatePush.handleNotificationOpen(response)
//           completionHandler()
//       }
//   }
// -----------------------------------------------------------------------------

import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif
import DelegateCore

public enum DelegatePush {
    /// Call from `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    /// Converts the opaque Data to lowercase hex and registers it with the
    /// tracker so subsequent events carry `context.push_token`.
    public static func registerToken(_ deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        DCTracker.setPushToken(hex)
        DCTracker.track("push.token_registered", properties: [
            "push_token": hex,
        ])
    }

    /// Call when the host receives a push (either in `willPresent` for
    /// foreground delivery or `didReceive` for user-tap).
    #if canImport(UserNotifications)
    public static func handleNotificationReceived(_ notification: UNNotification) {
        let userInfo = notification.request.content.userInfo
        DCTracker.track("push.received", properties: extractPushProps(userInfo))
    }

    public static func handleNotificationOpen(_ response: UNNotificationResponse) {
        let userInfo = response.notification.request.content.userInfo
        var props = extractPushProps(userInfo)
        props["action_identifier"] = response.actionIdentifier
        DCTracker.track("push.opened", properties: props)
    }

    // Returns Sendable value types so the result can cross Task boundaries
    // via DCTracker.track without Swift 6 strict-concurrency violations.
    // All stored values are String (Sendable) so this is semantically identical.
    private static func extractPushProps(_ userInfo: [AnyHashable: Any]) -> [String: any Sendable] {
        var props: [String: any Sendable] = [:]
        if let notificationId = userInfo["notification_id"] as? String {
            props["notification_id"] = notificationId
        }
        if let campaignId = userInfo["campaign_id"] as? String {
            props["campaign_id"] = campaignId
        }
        if let utmSource = userInfo["utm_source"] as? String {
            props["utm_source"] = utmSource
        }
        if let utmMedium = userInfo["utm_medium"] as? String {
            props["utm_medium"] = utmMedium
        }
        if let utmCampaign = userInfo["utm_campaign"] as? String {
            props["utm_campaign"] = utmCampaign
        }
        if let deepLink = userInfo["deep_link"] as? String {
            props["deep_link"] = deepLink
        }
        return props
    }
    #endif
}
