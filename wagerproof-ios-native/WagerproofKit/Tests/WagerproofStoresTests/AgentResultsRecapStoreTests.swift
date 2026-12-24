import XCTest
import WagerproofModels
@testable import WagerproofServices
@testable import WagerproofStores

@MainActor
final class AgentResultsRecapStoreTests: XCTestCase {
    private actor Server {
        var tickets: [AgentSettledTicket] = []
        var fails = false
        var seen: [Date] = []
        private(set) var calls = 0
        private var gate: CheckedContinuation<Void, Never>?
        private var holds = false
        func set(_ tickets: [AgentSettledTicket]) { self.tickets = tickets }
        func set(fails: Bool) { self.fails = fails }
        func hold() { holds = true }
        func release() { holds = false; gate?.resume(); gate = nil }
        func markSeen(_ date: Date) { seen.append(date) }
        func fetch() async throws -> [AgentSettledTicket] {
            calls += 1
            if holds { await withCheckedContinuation { gate = $0 } }
            if fails { throw URLError(.timedOut) }
            return tickets
        }
    }

    private var clock = ISO8601DateFormatter().date(from: "2026-12-24T18:00:00Z")!
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "AgentResultsRecapStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func store(_ server: Server, user: String? = "u1") -> AgentResultsRecapStore {
        let store = AgentResultsRecapStore(defaults: defaults, now: { self.clock },
            fetch: { _, _ in try await server.fetch() }, markSeen: { await server.markSeen($0) },
            medals: .init(unseen: { [] }, local: { _ in [] }, acknowledge: { _ in }))
        store.bind(userId: user)
        return store
    }
    private func ticket(_ id: String, _ result: AgentPick.PickResultStatus = .won, agent: String = "a") -> AgentSettledTicket {
        AgentSettledTicket(kind: .pick, ticketID: id, agentID: agent, selection: "", matchup: "", sport: "nfl",
                           day: "2026-12-23", odds: "-110", stake: 1, result: result, actualResult: nil, gradedAt: clock)
    }
    private func comeBack(_ store: AgentResultsRecapStore, after minutes: Double = 60) async {
        clock.addTimeInterval(minutes * 60)
        store.enteredBackground()
        await store.check(agentIDs: ["A"])
    }

    func testFirstUseIsQuietThenNewResultsAppearOnce() async throws {
        let server = Server()
        await server.set([ticket("1"), ticket("2", .lost)])
        let store = store(server)
        await store.check(agentIDs: ["a"])
        XCTAssertNil(store.pending)

        await server.set([ticket("1"), ticket("2", .lost), ticket("3")])
        await comeBack(store)
        let recap = try XCTUnwrap(store.pending)
        XCTAssertEqual(recap.settled.map(\.ticketID), ["3"])
        store.markPresented(recap)
        XCTAssertNil(store.pending)

        await comeBack(store)
        XCTAssertNil(store.pending)
        let relaunched = self.store(server)
        await relaunched.check(agentIDs: ["a"])
        XCTAssertNil(relaunched.pending)
    }

    func testAnUnshownRecapSurvivesARelaunch() async {
        let server = Server()
        let store = store(server)
        await store.check(agentIDs: ["a"])
        await server.set([ticket("1")])
        await comeBack(store)
        XCTAssertNotNil(store.pending)
        let relaunched = self.store(server)
        await relaunched.check(agentIDs: ["a"])
        XCTAssertEqual(relaunched.pending?.settled.count, 1)
    }

    func testOnlyAReturnChecksAgainAndNotTooOften() async {
        let server = Server()
        let store = store(server)
        await store.check(agentIDs: ["a"])
        clock.addTimeInterval(3600)
        await store.check(agentIDs: ["a"])
        var calls = await server.calls
        XCTAssertEqual(calls, 1)
        await comeBack(store, after: 0)
        await comeBack(store, after: 1)
        calls = await server.calls
        XCTAssertEqual(calls, 2)
    }

    func testAFailedReadRecordsNothingAndRetries() async {
        let server = Server()
        await server.set(fails: true)
        let store = store(server)
        await store.check(agentIDs: ["a"])
        XCTAssertNil(defaults.data(forKey: AgentResultsRecapStore.key("u1")))
        await server.set(fails: false)
        await store.check(agentIDs: ["a"])
        XCTAssertNotNil(defaults.data(forKey: AgentResultsRecapStore.key("u1")))
    }

    func testAccountsNeverShareStateOrLateResponses() async {
        let server = Server()
        let store = store(server)
        await store.check(agentIDs: ["a"])
        await server.set([ticket("1")])
        await comeBack(store)
        XCTAssertNotNil(store.pending)

        store.bind(userId: "u2")
        XCTAssertNil(store.pending)
        await store.check(agentIDs: ["a"])
        XCTAssertNil(store.pending, "u2's first use must be quiet")

        store.bind(userId: "U1")
        await server.hold()
        let late = Task { await store.check(agentIDs: ["a"]) }
        while await server.calls < 4 { await Task.yield() }
        store.bind(userId: nil)
        await server.release()
        await late.value
        XCTAssertNil(store.pending)
    }

    func testRowsFromOtherAgentsAreIgnored() async {
        let server = Server()
        let store = store(server)
        await store.check(agentIDs: ["a"])
        await server.set([ticket("1", agent: "someone-else")])
        await comeBack(store)
        XCTAssertNil(store.pending)
    }

    func testDamagedStateStaysQuiet() async {
        defaults.set(Data("nope".utf8), forKey: AgentResultsRecapStore.key("u1"))
        let server = Server()
        await server.set([ticket("1")])
        let store = store(server)
        await store.check(agentIDs: ["a"])
        XCTAssertNil(store.pending)
    }

    func testRowsDecodeExactlyAndRejectAMissingStake() throws {
        let base = #""id":"P1","avatar_id":"A","sport":"nfl","matchup":"KC @ BUF","day":"2026-12-23","result":"won","actual_result":"Bills 27, Chiefs 24""#
        let parlay = try JSONDecoder().decode(AgentSettledRow.self, from: Data(#"{\#(base),"units":"2.0","odds":"+900","settled":"3.5","legs_count":3,"graded_at":"2026-12-24T07:00:03.123456+00:00","legs":[{"pick_selection":"Bills ML","matchup":"KC @ BUF","leg_result":"won"}]}"#.utf8))
        let ticket = try XCTUnwrap(parlay.ticket(.parlay))
        XCTAssertEqual(ticket.selection, "3-leg parlay")
        XCTAssertEqual(ticket.netUnits, 5)
        XCTAssertEqual(ticket.legs.map(\.result), [.won])
        XCTAssertEqual(ticket.gradedAt.timeIntervalSince(ISO8601DateFormatter().date(from: "2026-12-24T07:00:03Z")!), 0.123456, accuracy: 1e-4)
        XCTAssertNotNil(AgentSettledRow.date("2026-12-24T07:00:03+00:00"))
        XCTAssertThrowsError(try JSONDecoder().decode(AgentSettledRow.self, from: Data("{\(base)}".utf8)))
        let ungraded = try JSONDecoder().decode(AgentSettledRow.self, from: Data(#"{\#(base),"units":1}"#.utf8))
        XCTAssertNil(ungraded.ticket(.pick))
    }
}

@MainActor
final class AgentWinAlertStoreTests: XCTestCase {
    private actor Service: AgentWinAlertServing {
        var settings = AgentWinAlertSettings(available: true, enabled: false)
        var fails = false
        private(set) var writes: [Bool] = []
        func set(available: Bool) { settings = .init(available: available, enabled: settings.enabled) }
        func set(fails: Bool) { self.fails = fails }
        func fetch() throws -> AgentWinAlertSettings { if fails { throw URLError(.timedOut) }; return settings }
        func setEnabled(_ enabled: Bool) throws -> AgentWinAlertSettings {
            if fails { throw URLError(.timedOut) }
            writes.append(enabled)
            settings = .init(available: settings.available, enabled: enabled)
            return settings
        }
        func markSeen(through date: Date) {}
    }

    func testHiddenUntilTheServerOffersAlerts() async {
        let service = Service()
        let store = AgentWinAlertStore(service: service, prepareDevice: { _ in true })
        await store.load(userId: nil)
        XCTAssertNil(store.isEnabled)
        await service.set(available: false)
        await store.load(userId: UUID())
        XCTAssertNil(store.isEnabled)
        await service.set(available: true)
        await service.set(fails: true)
        await store.load(userId: UUID())
        XCTAssertNil(store.isEnabled)
    }

    func testOptInNeedsPermissionAndOptOutDoesNot() async {
        let service = Service()
        var allowed = false
        let store = AgentWinAlertStore(service: service, prepareDevice: { _ in allowed })
        await store.load(userId: UUID())
        XCTAssertEqual(store.isEnabled, false)
        let denied = await store.setEnabled(true)
        XCTAssertEqual(denied, .permissionDenied)
        XCTAssertEqual(store.isEnabled, false)
        allowed = true
        let on = await store.setEnabled(true)
        XCTAssertEqual(on, .saved)
        allowed = false
        let off = await store.setEnabled(false)
        XCTAssertEqual(off, .saved)
        let writes = await service.writes
        XCTAssertEqual(writes, [true, false])
    }

    func testAFailedSaveRestoresTheSwitch() async {
        let service = Service()
        let store = AgentWinAlertStore(service: service, prepareDevice: { _ in true })
        await store.load(userId: UUID())
        await service.set(fails: true)
        let result = await store.setEnabled(true)
        XCTAssertEqual(result, .failed)
        XCTAssertEqual(store.isEnabled, false)
        XCTAssertFalse(store.isSaving)
    }
}
