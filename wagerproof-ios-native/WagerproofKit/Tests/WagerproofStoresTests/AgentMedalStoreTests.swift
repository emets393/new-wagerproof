import XCTest
import WagerproofModels
@testable import WagerproofServices
@testable import WagerproofStores

private func medal(_ id: String, _ grade: Int = 1, agent: String = "a") -> AgentMedalUnlock {
    AgentMedalUnlock(agentID: agent, achievementID: id, grade: grade, earnedOn: "2026-12-24")
}

/// Medals inside the return recap: what shows, what's acknowledged, no repeats.
@MainActor
final class AgentMedalCelebrationTests: XCTestCase {
    /// Behaves like the ledger: an acknowledged award is never unseen again.
    private actor Ledger {
        var unseen: [AgentMedalUnlock] = []
        var error: Error?
        var acknowledgementsFail = false
        var tickets: [AgentSettledTicket] = []
        private(set) var acknowledged: [AgentMedalUnlock] = []
        private(set) var reads = 0
        private(set) var marked = 0
        func set(_ unseen: [AgentMedalUnlock], error: Error? = nil) { self.unseen = unseen; self.error = error }
        func set(tickets: [AgentSettledTicket]) { self.tickets = tickets }
        func set(acknowledgementsFail: Bool) { self.acknowledgementsFail = acknowledgementsFail }
        func mark() { marked += 1 }
        func read() throws -> [AgentMedalUnlock] {
            reads += 1
            if let error { throw error }
            return unseen
        }
        func acknowledge(_ unlocks: [AgentMedalUnlock]) throws {
            if let error { throw error }
            if acknowledgementsFail { throw URLError(.timedOut) }
            acknowledged += unlocks
            unseen.removeAll(where: unlocks.contains)
        }
    }

