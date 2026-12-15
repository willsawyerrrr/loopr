import AppIntents
import CoreSpotlight
import Foundation
import RouteKit
import SwiftData

/// The single route store shared by the UI and App Intents, which run in the app's process.
@MainActor
enum RouteStore {
    static let container: ModelContainer = {
        do {
            return try SavedRoute.makeContainer()
        } catch {
            Log.fault("Could not open the route store", error: error)
            Telemetry.flush()
            fatalError("Could not open the route store: \(error)")
        }
    }()

    /// Saves a route. With an `eventKey`, the route for that calendar run is updated in place if one exists.
    @discardableResult
    static func save(
        response: RouteResponse, points: [RoutePoint], name: String? = nil, eventKey: String? = nil,
        shape: RouteShape? = nil, startLabel: String? = nil
    ) -> SavedRoute {
        let route: SavedRoute
        if let eventKey, let existing = self.route(forEventKey: eventKey) {
            existing.update(
                targetDistanceKm: response.targetDistanceKm, summary: response.route, previewUrl: response.previewUrl,
                points: points, warnings: response.warnings, shape: shape, startLabel: startLabel)
            route = existing
        } else {
            route = SavedRoute(
                name: name ?? RouteFormat.name(distanceKm: response.route.distanceKm),
                targetDistanceKm: response.targetDistanceKm,
                summary: response.route,
                previewUrl: response.previewUrl,
                points: points,
                warnings: response.warnings,
                eventKey: eventKey,
                shape: shape,
                startLabel: startLabel
            )
            container.mainContext.insert(route)
        }
        persist("save")
        let entity = RouteEntity(route)
        Task { try? await CSSearchableIndex.default().indexAppEntities([entity]) }
        LooprShortcuts.updateAppShortcutParameters()
        return route
    }

    static func route(forEventKey key: String) -> SavedRoute? {
        var descriptor = FetchDescriptor<SavedRoute>(predicate: #Predicate { $0.eventKey == key })
        descriptor.fetchLimit = 1
        return (try? container.mainContext.fetch(descriptor))?.first
    }

    static func delete(_ route: SavedRoute) {
        let id = route.id
        container.mainContext.delete(route)
        persist("delete")
        Task { try? await CSSearchableIndex.default().deleteAppEntities(identifiedBy: [id], ofType: RouteEntity.self) }
        LooprShortcuts.updateAppShortcutParameters()
    }

    private static func persist(_ operation: String) {
        do {
            try container.mainContext.save()
        } catch {
            Log.error("Route store \(operation) failed", error: error)
        }
    }

    static func allRoutes() -> [SavedRoute] {
        let descriptor = FetchDescriptor<SavedRoute>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return (try? container.mainContext.fetch(descriptor)) ?? []
    }
}
