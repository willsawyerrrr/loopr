import RouteKit
import UserNotifications

/// Opens what a tapped notification is about: the share sheet for a "Route ready" one's route,
/// the Runs tab for a missing pace.
@MainActor
final class NotificationHandler: NSObject, @MainActor UNUserNotificationCenterDelegate {
    static let shared = NotificationHandler()

    /// The notification's identifier is a `PaceNotice` one or the `PlannedRun.key` its route was generated for.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let identifier = response.notification.request.identifier
        guard !PaceNotice.isNotice(identifier) else { return AppNavigator.shared.showRuns() }
        guard let route = RouteStore.route(forEventKey: identifier) else {
            AppNavigator.shared.tab = .runs
            return
        }
        AppNavigator.shared.share(route)
    }
}
