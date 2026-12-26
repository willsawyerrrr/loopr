import CoreTransferable
import Foundation
import SwiftData
import UniformTypeIdentifiers

@Model
public final class SavedRoute {
    @Attribute(.unique) public var id: UUID
    public var name: String
    public var createdAt: Date
    public var targetDistanceKm: Double
    public var distanceKm: Double
    public var ascentM: Double
    public var descentM: Double
    public var elevationGainPerKm: Double
    public var hilliness: String
    public var greenScore: Double
    /// Estimated time to cover the route, in minutes; `nil` for routes saved without one.
    public var estimatedMinutes: Int?
    public var previewUrl: String?
    /// The `PlannedRun.key` this route was generated for, when it came from a calendar run.
    public var eventKey: String?
    private var pointsData: Data
    private var warningsData: Data?
    private var shapeData: Data?
    /// Where the route started from, e.g. `Current location` or a chosen place's name.
    public var startLabel: String?

    public init(
        name: String,
        targetDistanceKm: Double,
        summary: RouteSummary,
        previewUrl: String?,
        points: [RoutePoint],
        warnings: [String] = [],
        eventKey: String? = nil,
        shape: RouteShape? = nil,
        startLabel: String? = nil,
        createdAt: Date = .now
    ) {
        self.id = UUID()
        self.name = name
        self.createdAt = createdAt
        self.targetDistanceKm = targetDistanceKm
        self.distanceKm = summary.distanceKm
        self.ascentM = summary.ascentM
        self.descentM = summary.descentM
        self.elevationGainPerKm = summary.elevationGainPerKm
        self.hilliness = summary.hilliness
        self.greenScore = summary.greenScore
        self.estimatedMinutes = summary.estimatedMinutes
        self.previewUrl = previewUrl
        self.eventKey = eventKey
        self.pointsData = (try? JSONEncoder().encode(points)) ?? Data()
        self.warningsData = try? JSONEncoder().encode(warnings)
        self.shapeData = Self.encode(shape)
        self.startLabel = startLabel
    }

    /// Replaces the route's geometry, metrics, shape and start, keeping its identity, name and event.
    public func update(
        targetDistanceKm: Double, summary: RouteSummary, previewUrl: String?, points: [RoutePoint], warnings: [String],
        shape: RouteShape? = nil, startLabel: String? = nil
    ) {
        self.targetDistanceKm = targetDistanceKm
        distanceKm = summary.distanceKm
        ascentM = summary.ascentM
        descentM = summary.descentM
        elevationGainPerKm = summary.elevationGainPerKm
        hilliness = summary.hilliness
        greenScore = summary.greenScore
        estimatedMinutes = summary.estimatedMinutes
        self.previewUrl = previewUrl
        pointsData = (try? JSONEncoder().encode(points)) ?? Data()
        warningsData = try? JSONEncoder().encode(warnings)
        shapeData = Self.encode(shape)
        self.startLabel = startLabel
    }

    private static func encode(_ shape: RouteShape?) -> Data? {
        guard let shape, !shape.isEmpty else { return nil }
        return try? JSONEncoder().encode(shape)
    }

    /// The start, pins and heading the route was generated with, if any.
    public var shape: RouteShape? {
        shapeData.flatMap { try? JSONDecoder().decode(RouteShape.self, from: $0) }
    }

    /// The server warnings from when the route was generated.
    public var warnings: [String] {
        warningsData.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
    }

    public var points: [RoutePoint] {
        (try? JSONDecoder().decode([RoutePoint].self, from: pointsData)) ?? []
    }

    /// The route as GPX. A calendar run's file name starts with the run's date, since Runna names an imported route
    /// after its file.
    public var gpxFile: GPXFile {
        let date = eventKey.flatMap(RunPlan.dateString(forKey:))
        return GPXFile(
            name: [date, name].compactMap(\.self).joined(separator: " "),
            gpx: GPXWriter.gpx(points: points, name: name))
    }
}

extension SavedRoute {
    /// The shared on-disk store, in the app's default container.
    @MainActor
    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        try ModelContainer(
            for: SavedRoute.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: inMemory)
        )
    }
}

/// A GPX document that shares as a `.gpx` file.
public struct GPXFile: Transferable, Sendable {
    public static let contentType = UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)

    public var name: String
    public var gpx: String

    public init(name: String, gpx: String) {
        self.name = name
        self.gpx = gpx
    }

    /// A filesystem-safe file name ending in `.gpx`.
    public var filename: String {
        let slug =
            name
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: "-")
        return (slug.isEmpty ? "route" : slug) + ".gpx"
    }

    /// Writes the document to the temporary directory under `filename`.
    public func writeTemporaryFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: filename)
        try Data(gpx.utf8).write(to: url, options: .atomic)
        return url
    }

    public static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: contentType) { SentTransferredFile(try $0.writeTemporaryFile()) }
    }
}
