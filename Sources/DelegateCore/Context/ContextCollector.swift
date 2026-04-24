// Sources/DelegateCore/Context/ContextCollector.swift
// -----------------------------------------------------------------------------
// Gather device / app / library context attached to every event.
//
// Matches the canonical fields expected by the server schema (mirrors the
// web SDK's context builder). Values are collected once on init and cached —
// refreshed only when lifecycle events demand it (app update bumps version,
// locale change bumps locale).
//
// Intentional omissions:
//   - IDFA: only surfaces when Delegate.enableATTPrompt() is granted
//   - Boot time: avoid unless a feature demands it (would require
//     NSPrivacyAccessedAPICategorySystemBootTime reason)
// -----------------------------------------------------------------------------

import Foundation
#if canImport(UIKit)
import UIKit
#endif

public struct DCContext: Sendable {
    public let anonymousId: String
    public let appVersion: String
    public let appBuild: String
    public let bundleIdentifier: String
    public let locale: String
    public let timezone: String
    public let platform: String = "ios"
    public let osVersion: String
    public let deviceModel: String
    public let deviceName: String
    public let screenWidth: Int
    public let screenHeight: Int
    public let screenScale: Double
    public let sdkName: String = "delegate-ios"
    public let sdkVersion: String = DCVersion.string
    public var pushToken: String?
    public var idfa: String?

    /// Produce the `context` dictionary attached to DCEvent.
    public func asDictionary() -> [String: any DCJSONValue] {
        var dict: [String: any DCJSONValue] = [
            "app": [
                "version": appVersion,
                "build": appBuild,
                "bundle_id": bundleIdentifier,
            ] as [String: any DCJSONValue],
            "device": [
                "model": deviceModel,
                "name": deviceName,
                "platform": platform,
                "os_version": osVersion,
                "manufacturer": "Apple",
            ] as [String: any DCJSONValue],
            "screen": [
                "width": screenWidth,
                "height": screenHeight,
                "scale": screenScale,
            ] as [String: any DCJSONValue],
            "locale": locale,
            "timezone": timezone,
            "library": [
                "name": sdkName,
                "version": sdkVersion,
            ] as [String: any DCJSONValue],
        ]
        if let pushToken { dict["push_token"] = pushToken }
        if let idfa { dict["idfa"] = idfa }
        return dict
    }
}

public enum ContextCollector {
    public static func collect(anonymousId: String) -> DCContext {
        let info = Bundle.main.infoDictionary ?? [:]
        let appVersion = info["CFBundleShortVersionString"] as? String ?? "unknown"
        let appBuild = info["CFBundleVersion"] as? String ?? "unknown"
        let bundleId = Bundle.main.bundleIdentifier ?? "unknown"
        let locale = Locale.current.identifier
        let tz = TimeZone.current.identifier

        #if canImport(UIKit) && os(iOS)
        let device = UIDevice.current
        let osVersion = device.systemVersion
        let deviceName = device.name
        let deviceModel = Self.hardwareModel() ?? device.model
        let screen = UIScreen.main
        let w = Int(screen.bounds.width)
        let h = Int(screen.bounds.height)
        let scale = Double(screen.scale)
        #else
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let deviceName = ProcessInfo.processInfo.hostName
        let deviceModel = "unknown"
        let w = 0
        let h = 0
        let scale = 1.0
        #endif

        return DCContext(
            anonymousId: anonymousId,
            appVersion: appVersion,
            appBuild: appBuild,
            bundleIdentifier: bundleId,
            locale: locale,
            timezone: tz,
            osVersion: osVersion,
            deviceModel: deviceModel,
            deviceName: deviceName,
            screenWidth: w,
            screenHeight: h,
            screenScale: scale,
            pushToken: nil,
            idfa: nil
        )
    }

    /// Anonymous ID resolution — IDFV on iOS 16+. Falls back to a
    /// SDK-generated UUID persisted in UserDefaults if IDFV is unavailable
    /// (e.g. simulator without provisioned vendor).
    public static func resolveAnonymousId(defaults: UserDefaults = .standard) -> String {
        let key = "dc.anonymous_id"
        if let existing = defaults.string(forKey: key), !existing.isEmpty {
            return existing
        }

        #if canImport(UIKit) && os(iOS)
        if let idfv = UIDevice.current.identifierForVendor?.uuidString {
            defaults.set(idfv, forKey: key)
            return idfv
        }
        #endif

        let fallback = UUID().uuidString.lowercased()
        defaults.set(fallback, forKey: key)
        return fallback
    }

    /// Returns hardware identifier like "iPhone15,2". Not PII.
    private static func hardwareModel() -> String? {
        var sysinfo = utsname()
        uname(&sysinfo)
        let machine = withUnsafePointer(to: &sysinfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                String(cString: $0)
            }
        }
        return machine.isEmpty ? nil : machine
    }
}