    private var clock = ISO8601DateFormatter().date(from: "2026-12-24T18:00:00Z")!
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "AgentMedalCelebrationTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func store(_ ledger: Ledger, local: [AgentMedalUnlock] = [], user: String = "u1") -> AgentResultsRecapStore {
        let store = AgentResultsRecapStore(defaults: defaults, now: { self.clock },
            fetch: { _, _ in await ledger.tickets }, markSeen: { _ in await ledger.mark() },
            medals: .init(unseen: { try await ledger.read() }, local: { _ in local },
                          acknowledge: { try await ledger.acknowledge($0) }, isKnown: { $0 != "agent.future.medal" }))
        store.bind(userId: user)
        return store
    }
    private func ticket(_ id: String) -> AgentSettledTicket {
        AgentSettledTicket(kind: .pick, ticketID: id, agentID: "a", selection: "", matchup: "", sport: "nfl",
                           day: "2026-12-23", odds: "-110", stake: 1, result: .won, actualResult: nil, gradedAt: clock)
    }
    private func comeBack(_ store: AgentResultsRecapStore, includesMedals: Bool = true) async {
        clock.addTimeInterval(3600)
        store.enteredBackground()
        await store.check(agentIDs: ["A"], includesMedals: includesMedals)
    }
    private func waitForAcknowledgements(_ count: Int, _ ledger: Ledger) async -> [AgentMedalUnlock] {
        for _ in 0..<200 {
            if await ledger.acknowledged.count >= count { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return await ledger.acknowledged
    }

    func testAMedalShowsWithNoSettledTicketAndOnlyOnce() async throws {
        let ledger = Ledger()
        await ledger.set([medal("agent.standing.beacon")])
        let store = store(ledger)
        await store.check(agentIDs: ["A"])
        let recap = try XCTUnwrap(store.pending)
        XCTAssertFalse(recap.hasResults)
        XCTAssertEqual(recap.medals, [medal("agent.standing.beacon")])

        store.markPresented(recap)
        store.markMedalsSeen(recap.medals)
        let acknowledged = await waitForAcknowledgements(1, ledger)
        XCTAssertEqual(acknowledged, recap.medals)
        await comeBack(store)
        XCTAssertNil(store.pending)
        let marked = await ledger.marked
        XCTAssertEqual(marked, 0, "no results were shown")
    }

    func testOnlyMedalsThatWereOnScreenAreAcknowledged() async throws {
        let ledger = Ledger()
        await ledger.set([medal("agent.standing.beacon"), medal("agent.composure.patience")])
        let store = store(ledger)
        await store.check(agentIDs: ["a"])
        let recap = try XCTUnwrap(store.pending)
        store.markPresented(recap)
        store.markMedalsSeen([medal("agent.standing.beacon"), medal("agent.edge.flint")])
        let acknowledged = await waitForAcknowledgements(1, ledger)
        XCTAssertEqual(acknowledged, [medal("agent.standing.beacon")])
        await comeBack(store)
        XCTAssertEqual(store.pending?.medals, [medal("agent.composure.patience")])
    }

    func testAFailedAcknowledgementRetriesWithoutAReplay() async throws {
        let ledger = Ledger()
        await ledger.set([medal("agent.standing.beacon")])
        await ledger.set(acknowledgementsFail: true)
        let store = store(ledger)
        await store.check(agentIDs: ["a"])
        store.markMedalsSeen(try XCTUnwrap(store.pending).medals)

        await ledger.set(acknowledgementsFail: false)
        let relaunched = self.store(ledger)
        await relaunched.check(agentIDs: ["a"])
        XCTAssertNil(relaunched.pending)
        let acknowledged = await waitForAcknowledgements(1, ledger)
        XCTAssertEqual(Set(acknowledged), [medal("agent.standing.beacon")])
    }

    func testAnUpgradeShowsButGradesAlreadyShownDoNot() async throws {
        let ledger = Ledger()
        await ledger.set([medal("agent.specialist.gridiron", 1), medal("agent.specialist.gridiron", 2)])
        let store = store(ledger)
        await store.check(agentIDs: ["a"])
        store.markMedalsSeen(try XCTUnwrap(store.pending).medals)
        _ = await waitForAcknowledgements(2, ledger)

        await ledger.set([medal("agent.specialist.gridiron", 1), medal("agent.specialist.gridiron", 3)])
        await comeBack(store)
        XCTAssertEqual(store.pending?.medals, [medal("agent.specialist.gridiron", 3)])
    }

    /// Before the migration the device works medals out. Afterwards the server
    /// lists the same ones, which must not be celebrated again.
    func testMedalsShownBeforeTheServerLedgerAreNotRepeated() async throws {
        let ledger = Ledger()
        await ledger.set([], error: AgentMedalError.notDeployed)
        let store = store(ledger, local: [medal("agent.specialist.gridiron", 2)])
        await store.check(agentIDs: ["a"])
        XCTAssertNil(store.pending, "first use stays quiet")
        await ledger.set(tickets: [ticket("1")])
        await comeBack(store)
        let recap = try XCTUnwrap(store.pending)
        XCTAssertEqual(recap.medals, [medal("agent.specialist.gridiron", 2)])
        store.markPresented(recap)
        store.markMedalsSeen(recap.medals)

        let backfilled = [medal("agent.specialist.gridiron", 1), medal("agent.specialist.gridiron", 2)]
        await ledger.set(backfilled)
        await comeBack(store)
        XCTAssertNil(store.pending)
        let acknowledged = await waitForAcknowledgements(2, ledger)
        XCTAssertEqual(Set(acknowledged), Set(backfilled))
    }

    /// The server still holds the medal, so a local guess would show it twice.
    func testAnOutageShowsResultsWithoutLocalMedals() async {
        let ledger = Ledger()
        let store = store(ledger, local: [medal("agent.edge.flint")])
        await store.check(agentIDs: ["a"])
        await ledger.set([], error: URLError(.notConnectedToInternet))
        await ledger.set(tickets: [ticket("1")])
        await comeBack(store)
        XCTAssertEqual(store.pending?.settled.count, 1)
        XCTAssertEqual(store.pending?.medals, [])
        await ledger.set([medal("agent.edge.flint")])
        await comeBack(store)
        XCTAssertEqual(store.pending?.medals, [medal("agent.edge.flint")])
    }

    func testOtherAgentsUnknownMedalsAndRestrictedPlansShowNothing() async {
        let ledger = Ledger()
        await ledger.set([medal("agent.standing.beacon", agent: "someone-else"), medal("agent.future.medal")])
        let store = store(ledger)
        await store.check(agentIDs: ["a"])
        XCTAssertNil(store.pending)

        await ledger.set([medal("agent.standing.beacon")])
        let reads = await ledger.reads
        await comeBack(store, includesMedals: false)
        XCTAssertNil(store.pending)
        let later = await ledger.reads
        XCTAssertEqual(later, reads)
        let acknowledged = await ledger.acknowledged
        XCTAssertEqual(acknowledged, [])
    }

    func testSwitchingAccountsDropsUnshownMedals() async throws {
        let ledger = Ledger()
        await ledger.set([medal("agent.standing.beacon")])
        let store = store(ledger)
        await store.check(agentIDs: ["a"])
        let recap = try XCTUnwrap(store.pending)
        store.bind(userId: "u2")
        XCTAssertNil(store.pending)
        store.markMedalsSeen(recap.medals)
        XCTAssertNil(defaults.dictionary(forKey: AgentResultsRecapStore.medalsKey("u2")))
    }
}

/// Medals on the Performance tab.
@MainActor
final class AgentMedalStoreTests: XCTestCase {
    private actor Server {
        var result: Result<[AgentMedalUnlock], Error> = .success([])
        func set(_ result: Result<[AgentMedalUnlock], Error>) { self.result = result }
        func read() throws -> [AgentMedalUnlock] { try result.get() }
    }

    private let history: [AgentBetItem] = (1...10).map { day in
        .pick(AgentPick(id: "\(day)", avatarId: "a", gameId: "g\(day)", sport: .nfl, matchup: "",
                        gameDate: String(format: "2026-11-%02d", day), betType: "spread", pickSelection: "",
                        odds: "-110", units: 1, confidence: 3, reasoningText: "", keyFactors: nil,
                        result: .push, actualResult: nil, gradedAt: nil, createdAt: ""))
    }

    func testTheServerDecidesAndSurvivesADroppedConnection() async {
        let server = Server()
        await server.set(.success([medal("agent.composure.patience")]))
        let store = AgentMedalStore(fetch: { _ in try await server.read() })
        await store.load(agentID: "A", items: history)
        let expected = AgentMedalStore.Shelf(
            awards: ["agent.composure.patience": AgentMedalAward(date: "2026-12-24", grade: nil)], isComplete: true)
        XCTAssertEqual(store.shelf(for: "a"), expected)
        await server.set(.failure(URLError(.notConnectedToInternet)))
        await store.load(agentID: "a", items: history)
        XCTAssertEqual(store.shelf(for: "a"), expected)
    }

    func testHistoryStandsInBeforeTheMigrationButNeverForARefusal() async {
        let server = Server()
        await server.set(.failure(AgentMedalError.notDeployed))
        let store = AgentMedalStore(fetch: { _ in try await server.read() })
        await store.load(agentID: "a", items: history)
        XCTAssertEqual(store.shelf(for: "a")?.isComplete, false)
        XCTAssertNotNil(store.shelf(for: "a")?.awards["agent.foundation.cornerstone"])
        await server.set(.failure(AgentMedalError.denied))
        await store.load(agentID: "a", items: history)
        XCTAssertEqual(store.shelf(for: "a"), .init(awards: [:], isComplete: true))
    }

    func testAnotherAccountInheritsNothing() async {
        let store = AgentMedalStore(fetch: { _ in [medal("agent.standing.beacon")] })
        store.bind(userID: "U1")
        await store.load(agentID: "a", items: [])
        store.bind(userID: "u1")
        XCTAssertNotNil(store.shelf(for: "a"))
        store.bind(userID: "u2")
        XCTAssertNil(store.shelf(for: "a"))
    }

    // MARK: - Wire format

    func testRowsAndAcknowledgementsMatchTheContract() throws {
        let rows = try JSONDecoder().decode([AgentMedalRow].self, from: Data(#"""
        [{"avatar_id":"ABC","achievement_id":"agent.standing.beacon","grade":1,"earned_on":"2026-12-24"},
         {"achievement_id":"agent.craft.caliper","grade":3,"earned_on":"2026-12-01"}]
        """#.utf8))
        XCTAssertEqual(rows[0].unlock(), medal("agent.standing.beacon", agent: "abc"))
        XCTAssertNil(rows[1].unlock())
        XCTAssertEqual(rows[1].unlock(agentID: "ABC")?.agentID, "abc")

        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = try encoder.encode(AgentMedalAcknowledgement([medal("agent.craft.caliper", 3)]))
        XCTAssertEqual(String(decoding: body, as: UTF8.self),
                       #"{"p_awards":[{"achievement_id":"agent.craft.caliper","avatar_id":"a","grade":3}]}"#)
    }

    func testErrorsAreToldApart() {
        XCTAssertEqual(AgentMedalService.classify("PGRST202"), .notDeployed)
        XCTAssertEqual(AgentMedalService.classify("42883"), .notDeployed)
        XCTAssertEqual(AgentMedalService.classify("42501"), .denied)
        XCTAssertNil(AgentMedalService.classify("57014"))
    }
}
