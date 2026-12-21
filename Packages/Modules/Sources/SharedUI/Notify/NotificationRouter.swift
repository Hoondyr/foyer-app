import Core
import Foundation
import Observation
import UserNotifications

/// Shows Foyer's notifications while it is open, and remembers which tab a tapped
/// notification asked for, for the root view to switch to.
@MainActor
@Observable
public final class NotificationRouter: NSObject {
    public static let shared = NotificationRouter()

    /// The tab a tapped notification or card link asked for; the root view clears it.
    public var requested: AlertRoute?

    /// Set as the notification centre's delegate before launch ends, so a tap that launched
    /// Foyer still arrives.
    public func install() {
        UNUserNotificationCenter.current().delegate = self
    }
}

// iOS calls these on the main thread. The completion-handler forms keep the handler on the
// main thread too (the async forms have crashed calling it from elsewhere).
extension NotificationRouter: @preconcurrency UNUserNotificationCenterDelegate {
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let raw = response.notification.request.content.userInfo["route"] as? String, let route = AlertRoute(rawValue: raw) {
            requested = route
        }
        completionHandler()
    }
}
