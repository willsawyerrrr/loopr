import Foundation

/// The saved run pace and pace table (Runna pace phrase to minutes per km) sent with each workout request.
public struct PaceStore: @unchecked Sendable {
    /// Mirrors `DEFAULT_PACES` in `src/config.ts`.
    public static let defaults: [String: Double] = [
        "walking": 11.0,
        "conversational pace": 7.5,
    ]

    private let defaults: UserDefaults
    /// Mirrors `DEFAULTS.fallbackRunPaceMinPerKm` in `src/config.ts`.
    public static let defaultRunPace = 7.5

    private let typedKey = "paces"
    private let learnedKey = "learnedPaces"
    private let pinnedKey = "pinnedPaces"
    private let missingKey = "missingPaces"
    private let notifiedKey = "notifiedMissingPaces"
    private let syncedInputsKey = "paceSyncInputs"
    private let runPaceKey = "runPace"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The pace to use for each phrase.
    public var paces: [String: Double] { table.effective }

    /// The saved table; its typed paces are the defaults when none have been saved.
    public var table: PaceTable {
        PaceTable(
            typed: decode([String: Double].self, typedKey) ?? Self.defaults,
            learned: decode([String: LearnedPace].self, learnedKey) ?? [:],
            pinned: Set(defaults.stringArray(forKey: pinnedKey) ?? []))
    }

    /// Changes the saved table. Dropping a learned pace makes the next sync ask the server again.
    public func update(_ change: (inout PaceTable) -> Void) {
        let before = table
        var after = before
        change(&after)
        if after.typed != before.typed { encode(after.typed, typedKey) }
        if after.learned != before.learned { encode(after.learned, learnedKey) }
        if after.pinned != before.pinned { defaults.set(after.pinned.sorted(), forKey: pinnedKey) }
        if !before.learned.keys.allSatisfy({ after.learned[$0] != nil }) { syncedInputs = nil }
        pruneNotified()
    }

    /// Phrases upcoming runs use that a route request would have no pace for, sorted. A run phrase also
    /// covers longer ones containing it, and the server fills in its defaults when they are deleted here.
    public var pending: [String] {
        let known = Set(paces.keys).union(Self.defaults.keys)
        return missing.filter { phrase in
            !known.contains(phrase) && !known.contains { $0 != "walking" && phrase.contains($0) }
        }.sorted()
    }

    /// The pending phrases that haven't been notified about since they became pending.
    public var unnotified: [String] {
        let notified = notified
        return pending.filter { !notified.contains($0) }
    }

    public func markNotified(_ phrase: String) {
        notified.insert(phrase)
        pruneNotified()
    }

    /// Phrases the last successful sync found no pace for.
    var missing: [String] {
        get { defaults.stringArray(forKey: missingKey) ?? [] }
        nonmutating set {
            defaults.set(newValue.map(PaceTable.normalise), forKey: missingKey)
            pruneNotified()
        }
    }

    private var notified: Set<String> {
        get { Set(defaults.stringArray(forKey: notifiedKey) ?? []) }
        nonmutating set { defaults.set(newValue.sorted(), forKey: notifiedKey) }
    }

    /// Forgets notifications about phrases that aren't pending, so they are notified about if they return.
    private func pruneNotified() {
        let kept = notified.intersection(pending)
        if kept != notified { notified = kept }
    }

    /// Identifies the inputs of the last successful pace sync.
    var syncedInputs: String? {
        get { defaults.string(forKey: syncedInputsKey) }
        nonmutating set { defaults.set(newValue, forKey: syncedInputsKey) }
    }

    /// Minutes per km for runs without a pace phrase, and for estimating a plain-distance run.
    /// Setting one that reads the same as the current one keeps the current one's precision.
    public var runPace: Double {
        get {
            let saved = defaults.double(forKey: runPaceKey)
            return saved > 0 ? saved : Self.defaultRunPace
        }
        nonmutating set {
            guard PaceTable.isValid(newValue), !PaceTable.looksEqual(newValue, runPace) else { return }
            defaults.set(newValue, forKey: runPaceKey)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func encode(_ value: some Encodable, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
