import UserNotifications

/// Opens the share sheet for the route a tapped "Route ready" notification is about.
@MainActor
final class NotificationHandler: NSObject, @MainActor UNUserNotificationCenterDelegate {
    static let shared = NotificationHandler()

    /// The notification's identifier is the `PlannedRun.key` its route was generated for.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        guard let route = RouteStore.route(forEventKey: response.notification.request.identifier) else {
            AppNavigator.shared.tab = .runs
            return
        }
        AppNavigator.shared.share(route)
    }
}
