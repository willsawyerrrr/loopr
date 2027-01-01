import Foundation
import RouteKit

/// Keeps the pace table up to date with the completed runs on the calendar.
@MainActor
enum PaceLearning {
    /// Short enough to leave a background refresh time to generate a route.
    private static let timeout: TimeInterval = 5
    private static var running: Task<Void, Never>?

    /// Learns paces from the calendar's completed runs if anything changed since the last success.
    /// Failures are only logged. Calls made while a sync is running wait for it, then run in turn.
    static func sync() async {
        while let running { await running.value }
        let task = Task {
            await perform()
            running = nil
        }
        running = task
        await task.value
    }

    private static func perform() async {
        defer { PendingPaces.shared.reload() }
        guard RunCalendar.access == .granted, let upcoming = RunCalendar.upcomingRuns() else { return }
        do {
            let outcome = try await PaceSync(service: .tracedQueries(timeout: timeout)).run(
                completed: RunCalendar.completedNotes(),
                upcoming: upcoming.map(\.notes).filter { !$0.isEmpty })
            if case .synced(let learned) = outcome {
                Log.info("Paces synced", attributes: ["paces.learned": .int(learned)])
            }
        } catch {
            Log.error("Pace sync failed", error: error)
        }
    }
}
