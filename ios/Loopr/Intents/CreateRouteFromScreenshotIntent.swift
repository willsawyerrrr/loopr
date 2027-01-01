import AppIntents
import RouteKit

/// Makes a route from a screenshot of a Runna workout. Not an App Shortcut phrase, since Siri can't supply
/// the image: chain it after Shortcuts' *Take Screenshot*, then bind that shortcut to Back Tap or the Action Button.
struct CreateRouteFromScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Route from Screenshot"
    static let description = IntentDescription(
        "Reads a screenshot of a Runna workout, works out its distance and shows a loop of that length on a map.",
        categoryName: "Routes"
    )
    static let supportedModes: IntentModes = [.background]

    @Parameter(title: "Screenshot", supportedContentTypes: [.image])
    var screenshot: IntentFile

    @Parameter(
        title: "Distance",
        description: "Used instead of the workout in the screenshot. Asked for when the workout can't be read.",
        defaultUnit: .kilometers,
        supportsNegativeNumbers: false
    )
    var distance: Measurement<UnitLength>?

    static var parameterSummary: some ParameterSummary {
        Summary("Create a route from \(\.$screenshot)") {
            \.$distance
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        // The whole run must fit the ~30 s background limit: recognition and the location fix overlap,
        // and the route request gets what reading the distance leaves of the budget.
        let deadline = ContinuousClock.now + .seconds(22)
        async let start = StartResolver().resolve { try await RouteCreation.currentPoint() }

        if let distance {
            let draft = try await RouteGenerator.makeDraft(
                targetKm: RouteDistance.kilometres(from: distance), start: try await start)
            return RouteCreation.present(draft)
        }

        switch try await ScreenshotReader.distance(in: screenshot.data, budget: .seconds(12)) {
        case .unconfirmed(let problems, _):
            throw $distance.needsValueError("\(problems.joined(separator: " ")) How far should the route be?")
        case .confirmed(let workout):
            let resolved = try await start
            let remaining = ContinuousClock.now.duration(to: deadline) / .seconds(1)
            let draft = try await RouteGenerator.makeDraft(targetKm: workout.km, start: resolved, timeout: max(5, remaining))
            return RouteCreation.present(
                draft, detail: " from your workout", notes: workout.notes + draft.response.warnings)
        }
    }
}
