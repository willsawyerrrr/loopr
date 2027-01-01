import Foundation

/// A loop distance read from a workout screenshot.
public struct ScreenshotDistance: Equatable, Sendable {
    public var km: Double
    /// The server's warnings about the workout, verbatim.
    public var warnings: [String]
    /// Whether the on-device model had to rewrite the recognised text first.
    public var rewritten: Bool
    /// Whether the total was checked against a figure on the screen.
    public var crossChecked: Bool

    public init(km: Double, warnings: [String], rewritten: Bool, crossChecked: Bool) {
        self.km = km
        self.warnings = warnings
        self.rewritten = rewritten
        self.crossChecked = crossChecked
    }

    /// What the user should know about how the distance was arrived at.
    public var notes: [String] {
        var notes: [String] = []
        if rewritten { notes.append("The on-device model rewrote the recognised text to fix a mismatch.") }
        if !crossChecked {
            notes.append("The screenshot has no total to check this against; the distance comes from the steps at your paces.")
        }
        return notes + warnings
    }
}

public enum ScreenshotDistanceOutcome: Equatable, Sendable {
    case confirmed(ScreenshotDistance)
    /// The workout couldn't be turned into a trustworthy distance. `problems` are verbatim from the checks and
    /// the server; `suggestedKm` is a distance to prefill, when one is known.
    case unconfirmed(problems: [String], suggestedKm: Double?)
}

/// Sends recognised workout text to the server and accepts its distance only when it checks out.
///
/// The distance must agree with the workout's own header (the server's `checksum`) and with the running
/// distance stated on the screen. When it doesn't, the text is rewritten once by `rewrite` and retried;
/// if that doesn't help either, the distance is left for the user to set.
public struct ScreenshotDistancePipeline: Sendable {
    public typealias Rewriter = @Sendable (String) async -> String?

    /// The least time worth spending on a rewrite and a second request.
    private static let minimumRetryBudget: Duration = .seconds(8)

    public var service: RouteService
    public var paces: [String: Double]
    public var rewrite: Rewriter?
    /// Total wall-clock allowance across requests and the rewrite; each request is also capped by what remains.
    public var budget: Duration?

    public init(
        service: RouteService = RouteService(), paces: [String: Double] = [:], rewrite: Rewriter? = nil,
        budget: Duration? = nil
    ) {
        self.service = service
        self.paces = paces
        self.rewrite = rewrite
        self.budget = budget
    }

    public func distance(of workout: RecognisedWorkout) async throws -> ScreenshotDistanceOutcome {
        let clock = ContinuousClock()
        let deadline = budget.map { clock.now + $0 }

        let first = try await attempt(workout.text, statedRunKm: workout.statedRunKm, rewritten: false, deadline)
        if case .confirmed = first { return first }
        let canRetry = { deadline.map { clock.now.duration(to: $0) >= Self.minimumRetryBudget } ?? true }
        if let rewrite, canRetry(), let rewritten = await rewrite(workout.text), rewritten != workout.text, canRetry() {
            let second = try await attempt(rewritten, statedRunKm: workout.statedRunKm, rewritten: true, deadline)
            if case .confirmed = second { return second }
        }
        return first
    }

    private func attempt(
        _ text: String, statedRunKm: Double?, rewritten: Bool, _ deadline: ContinuousClock.Instant?
    ) async throws -> ScreenshotDistanceOutcome {
        var timeout: TimeInterval?
        if let deadline {
            let remaining = ContinuousClock().now.duration(to: deadline)
            timeout = max(1, Double(remaining.components.seconds))
        }
        let response: WorkoutDistance
        do {
            response = try await service.distance(of: WorkoutDistanceRequest(workout: text, paces: paces), timeout: timeout)
        } catch RouteServiceError.server(422, let message, let detail) {
            return .unconfirmed(problems: [message] + (detail.map { [$0] } ?? []), suggestedKm: nil)
        }
        if let problem = response.checksum.problem {
            return .unconfirmed(problems: [problem] + response.warnings, suggestedKm: response.checksum.suggestedKm)
        }
        var crossChecked = response.checksum.hasStatedFigure
        if let stated = statedRunKm, let run = response.runKm {
            guard abs(run - stated) <= max(0.3, 0.1 * stated) else {
                let format = { (km: Double) in km.formatted(.number.precision(.fractionLength(0...2))) }
                let problem = "The screen shows \(format(stated)) km of running but the steps add up to \(format(run)) km."
                return .unconfirmed(problems: [problem] + response.warnings, suggestedKm: response.targetDistanceKm)
            }
            crossChecked = true
        }
        return .confirmed(
            ScreenshotDistance(
                km: response.targetDistanceKm, warnings: response.warnings, rewritten: rewritten, crossChecked: crossChecked))
    }
}
