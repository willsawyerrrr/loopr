import BackgroundTasks
import Foundation
import RouteKit
import UserNotifications

/// Prepares the next run's route in a background refresh around 06:00. iOS decides when (and whether) it runs.
@MainActor
enum MorningRefresh {
    static let identifier = "dev.willsawyerrrr.loopr.refresh"
    static let enabledKey = "prepareRoutesEachMorning"
    /// What a refresh spends on requests, inside the roughly 30 s iOS allows.
    private static let budget = Duration.seconds(28)

    private static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// Asks for notification permission and, if granted, turns the refresh on.
    static func enable() async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        Log.info("Morning refresh toggled", attributes: ["granted": .bool(granted)])
        UserDefaults.standard.set(granted, forKey: enabledKey)
        await schedule()
        return granted
    }

    /// Requests the next refresh for the coming 06:00, or cancels it when the setting is off.
    static func schedule() async {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        guard isEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = RunPlan.nextMorning(after: .now)
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } catch {
            Log.error("Morning refresh scheduling failed", error: error)
        }
    }

    /// Notifies about paces upcoming runs need, then generates the route for today's run (or the next one)
    /// if it is missing, and notifies.
    static func perform() async {
        guard isEnabled else { return }
        let deadline = ContinuousClock.now + budget
        defer {
            await schedule()
            await Task.detached { Telemetry.flush() }.value
        }
        await PaceLearning.sync()
        await notifyMissingPaces()
        guard RunCalendar.access == .granted, let run = RunCalendar.upcomingRuns()?.first,
            RouteStore.route(forEventKey: run.key) == nil
        else { return Log.info("Morning refresh had nothing to prepare") }
        let route: SavedRoute
        do {
            route = try await RunPreparation.prepare(run, deadline: deadline)
        } catch {
            return Log.error("Morning refresh failed", error: error)
        }
        Log.info("Morning refresh prepared a route", attributes: ["route.distance_km": .double(route.distanceKm)])
        let content = UNMutableNotificationContent()
        content.title = "Route ready: \(run.title) · \(RouteFormat.distance(km: route.distanceKm))"
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: run.key, content: content, trigger: nil))
    }
    /// Sends one notification for each phrase that has become pending since it was last notified about.
    private static func notifyMissingPaces() async {
        let center = UNUserNotificationCenter.current()
        let phrases = PaceStore().unnotified
        guard !phrases.isEmpty, await center.notificationSettings().authorizationStatus == .authorized else { return }
        for phrase in phrases {
            let content = UNMutableNotificationContent()
            content.title = "Pace needed: \(phrase)"
            content.body = "An upcoming run uses it. Tap to enter your pace."
            content.sound = .default
            do {
                try await center.add(
                    UNNotificationRequest(identifier: PaceNotice.identifier(for: phrase), content: content, trigger: nil))
                PaceStore().markNotified(phrase)
            } catch {
                Log.error("Missing pace notification failed", error: error)
            }
        }
    }
}
