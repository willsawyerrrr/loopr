import Foundation
import Testing

@testable import RouteKit

private func learned(_ phrase: String, _ pace: Double, runs: Int = 2) -> PacesResponse.Learned {
    PacesResponse.Learned(phrase: phrase, minPerKm: pace, runs: runs)
}

@Suite struct PaceFormatStyleTests {
    @Test(arguments: [(5.5, "5:30"), (11, "11:00"), (5.05, "5:03"), (4.5678, "4:34"), (5.999, "6:00"), (.infinity, "–")])
    func formatsToTheSecond(pace: Double, text: String) {
        #expect(pace.formatted(.pace) == text)
    }

    @Test(arguments: [("5:30", 5.5), (" 11:00 ", 11), ("0:45", 0.75)])
    func parsesMinutesAndSeconds(text: String, pace: Double) throws {
        #expect(try PaceFormatStyle().parseStrategy.parse(text) == pace)
    }

    @Test(arguments: ["", "5", "530", "5.5", "5.30", "5,30", "5:3", "5:60", "5:300", "100:00", ":30", "0:00", "-5:30", "5:-3", "1:05:30", "abc"])
    func rejectsAnythingElse(text: String) {
        #expect(throws: CocoaError.self) { try PaceFormatStyle().parseStrategy.parse(text) }
    }

    @Test func everySecondRoundTrips() throws {
        for seconds in 1...1800 {
            let text = (Double(seconds) / 60).formatted(.pace)
            #expect(try PaceFormatStyle().parseStrategy.parse(text).formatted(.pace) == text)
        }
    }
}

@Suite struct PaceTableTests {
    @Test func learnedPacesOverrideTypedOnes() {
        var table = PaceTable(typed: ["tempo pace": 5, "walking": 11])
        table.learn([learned(" Tempo Pace ", 4.6, runs: 3), learned("easy pace", 6.2), learned("bad", 0)])
        #expect(table.effective == ["tempo pace": 4.6, "walking": 11, "easy pace": 6.2])
        #expect(table.source(of: "tempo pace") == .learned(LearnedPace(minPerKm: 4.6, runs: 3)))
        #expect(table.source(of: "walking") == .typed)
        #expect(table.source(of: "bad") == nil)
    }

    @Test func typingOverALearnedPacePinsItUntilUnpinned() {
        var table = PaceTable(typed: [:])
        table.learn([learned("tempo pace", 4.6)])
        table.type(5, for: "Tempo pace")
        table.learn([learned("tempo pace", 4.5, runs: 3)])
        #expect(table.effective == ["tempo pace": 5])
        #expect(table.source(of: "tempo pace") == .pinned(LearnedPace(minPerKm: 4.5, runs: 3)))
        table.unpin("tempo pace")
        #expect(table.effective == ["tempo pace": 4.5])
    }

    @Test func typingAnUnlearnedPaceDoesNotPinIt() {
        var table = PaceTable(typed: [:])
        table.type(5, for: "tempo pace")
        #expect(table.pinned.isEmpty)
        table.learn([learned("tempo pace", 4.6)])
        #expect(table.effective == ["tempo pace": 4.6])
    }

    @Test func learningKeepsPhrasesTheServerLeavesOut() {
        var table = PaceTable(typed: [:])
        table.learn([learned("tempo pace", 4.6)])
        table.learn([learned("easy pace", 6.2)])
        #expect(table.effective == ["tempo pace": 4.6, "easy pace": 6.2])
    }

    @Test func forgettingRemovesEveryTrace() {
        var table = PaceTable(typed: ["tempo pace": 5])
        table.learn([learned("tempo pace", 4.6)])
        table.type(5.5, for: "tempo pace")
        table.forget("tempo pace")
        #expect(table == PaceTable(typed: [:]))
    }

    @Test func ignoresBlankPhrasesAndBadPaces() {
        var table = PaceTable(typed: [:])
        table.type(5, for: "  ")
        table.type(0, for: "tempo pace")
        table.type(.infinity, for: "tempo pace")
        #expect(table.effective.isEmpty)
    }
}

