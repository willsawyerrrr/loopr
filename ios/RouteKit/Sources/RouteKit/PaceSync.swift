import CryptoKit
import Foundation

/// Learns paces from completed runs' calendar notes through `POST /api/paces`.
public struct PaceSync: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// There was nothing to send, or the inputs match the last successful sync.
        case skipped
        /// How many phrases the server returned a pace for.
        case synced(learned: Int)
    }

    /// The server rejects a request with more notes, a longer note or more paces than these.
    static let maxNotes = 500
    static let maxNoteLength = 10_000
    static let maxPaces = 200

    private let store: PaceStore
    private let service: RouteService

    public init(store: PaceStore = PaceStore(), service: RouteService) {
        self.store = store
        self.service = service
    }

    /// Sends the notes of `completed` (newest first) and `upcoming` runs and saves the paces
    /// learned and the phrases missing one.
    /// Only typed paces are sent, so what is learned doesn't depend on earlier learning. Notes too long
    /// for the server are left out. Edits made to the store while the request is in flight are kept.
    public func run(completed: [String], upcoming: [String]) async throws -> Outcome {
        let completed = Self.sendable(completed)
        let upcoming = Self.sendable(upcoming)
        if upcoming.isEmpty { store.missing = [] }
        guard !completed.isEmpty || !upcoming.isEmpty else { return .skipped }
        let table = store.table
        let inputs = try Self.fingerprint(completed: completed, upcoming: upcoming, table: table)
        guard inputs != store.syncedInputs else { return .skipped }
        let response = try await service.learnPaces(
            PacesRequest(completed: completed, upcoming: upcoming, paces: Self.sendable(table.typed)))
        store.update { $0.learn(response.learned) }
        store.missing = response.missing
        store.syncedInputs = inputs
        return .synced(learned: response.learned.count)
    }

    private static func sendable(_ notes: [String]) -> [String] {
        Array(notes.filter { $0.utf16.count <= maxNoteLength }.prefix(maxNotes))
    }

    private static func sendable(_ paces: [String: Double]) -> [String: Double] {
        guard paces.count > maxPaces else { return paces }
        return Dictionary(uniqueKeysWithValues: paces.sorted { $0.key < $1.key }.prefix(maxPaces).map { ($0.key, $0.value) })
    }

    /// Covers what the calendar and the user supply, not the learned paces, which a sync itself changes.
    private static func fingerprint(completed: [String], upcoming: [String], table: PaceTable) throws -> String {
        struct Inputs: Encodable {
            var completed: [String]
            var upcoming: [String]
            var typed: [String: Double]
            var pinned: [String]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(
            Inputs(completed: completed, upcoming: upcoming, typed: table.typed, pinned: table.pinned.sorted()))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
