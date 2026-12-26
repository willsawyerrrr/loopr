import Foundation
import Observation
import RouteKit

enum AppTab: Hashable {
    case runs
    case generate
    case saved
}

/// Lets App Intents and notifications steer the UI.
@MainActor
@Observable
final class AppNavigator {
    static let shared = AppNavigator()

    var tab = AppTab.runs
    var runsPath: [PlannedRun] = []
    var savedPath: [UUID] = []
    /// The file whose share sheet is showing.
    var sharing: SharedFile?

    /// Shows the list of runs.
    func showRuns() {
        sharing = nil
        runsPath = []
        tab = .runs
    }

    func show(routeID: UUID) {
        tab = .saved
        savedPath = [routeID]
    }

    /// Shows the route with its share sheet open.
    func share(_ route: SavedRoute) {
        show(routeID: route.id)
        do {
            sharing = SharedFile(url: try route.gpxFile.writeTemporaryFile(), title: route.name)
        } catch {
            Log.error("Writing the GPX file to share failed", error: error)
        }
    }
}
