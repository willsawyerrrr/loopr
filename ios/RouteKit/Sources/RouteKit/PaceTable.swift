import Foundation

/// A pace worked out from completed runs.
public struct LearnedPace: Codable, Hashable, Sendable {
    public var minPerKm: Double
    /// How many completed runs it comes from.
    public var runs: Int

    public init(minPerKm: Double, runs: Int) {
        self.minPerKm = minPerKm
        self.runs = runs
    }
}

/// One editable row of the pace table; `id` follows the row while its phrase is being typed.
public struct PaceRow: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var phrase: String
    public var pace: Double
    /// Whether completed runs have taught a pace for the phrase, which then can't be renamed.
    public let isLearned: Bool

    public init(id: UUID = UUID(), phrase: String, pace: Double, isLearned: Bool = false) {
        self.id = id
        self.isLearned = isLearned
        self.phrase = phrase
        self.pace = pace
    }
}

/// Paces in minutes per km by lowercased phrase: typed ones are estimates until a run teaches one,
/// and a pinned phrase keeps its typed pace.
public struct PaceTable: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case typed
        case learned(LearnedPace)
        /// Typed over the learned pace it carries.
        case pinned(LearnedPace)
    }

    public private(set) var typed: [String: Double]
    public private(set) var learned: [String: LearnedPace]
    public private(set) var pinned: Set<String>

    public init(typed: [String: Double], learned: [String: LearnedPace] = [:], pinned: Set<String> = []) {
        self.typed = typed
        self.learned = learned
        self.pinned = pinned
    }

    /// The pace to use for each phrase: the learned one, unless the phrase is pinned or has only a typed one.
    public var effective: [String: Double] {
        typed.merging(learned.mapValues(\.minPerKm)) { typed, _ in typed }
            .merging(learned.filter { !pinned.contains($0.key) }.mapValues(\.minPerKm)) { _, learned in learned }
    }

    /// The effective paces as rows, sorted by phrase.
    public var rows: [PaceRow] {
        effective.sorted { $0.key < $1.key }
            .map { PaceRow(phrase: $0.key, pace: $0.value, isLearned: learned[$0.key] != nil) }
    }

    /// Where the effective pace of `phrase` comes from, or `nil` when it has none.
    public func source(of phrase: String) -> Source? {
        let phrase = Self.normalise(phrase)
        guard let learned = learned[phrase] else { return typed[phrase] == nil ? nil : .typed }
        return pinned.contains(phrase) && typed[phrase] != nil ? .pinned(learned) : .learned(learned)
    }

    /// Sets the typed pace of `phrase`, pinning it when a learned pace would otherwise win.
    /// Ignores blank phrases and non-positive paces.
    public mutating func type(_ pace: Double, for phrase: String) {
        let phrase = Self.normalise(phrase)
        guard !phrase.isEmpty, Self.isValid(pace) else { return }
        typed[phrase] = pace
        if learned[phrase] != nil { pinned.insert(phrase) }
    }

    /// Returns a pinned `phrase` to its learned pace.
    public mutating func unpin(_ phrase: String) {
        pinned.remove(Self.normalise(phrase))
    }

    /// Removes everything known about `phrase`.
    public mutating func forget(_ phrase: String) {
        let phrase = Self.normalise(phrase)
        typed[phrase] = nil
        learned[phrase] = nil
        pinned.remove(phrase)
    }

    /// Takes in freshly learned paces, keeping the ones for phrases not among them.
    public mutating func learn(_ paces: [PacesResponse.Learned]) {
        for pace in paces where Self.isValid(pace.minPerKm) {
            let phrase = Self.normalise(pace.phrase)
            if !phrase.isEmpty { learned[phrase] = LearnedPace(minPerKm: pace.minPerKm, runs: pace.runs) }
        }
    }

    /// Applies the edits that turn `old` into `new`, leaving the phrases of untouched rows alone.
    ///
    /// A row whose phrase another row already holds is ignored, so typing "tempo pace" doesn't
    /// overwrite "tempo" on the way.
    public mutating func apply(from old: [PaceRow], to new: [PaceRow]) {
        let previous = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let current = Set(new.map(\.id))

        func isHeld(_ phrase: String, besides id: UUID) -> Bool {
            new.contains { $0.id != id && Self.normalise($0.phrase) == phrase }
        }

        for row in old where !current.contains(row.id) {
            let phrase = Self.normalise(row.phrase)
            if !isHeld(phrase, besides: row.id) { forget(phrase) }
        }
        for row in new {
            let phrase = Self.normalise(row.phrase)
            let before = previous[row.id]
            let phraseBefore = before.map { Self.normalise($0.phrase) }
            if let phraseBefore, phraseBefore != phrase, !isHeld(phraseBefore, besides: row.id) { forget(phraseBefore) }
            guard !isHeld(phrase, besides: row.id) else { continue }
            let changed = before.map { phraseBefore != phrase || !Self.looksEqual($0.pace, row.pace) } ?? true
            if changed, effective[phrase].map({ !Self.looksEqual($0, row.pace) }) ?? true { type(row.pace, for: phrase) }
        }
    }

    static func normalise(_ phrase: String) -> String {
        phrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func isValid(_ pace: Double) -> Bool { pace > 0 && pace.isFinite }

    /// Whether two paces read the same as `M:SS`, as focusing a field can round its value to the second.
    static func looksEqual(_ a: Double, _ b: Double) -> Bool {
        a.formatted(.pace) == b.formatted(.pace)
    }
}
