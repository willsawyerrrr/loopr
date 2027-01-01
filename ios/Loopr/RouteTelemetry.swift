import Foundation
import RouteKit

extension RouteService {
    /// A service whose route requests are traced (`traceparent` continues the API's trace) and logged.
    static func traced(timeout: TimeInterval = 60) -> RouteService {
        RouteService(timeout: timeout, transport: RouteTelemetry.send)
    }
}

extension RouteService {
    /// A service for the requests that make no route (`/api/paces`, `/api/distance`), which are traced.
    static func tracedQueries(timeout: TimeInterval) -> RouteService {
        RouteService(timeout: timeout) { try await URLSession.shared.tracedData(for: $0) }
    }
}

/// Traces and logs `POST /api/route` calls: distances and options, never coordinates or places.
enum RouteTelemetry {
    static let log = Log(category: "route")

    /// Sends `request` inside a `route.generate` span, logging its outcome.
    @Sendable static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let requested = requestAttributes(request.httpBody)
        let started = ContinuousClock.now
        return try await Telemetry.withSpan("route.generate", attributes: requested) { _ in
            var attributes = requested
            do {
                let (data, response) = try await URLSession.shared.tracedData(for: request)
                attributes["duration_ms"] = .int(milliseconds(since: started))
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                attributes["http.response.status_code"] = .int(status)
                if (200..<300).contains(status), let body = try? JSONDecoder().decode(ResponseSummary.self, from: data) {
                    attributes["route.distance_km"] = .double(body.route.distanceKm)
                    attributes["route.target_km"] = .double(body.targetDistanceKm)
                    attributes["route.warnings"] = .int(body.warnings.count)
                    log.info("Route generated", attributes: attributes)
                } else {
                    log.warning("Route request failed", attributes: attributes)
                }
                return (data, response)
            } catch {
                attributes["duration_ms"] = .int(milliseconds(since: started))
                log.error("Route request failed", error: error, attributes: attributes)
                throw error
            }
        }
    }

    static func requestAttributes(_ body: Data?) -> Log.Attributes {
        guard let body, let request = try? JSONDecoder().decode(RequestSummary.self, from: body) else { return [:] }
        var attributes: Log.Attributes = [
            "route.kind": .string(request.workout == nil ? "distance" : "workout"),
            "route.variant": .bool(request.variant != nil),
            "route.waypoints": .int(request.waypoints?.count ?? 0),
            "route.heading": .bool(request.heading != nil),
        ]
        if let km = request.targetDistanceKm {
            attributes["route.requested_km"] = .double(km)
        }
        return attributes
    }

    static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    struct RequestSummary: Decodable {
        var targetDistanceKm: Double?
        var workout: String?
        var variant: Int?
        var waypoints: [RoutePoint]?
        var heading: Double?
    }

    struct ResponseSummary: Decodable {
        struct Route: Decodable { var distanceKm: Double }
        var targetDistanceKm: Double
        var route: Route
        var warnings: [String]
    }
}