@Suite struct PaceRowEditTests {
    private var table: PaceTable {
        var table = PaceTable(typed: ["walking": 11])
        table.learn([learned("tempo", 4.5678)])
        return table
    }

    /// Applies each successive state of the rows, as the settings screen does.
    private func edit(_ table: PaceTable, _ steps: (inout [PaceRow]) -> Void...) -> PaceTable {
        var table = table
        var rows = table.rows
        for step in steps {
            let old = rows
            step(&rows)
            table.apply(from: old, to: rows)
        }
        return table
    }

    @Test func editingOneRowLeavesOthersAlone() {
        let result = edit(table) { rows in rows[1].pace = 10 }
        #expect(result.typed == ["walking": 10])
        #expect(result.learned == table.learned)
        #expect(result.pinned.isEmpty)
    }

    @Test(arguments: [4.5678, 4.5751, 4.5749, 4.9999])
    func roundingALearnedPaceIsNotAnEdit(pace: Double) throws {
        var table = PaceTable(typed: [:])
        table.learn([learned("tempo", pace)])
        let shown = try PaceFormatStyle().parseStrategy.parse(pace.formatted(.pace))
        let result = edit(table) { rows in rows[0].pace = shown }
        #expect(result == table)
    }

    @Test func changingALearnedPaceByASecondPinsIt() throws {
        let result = edit(table) { rows in rows[0].pace = 4 + 35.0 / 60 }
        #expect(result.pinned == ["tempo"])
        #expect(result.effective["tempo"]?.formatted(.pace) == "4:35")
    }

    @Test func editingALearnedRowPinsIt() {
        let result = edit(table) { rows in rows[0].pace = 5 }
        #expect(result.source(of: "tempo") == .pinned(LearnedPace(minPerKm: 4.5678, runs: 2)))
        #expect(result.effective["tempo"] == 5)
    }

    @Test func showingTheLearnedPaceAgainDoesNotRepin() {
        var pinned = table
        pinned.type(5, for: "tempo")
        let old = pinned.rows
        pinned.unpin("tempo")
        var new = old
        new[0].pace = 4.5678
        pinned.apply(from: old, to: new)
        #expect(pinned.source(of: "tempo") == .learned(LearnedPace(minPerKm: 4.5678, runs: 2)))
    }

    @Test func typingPastAnExistingPhraseLeavesItAlone() {
        let result = edit(
            table,
            { $0.append(PaceRow(phrase: "", pace: 6)) },
            { $0[2].phrase = "temp" },
            { $0[2].phrase = "tempo" },
            { $0[2].phrase = "tempo " },
            { $0[2].phrase = "tempo pace" })
        #expect(result.learned == table.learned)
        #expect(result.pinned.isEmpty)
        #expect(result.typed == ["walking": 11, "tempo pace": 6])
    }

    @Test func deletingADuplicateDraftKeepsTheOriginal() {
        let result = edit(
            table, { $0.append(PaceRow(phrase: "tempo", pace: 6)) }, { $0.removeLast() })
        #expect(result == table)
    }

    @Test func deletingARowForgetsItsPhrase() {
        let result = edit(table) { $0.remove(at: 0) }
        #expect(result == PaceTable(typed: ["walking": 11]))
    }

    @Test func renamingATypedRowMovesItsPace() {
        let result = edit(table) { $0[1].phrase = "Brisk Walking" }
        #expect(result.typed == ["brisk walking": 11])
    }
}

