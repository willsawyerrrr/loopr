import Foundation
import RouteKit

/// Reads the distance of the workout in a screenshot, for the *Generate* tab and the screenshot intent.
enum ScreenshotReader {
    /// Uses the app's paces. A distance that doesn't check out is retried once on the on-device model's rewrite
    /// of the recognised lines. `budget` bounds the requests and the rewrite, for intents.
    static func distance(in image: Data, budget: Duration? = nil) async throws -> ScreenshotDistanceOutcome {
        let recognised = try await ScreenshotOCR.recognise(image)
        var rewrite: ScreenshotDistancePipeline.Rewriter?
        if WorkoutRewriter.isAvailable {
            rewrite = { _ in await WorkoutRewriter.rewrite(lines: recognised.lines) }
        }
        return try await ScreenshotDistancePipeline(
            service: .tracedQueries(timeout: 20), paces: PaceStore().paces, rewrite: rewrite, budget: budget
        ).distance(of: recognised.workout)
    }
}
