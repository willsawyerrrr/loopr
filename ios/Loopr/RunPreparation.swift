import Foundation
import RouteKit

/// Generates and saves the route for a calendar run.
@MainActor
enum RunPreparation {
    /// The saved route for `run`, generating it first when missing or when `regenerate` is set.
    /// `shape` steers the loop and can choose its start; when `nil`, the existing route's shape is reused.
    /// A shape without a start begins at the default start, else the current location.
    /// `deadline` shortens the waits so the work fits a background refresh.
    static func prepare(
        _ run: PlannedRun, regenerate: Bool = false, deadline: ContinuousClock.Instant? = nil, shape: RouteShape? = nil
    ) async throws -> SavedRoute {
        if !regenerate, let existing = RouteStore.route(forEventKey: run.key) { return existing }
        let shape = shape ?? RouteStore.route(forEventKey: run.key)?.shape ?? RouteShape()
        let start = try await StartResolver(timeout: .seconds(deadline == nil ? 8 : 3)).resolve(chosen: shape.startPlace) {
            try await LocationProvider().currentPoint()
        }
        let defaults = UserDefaults.standard
        var request = try RunPlan.request(
            for: run,
            start: start.point,
            hillsPreference: defaults.double(forKey: "hillsPreference"),
            greenPreference: defaults.double(forKey: "greenPreference"),
            paces: PaceStore().paces
        )
        request = shape.applied(to: request)
        if regenerate { request = request.regenerated() }
        let timeout = deadline.map { max(1, ContinuousClock.now.duration(to: $0) / .seconds(1)) } ?? 60
        let response = try await RouteService.traced(timeout: timeout).generate(request)
        let points = response.resolvedPoints()
        guard !points.isEmpty else { throw RouteDraftError.noGeometry }
        return RouteStore.save(response: response, points: points, name: run.title, eventKey: run.key, shape: shape, startLabel: start.label)
    }
}