@Suite struct PaceStoreTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private var store: PaceStore { PaceStore(defaults: defaults) }

    @Test func seedsWithServerDefaults() {
        #expect(store.paces == ["walking": 11.0, "conversational pace": 7.5])
    }

    @Test func runPaceDefaultsAndSaves() {
        #expect(store.runPace == 7.5)
        store.runPace = 6.25
        #expect(store.runPace == 6.25)
        store.runPace = 0
        #expect(store.runPace == 6.25)
    }

    @Test func roundingTheRunPaceKeepsItsPrecision() {
        store.runPace = 5.4321
        store.runPace = 5 + 26.0 / 60
        #expect(store.runPace == 5.4321)
        store.runPace = 5 + 27.0 / 60
        #expect(store.runPace == 5 + 27.0 / 60)
    }

    @Test func aSavedTableWithoutLearnedPacesIsTypedAndUnpinned() throws {
        defaults.set(try JSONEncoder().encode(["tempo pace": 5.0, "walking": 12]), forKey: "paces")
        #expect(store.table == PaceTable(typed: ["tempo pace": 5, "walking": 12]))
        store.update { $0.learn([learned("tempo pace", 4.6)]) }
        #expect(store.paces == ["tempo pace": 4.6, "walking": 12])
    }

    @Test func savesTypedLearnedAndPinned() {
        store.update {
            $0.learn([learned("tempo pace", 4.6), learned("easy pace", 6.2)])
            $0.type(5, for: "tempo pace")
        }
        #expect(store.table.pinned == ["tempo pace"])
        #expect(store.table.learned["easy pace"] == LearnedPace(minPerKm: 6.2, runs: 2))
        #expect(store.paces == ["tempo pace": 5, "easy pace": 6.2, "walking": 11, "conversational pace": 7.5])
    }
}

@Suite struct PaceSyncTests {
    private final class Server: @unchecked Sendable {
        var bodies: [[String: Any]] = []
        var paths: [String] = []
        var status = 200
        var json = #"{"learned":[{"phrase":"tempo pace","minPerKm":4.6,"runs":3}],"missing":["race pace"]}"#
        var whileRunning: () -> Void = {}
    }

    private let store = PaceStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)
    private let server = Server()

    private var sync: PaceSync {
        PaceSync(
            store: store,
            service: RouteService(baseURL: URL(string: "https://example.com")!) { [server] request in
                server.paths.append(request.url!.path())
                server.bodies.append(try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any])
                server.whileRunning()
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: server.status, httpVersion: nil, headerFields: nil)!
                return (Data(server.json.utf8), response)
            })
    }

    @Test func sendsNotesWithTheTypedPacesAndSavesWhatIsLearned() async throws {
        store.update { $0.learn([learned("walking", 10)]) }
        let outcome = try await sync.run(completed: ["new", "old"], upcoming: ["next"])
        #expect(outcome == .synced(learned: 1))
        #expect(server.paths == ["/api/paces"])
        #expect(server.bodies[0]["completed"] as? [String] == ["new", "old"])
        #expect(server.bodies[0]["upcoming"] as? [String] == ["next"])
        #expect(server.bodies[0]["paces"] as? [String: Double] == ["walking": 11, "conversational pace": 7.5])
        #expect(store.table.learned["tempo pace"] == LearnedPace(minPerKm: 4.6, runs: 3))
    }

    @Test func leavesOutWhatTheServerWouldReject() async throws {
        let long = String(repeating: "a", count: PaceSync.maxNoteLength + 1)
        store.update { table in
            for index in 0..<250 { table.type(5, for: "pace \(index)") }
        }
        _ = try await sync.run(completed: [long, "ok"], upcoming: [long] + (0..<600).map(String.init))
        #expect(server.bodies[0]["completed"] as? [String] == ["ok"])
        #expect((server.bodies[0]["upcoming"] as? [String])?.count == PaceSync.maxNotes)
        #expect((server.bodies[0]["paces"] as? [String: Double])?.count == PaceSync.maxPaces)
    }

    @Test func skipsUnchangedInputs() async throws {
        _ = try await sync.run(completed: ["a"], upcoming: ["b"])
        #expect(try await sync.run(completed: ["a"], upcoming: ["b"]) == .skipped)
        #expect(try await sync.run(completed: ["c", "a"], upcoming: ["b"]) != .skipped)
        #expect(try await sync.run(completed: ["c", "a"], upcoming: []) != .skipped)
        store.update { $0.type(6, for: "easy pace") }
        #expect(try await sync.run(completed: ["c", "a"], upcoming: []) != .skipped)
        #expect(server.bodies.count == 4)
    }

    @Test func skipsWithoutRuns() async throws {
        #expect(try await sync.run(completed: [], upcoming: []) == .skipped)
        #expect(server.bodies.isEmpty)
    }

    @Test func savesMissingPhrasesAndClearsThemWithoutUpcomingRuns() async throws {
        _ = try await sync.run(completed: [], upcoming: ["b"])
        #expect(store.pending == ["race pace"])
        server.status = 500
        await #expect(throws: RouteServiceError.self) { try await sync.run(completed: [], upcoming: ["c"]) }
        #expect(store.pending == ["race pace"])
        #expect(try await sync.run(completed: [], upcoming: []) == .skipped)
        #expect(store.pending.isEmpty)
    }

    @Test func retriesAfterAFailure() async throws {
        server.status = 500
        await #expect(throws: RouteServiceError.self) { try await sync.run(completed: ["a"], upcoming: []) }
        server.status = 200
        #expect(try await sync.run(completed: ["a"], upcoming: []) == .synced(learned: 1))
    }

    @Test func aForgottenLearnedPaceIsLearnedAgain() async throws {
        _ = try await sync.run(completed: ["a"], upcoming: [])
        store.update { $0.forget("tempo pace") }
        #expect(store.paces["tempo pace"] == nil)
        #expect(try await sync.run(completed: ["a"], upcoming: []) == .synced(learned: 1))
        #expect(store.paces["tempo pace"] == 4.6)
    }

    @Test func keepsEditsMadeWhileTheRequestIsInFlight() async throws {
        server.whileRunning = { [store] in store.update { $0.type(6.5, for: "easy pace") } }
        _ = try await sync.run(completed: ["a"], upcoming: [])
        #expect(store.paces["easy pace"] == 6.5)
        #expect(try await sync.run(completed: ["a"], upcoming: []) != .skipped)
    }
}

