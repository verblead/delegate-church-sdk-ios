// Sources/DelegateCore/BackgroundTasks/BackgroundDrainer.swift
// -----------------------------------------------------------------------------
// Background task registration + refresh. Per spec §B.4:
//
//   BGTaskScheduler identifier: "church.delegate.tracker.drain"
//   Refresh task submitted on app background
//   When task fires, flush the queue
//
// The host app must register this identifier in Info.plist under
// BGTaskSchedulerPermittedIdentifiers, else iOS rejects the submit. The
// README documents this.
// -----------------------------------------------------------------------------

import Foundation
#if canImport(BackgroundTasks) && os(iOS)
// @preconcurrency: BGAppRefreshTask + BGTaskScheduler predate Swift Concurrency.
// Apple hasn't annotated them Sendable, but their APIs are thread-safe per
// https://developer.apple.com/documentation/backgroundtasks . Without this,
// Swift 6 strict-concurrency flags any cross-isolation capture of
// BGAppRefreshTask as a "sending risks data races" error.
@preconcurrency import BackgroundTasks
#endif
#if canImport(UIKit) && os(iOS)
import UIKit
#endif

public enum BackgroundDrainer {
    public static let taskIdentifier = "church.delegate.tracker.drain"

    /// Register handler. Call once during SDK init, BEFORE
    /// `UIApplication.didFinishLaunching` returns.
    public static func register(drain: @Sendable @escaping () async -> Void) {
        #if canImport(BackgroundTasks) && os(iOS)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else { return }

            // Schedule next one.
            Self.scheduleRefresh()

            // BGAppRefreshTask is not Sendable (@preconcurrency import above
            // lets Swift 6 tolerate that). setTaskCompleted is thread-safe so
            // calling it from the Task body and from the expirationHandler —
            // which iOS invokes on its own serial queue — is safe.
            let work = Task {
                await drain()
                refreshTask.setTaskCompleted(success: true)
            }
            refreshTask.expirationHandler = {
                work.cancel()
                refreshTask.setTaskCompleted(success: false)
            }
        }

        // Schedule on background lifecycle.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            Self.scheduleRefresh()
        }
        #endif
    }

    /// Submit a refresh task. Idempotent — iOS replaces any pending submission.
    public static func scheduleRefresh() {
        #if canImport(BackgroundTasks) && os(iOS)
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        // Earliest 15m from now — iOS will push further based on user habits.
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            DCLog.warn("BGTaskScheduler.submit failed: \(error)")
        }
        #endif
    }
}
