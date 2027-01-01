import RouteKit
import SwiftData
import SwiftUI

struct GenerateView: View {
    @AppStorage("distanceKm") private var distanceKm = 5.0
    @AppStorage("hillsPreference") private var hills = 0.0
    @AppStorage("greenPreference") private var green = 0.0

    @State private var phase = Phase.idle
    @State private var savedID: UUID?
    @State private var shape = RouteShape()
    @State private var usedShape = RouteShape()
    @State private var usedStart: ResolvedStart?
    /// Whether a route has been made, so the next one should differ.
    @State private var hasRoute = false
    @State private var readingScreenshot = false

    private let service = RouteService.traced()

    private enum Phase {
        case idle
        case loading
        case done(RouteResponse, [RoutePoint])
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    Section("Route") {
                        Stepper(value: $distanceKm, in: 1...50, step: 0.5) {
                            LabeledContent("Distance", value: "\(distanceKm.formatted(.number.precision(.fractionLength(0...1)))) km")
                        }
                        ScreenshotDistanceRows(distanceKm: $distanceKm, reading: $readingScreenshot)
                        RouteOptions(
                            shape: $shape, targetKm: distanceKm, hasRoute: hasRoute, busy: isLoading, generate: generate
                        )
                        .disabled(readingScreenshot)
                    }

                    switch phase {
                    case .idle, .loading:
                        EmptyView()
                    case .failed(let message):
                        Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                    case .done(let response, let points):
                        RouteResultSections(
                            response: response, points: points, pins: usedShape.pins, shape: usedShape,
                            startLabel: usedStart?.label, savedID: $savedID)
                    }
                }
                .onChange(of: resultID) {
                    guard resultID != nil else { return }
                    withAnimation { proxy.scrollTo("result", anchor: .top) }
                }
            }
            .navigationTitle("Loopr")
        }
    }

    private var resultID: String? {
        if case .done(let response, _) = phase { response.filename + String(response.route.distanceKm) } else { nil }
    }

    private var isLoading: Bool {
        if case .loading = phase { true } else { false }
    }

    private func generate() {
        phase = .loading
        savedID = nil
        usedShape = shape
        Task {
            do {
                let start = try await StartResolver().resolve(chosen: usedShape.startPlace) {
                    try await LocationProvider().currentPoint()
                }
                usedStart = start
                var request = RouteRequest(
                    targetDistanceKm: distanceKm,
                    startLongitude: start.point.longitude,
                    startLatitude: start.point.latitude,
                    hillsPreference: hills,
                    greenPreference: green
                )
                request = usedShape.applied(to: request)
                if hasRoute { request = request.regenerated() }
                let response = try await service.generate(request)
                let points = response.resolvedPoints()
                if points.isEmpty {
                    phase = .failed("The route had no geometry.")
                } else {
                    hasRoute = true
                    phase = .done(response, points)
                }
            } catch {
                Log.error("Route generation failed", error: error)
                phase = .failed(error.localizedDescription)
            }
        }
    }
}