@Suite struct PendingPaceTests {
    private let store = PaceStore(defaults: UserDefaults(suiteName: UUID().uuidString)!)

    @Test func phrasesArePendingUntilTypedOrLearned() {
        store.missing = ["Tempo pace", "race pace", "easy pace"]
        #expect(store.pending == ["easy pace", "race pace", "tempo pace"])
        store.update { $0.type(5, for: "tempo pace") }
        store.update { $0.learn([learned("race pace", 4.5)]) }
        #expect(store.pending == ["easy pace"])
        store.missing = []
        #expect(store.pending.isEmpty)
    }

    @Test func deletedDefaultPhrasesAreNotPending() {
        store.update {
            $0.forget("walking")
            $0.forget("conversational pace")
        }
        store.missing = ["walking", "conversational pace"]
        #expect(store.pending.isEmpty)
    }

    @Test func aKnownPhraseCoversLongerOnes() {
        store.update { $0.type(5, for: "tempo") }
        store.missing = ["tempo pace", "race pace"]
        #expect(store.pending == ["race pace"])
    }

    @Test func notifiesOncePerPhraseWhileItStaysMissing() {
        store.missing = ["tempo pace"]
        #expect(store.unnotified == ["tempo pace"])
        store.markNotified("tempo pace")
        store.missing = ["tempo pace", "race pace"]
        #expect(store.unnotified == ["race pace"])
        store.markNotified("race pace")
        #expect(store.unnotified.isEmpty)
    }

    @Test func notifiesAgainWhenAResolvedPhraseGoesMissing() {
        store.missing = ["tempo pace"]
        store.markNotified("tempo pace")
        store.update { $0.type(5, for: "tempo pace") }
        store.update { $0.forget("tempo pace") }
        #expect(store.unnotified == ["tempo pace"])
    }

    @Test func noticeIdentifiersAreNotRunKeys() {
        #expect(PaceNotice.isNotice(PaceNotice.identifier(for: "tempo pace")))
        #expect(!PaceNotice.isNotice("event|2026-09-22"))
    }
}
