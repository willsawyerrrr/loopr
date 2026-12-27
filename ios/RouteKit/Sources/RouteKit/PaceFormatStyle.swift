import Foundation

/// Shows minutes per km as `M:SS`, e.g. 5.5 as `5:30`, rounded to the second.
public struct PaceFormatStyle: ParseableFormatStyle {
    /// Reads `M:SS` or `MM:SS` as minutes per km, rejecting zero and anything else, including decimals.
    public struct Strategy: ParseStrategy {
        public func parse(_ value: String) throws -> Double {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let match = text.wholeMatch(of: /([0-9]{1,2}):([0-5][0-9])/),
                let minutes = Double(match.1), let seconds = Double(match.2),
                PaceTable.isValid(minutes + seconds / 60)
            else { throw CocoaError(.formatting) }
            return minutes + seconds / 60
        }
    }

    public init() {}

    public var parseStrategy: Strategy { Strategy() }

    public func format(_ value: Double) -> String {
        guard let seconds = Int(exactly: (value * 60).rounded()) else { return "–" }
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

extension FormatStyle where Self == PaceFormatStyle {
    public static var pace: PaceFormatStyle { PaceFormatStyle() }
}
