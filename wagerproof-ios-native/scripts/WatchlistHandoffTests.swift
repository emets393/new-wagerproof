// Run with scripts/test-watchlist-handoff.sh. Every event, price and id here is
// invented. It proves which links are refused and how accepted ones are written,
// not that a sportsbook loads them.
import Foundation

private struct Failure: Error, CustomStringConvertible { let description: String }

private func expect(_ success: Bool, _ message: @autoclosure () -> String) throws {
    if !success { throw Failure(description: message()) }
}
private func equal<T: Equatable>(_ got: T, _ want: T, _ what: String) throws {
    try expect(got == want, "\(what): got \(got), want \(want)")
}

private typealias Problem = WatchlistHandoff.Problem

// MARK: - Fixtures

private let now = WatchlistBookSample.instant("2026-12-27T15:00:00Z")!
private let one = "2026-12-27T18:00:00Z", four = "2026-12-27T21:25:00Z"

private func fanDuel(_ market: String, _ selection: String) -> [String: Any] {
    ["link": "https://sportsbook.fanduel.com/addToBetslip?marketId=\(market)&selectionId=\(selection)", "sid": selection]
}
private func draftKings(_ id: String) -> [String: Any] {
    ["link": "https://sportsbook.draftkings.com/?outcomes=\(id)", "sid": id]
}
private func outcome(_ name: String, _ price: Int?, _ point: Double? = nil, player: String? = nil, ids: [String: Any]) -> [String: Any] {
    var out = ids
    out["name"] = name
    out["price"] = price
    out["point"] = point
    out["description"] = player
    return out
}
private func market(_ key: String, _ outcomes: [[String: Any]]) -> [String: Any] { ["key": key, "outcomes": outcomes] }
private func bookmaker(_ key: String, _ markets: [[String: Any]]) -> [String: Any] { ["key": key, "title": key, "markets": markets] }
private func event(_ id: String, _ away: String, _ home: String, _ start: String, sport: String = "americanfootball_nfl",
                   _ books: [[String: Any]]) -> [String: Any] {
    ["id": id, "sport_key": sport, "commence_time": start, "away_team": away, "home_team": home, "bookmakers": books]
}

private func bills(_ start: String = one, id: String = "e1") -> [String: Any] {
    event(id, "Kansas City Chiefs", "Buffalo Bills", start, [
        bookmaker("draftkings", [
            market("h2h", [outcome("Buffalo Bills", -130, ids: draftKings("0ML101_1")),
                           outcome("Kansas City Chiefs", 110, ids: draftKings("0ML101_3"))]),
            market("spreads", [outcome("Buffalo Bills", -110, -2.5, ids: draftKings("0HC101N250_1")),
                               outcome("Kansas City Chiefs", -110, 2.5, ids: draftKings("0HC101P250_3"))]),
            market("totals", [outcome("Over", -105, 47.5, ids: draftKings("0OU101O4750_1")),
                              outcome("Under", -115, 47.5, ids: draftKings("0OU101U4750_3"))]),
        ]),
        // One book split into two objects, as separate requests return it.
        bookmaker("draftkings", [
            market("player_pass_yds", [outcome("Over", -115, 249.5, player: "Josh Allen", ids: draftKings("0QA1#5_1")),
                                       outcome("Under", -105, 249.5, player: "Josh Allen", ids: draftKings("0QA1#5_3"))]),
            market("player_anytime_td", [outcome("Yes", 120, player: "Josh Allen", ids: draftKings("0TD1_1"))]),
        ]),
        bookmaker("fanduel", [
            market("h2h", [outcome("Buffalo Bills", -132, ids: fanDuel("42.1001", "11")),
                           outcome("Kansas City Chiefs", 112, ids: fanDuel("42.1001", "12"))]),
            market("spreads", [outcome("Buffalo Bills", -108, -3, ids: fanDuel("42.1002", "13"))]),
        ]),
    ])
}
private func jets(_ start: String = four, id: String = "e2") -> [String: Any] {
    event(id, "Los Angeles Rams", "New York Jets", start, [
        bookmaker("draftkings", [market("h2h", [outcome("New York Jets", 150, ids: draftKings("0ML202_1")),
                                                outcome("Los Angeles Rams", -175, ids: draftKings("0ML202_3"))])]),
        bookmaker("fanduel", [market("h2h", [outcome("New York Jets", 152, ids: fanDuel("42.2001", "21")),
                                             outcome("Los Angeles Rams", -178, ids: fanDuel("42.2001", "22"))])]),
    ])
}
private func sample(_ events: [[String: Any]] = [bills(), jets()], captured: String = "2026-12-27T14:00:00Z") throws -> WatchlistBookSample {
    let data = try JSONSerialization.data(withJSONObject: ["capturedAt": captured, "events": events])
    return try JSONDecoder().decode(WatchlistBookSample.self, from: data)
}

private func pick(_ market: WatchlistPick.Market = .moneyline, _ side: WatchlistPick.Side = .home, line: Double? = nil, prop: String? = nil,
                  away: String = "Kansas City", home: String = "Buffalo", start: String? = one, day: String = "2026-12-27",
                  sport: String = "nfl", price: Int? = -130) -> WatchlistPick {
    WatchlistPick(id: "\(away)@\(home)|\(market)|\(side)|\(prop ?? "")", sport: sport, sportLabel: sport.uppercased(), gameKey: "\(away)@\(home)",
                  market: market, side: side, line: line, propKey: prop, title: "\(home) pick", matchup: "\(away) @ \(home)",
                  away: .init(name: away, abbr: away), home: .init(name: home, abbr: home), price: price, savedPrice: price,
                  priceAt: nil, startsAt: start.flatMap(WatchlistBookSample.instant), dateKey: day, savedAt: now)
}
private let jetsPick = pick(away: "LA Rams", home: "NY Jets", start: four, price: 150)

private func review(_ picks: [WatchlistPick], _ book: WatchlistBook = .draftkings, _ data: WatchlistBookSample? = nil,
                    at date: Date = now) throws -> WatchlistHandoff {
    .review(picks, book: book, sample: try data ?? sample(), now: date)
}

/// One bad leg must be named, and must take the whole link with it.
private func refused(_ bad: WatchlistPick, _ want: Problem, _ what: String) throws { try refused(bad, want, .draftkings, what) }
private func refused(_ bad: WatchlistPick, _ want: Problem, _ book: WatchlistBook, _ what: String) throws {
    try refused(bad, want, book, try sample(), what)
}
private func refused(_ bad: WatchlistPick, _ want: Problem, _ book: WatchlistBook, _ data: WatchlistBookSample, _ what: String) throws {
    let result = try review([bad, jetsPick], book, data)
    try equal(result.legs[0].result, .failure(want), what)
    try expect(result.link == nil && result.blocker != nil, "\(what): a link survived a leg that didn’t match")
}

// MARK: - Tests

private func checkDraftKings() throws {
    let result = try review([pick(), jetsPick])
    try equal(result.blocker, nil, "blocker")
    try equal(result.link?.url.absoluteString, "https://sportsbook.draftkings.com/?outcomes=0ML101_1%2B0ML202_1", "link")
    try equal(result.legs[0].match?.price, -130, "sample price")
    try equal(result.legs[0].match?.wording, "Buffalo Bills", "book wording")

    let prop = try review([pick(.prop, .over, line: 249.5, prop: "josh allen|player_pass_yds"), jetsPick])
    try equal(prop.link?.url.absoluteString, "https://sportsbook.draftkings.com/?outcomes=0QA1%235_1%2B0ML202_1", "# in an id is escaped")
}

private func checkFanDuel() throws {
    let link = try review([pick(), jetsPick], .fanduel).link
    try equal(link?.url.absoluteString, "https://sportsbook.fanduel.com/addToBetslip?marketId%5B0%5D=42.1001&selectionId%5B0%5D=11"
              + "&marketId%5B1%5D=42.2001&selectionId%5B1%5D=21", "opened link")
    try equal(link?.text, "https://sportsbook.fanduel.com/addToBetslip?marketId[0]=42.1001&selectionId[0]=11"
              + "&marketId[1]=42.2001&selectionId[1]=21", "copied link")
}

private func checkEveryMarket() throws {
    let cases: [(WatchlistPick, String)] = [
        (pick(.moneyline, .away), "0ML101_3"),
        (pick(.spread, .home, line: -2.5), "0HC101N250_1"),
        (pick(.spread, .away, line: 2.5), "0HC101P250_3"),
        (pick(.total, .over, line: 47.5), "0OU101O4750_1"),
        (pick(.total, .under, line: 47.5), "0OU101U4750_3"),
        (pick(.prop, .under, line: 249.5, prop: "josh allen|player_pass_yds"), "0QA1#5_3"),
        (pick(.prop, .over, prop: "josh allen|player_anytime_td"), "0TD1_1"),
    ]
    for (bet, id) in cases {
        try equal(try review([bet, jetsPick]).legs[0].match?.selection, .draftkings(outcome: id), bet.id)
    }
    try equal(try review([cases[1].0, jetsPick]).legs[0].match?.wording, "Buffalo Bills -2.5", "spread wording")
}

private func checkLines() throws {
    try refused(pick(.spread, .home, line: -3), .differentLine([-2.5]), "half a point off")
    try refused(pick(.spread, .home, line: 2.5), .differentLine([-2.5]), "wrong sign")
    try refused(pick(.spread, .home, line: -2.5), .differentLine([-3]), .fanduel, "each book has its own line")
    try refused(pick(.total, .over, line: 48), .differentLine([47.5]), "total")
    try refused(pick(.prop, .over, line: 250.5, prop: "josh allen|player_pass_yds"), .differentLine([249.5]), "prop")
}

private func checkSameGameTicket() throws {
    // Even if a grouped pick carries a stale single selection, never resolve
    // that one leg as a substitute for the whole ticket.
    var grouped = pick()
    grouped.sameGameTicket = .init(gameID: "one", legs: [
        .init(gameID: "one", market: "moneyline", side: .home, title: "BUF ML", odds: -130),
        .init(gameID: "one", market: "total", side: .under, title: "Under 47.5", odds: -115, line: 47.5)
    ], book: nil)
    try expect(grouped.sameGameTicket != nil, "test requires a valid grouped ticket")
    try refused(grouped, .unsupported, "same-game ticket has no joint selection")
}

private func checkMissing() throws {
    try refused(pick(away: "Miami", home: "New England"), .noGame, "game not in the sample")
    try refused(pick(away: "Buffalo", home: "Kansas City"), .noGame, "home and away swapped")
    try refused(pick(sport: "cfb"), .noGame, "same names in another league")
    try refused(pick(.total, .over, line: 47.5), .noMarket, .fanduel, "market missing at one book")
    try refused(pick(.prop, .over, line: 249.5, prop: "allen|player_pass_yds"), .noSelection, "part of a player’s name")
    try refused(pick(.custom, .home), .unsupported, "agent’s own words")
    try refused(pick(.moneyline, .undecided), .unsupported, "no side")
    try refused(pick(.spread, .home), .unsupported, "spread without a line")
    try refused(pick(.prop, .over, prop: "josh allen|player_pass_yds"), .unsupported, "prop without a line")

    let noBook = event("e1", "Kansas City Chiefs", "Buffalo Bills", one, [bookmaker("betmgm", [market("h2h", [])])])
    try refused(pick(), .noBook, .draftkings, try sample([noBook, jets()]), "book missing")
}

/// One h2h outcome with everything right except what the caller breaks.
private func only(_ outcomes: [[String: Any]], book: String = "draftkings") throws -> WatchlistBookSample {
    try sample([event("e1", "Kansas City Chiefs", "Buffalo Bills", one, [bookmaker(book, [market("h2h", outcomes)])]), jets()])
}

private func checkPricesAndIDs() throws {
    let name = "Buffalo Bills"
    try refused(pick(), .noPrice, .draftkings, try only([outcome(name, nil, ids: draftKings("0ML101_1"))]), "no price")
    try refused(pick(), .noPrice, .draftkings, try only([outcome(name, 50, ids: draftKings("0ML101_1"))]), "not American odds")
    let badDK: [(String, [String: Any])] = [
        ("no ids", [:]),
        ("link and sid disagree", ["link": "https://sportsbook.draftkings.com/?outcomes=0ML101_3", "sid": "0ML101_1"]),
        ("another host", ["link": "https://sportsbook.draftkings.com.example.com/?outcomes=0ML101_1", "sid": "0ML101_1"]),
        ("host hidden behind a user name", ["link": "https://sportsbook.draftkings.com@example.com/?outcomes=0ML101_1", "sid": "0ML101_1"]),
        ("not https", ["link": "http://sportsbook.draftkings.com/?outcomes=0ML101_1", "sid": "0ML101_1"]),
        ("two ids in one", ["sid": "0ML101_1+0ML999_1"]),
        ("event page only", ["link": "https://sportsbook.draftkings.com/event/123"]),
    ]
    for (what, ids) in badDK { try refused(pick(), .noLink, .draftkings, try only([outcome(name, -130, ids: ids)]), what) }
    let badFD: [(String, [String: Any])] = [
        ("sid without a market", ["sid": "11"]),
        ("sid disagrees", ["link": "https://sportsbook.fanduel.com/addToBetslip?marketId=42.1&selectionId=11", "sid": "12"]),
        ("repeated market", ["link": "https://sportsbook.fanduel.com/addToBetslip?marketId=42.1&marketId=42.2&selectionId=11"]),
        ("ids that aren’t numbers", ["link": "https://sportsbook.fanduel.com/addToBetslip?marketId=42.1&selectionId=11%26stake%3D50"]),
    ]
    for (what, ids) in badFD { try refused(pick(), .noLink, .fanduel, try only([outcome(name, -130, ids: ids)], book: "fanduel"), what) }

    let bare = try only([outcome(name, -130, ids: ["link": "https://sportsbook.draftkings.com/event/9?outcomes=0QA1#5_1"])])
    try equal(try review([pick(), jetsPick], .draftkings, bare).legs[0].match?.selection, .draftkings(outcome: "0QA1#5_1"),
              "an unescaped # in the feed’s link is kept")
}

private func checkAmbiguous() throws {
    let twice = [outcome("Buffalo Bills", -130, ids: draftKings("0ML101_1")), outcome("Buffalo Bills", -125, ids: draftKings("0ML101_9"))]
    try refused(pick(), .severalSelections, .draftkings, try only(twice), "two different selections")
    try refused(pick(), .severalGames, .draftkings, try sample([bills(), bills(id: "e9"), jets()]), "two games fit")
    // The same game sent twice, unchanged, is still one game.
    let copies = try review([pick(), jetsPick], .draftkings, try sample([bills(), bills(), jets()]))
    try expect(copies.link != nil, "identical copies: \(copies.blocker ?? "")")
}

private func checkTimes() throws {
    try refused(pick(start: "2026-12-27T14:59:00Z"), .started, "saved start has passed")
    try refused(pick(start: "2026-12-27T15:20:00Z"), .started, .draftkings, try sample([bills("2026-12-27T14:55:00Z"), jets()]),
                "sample start has passed")
    try refused(pick(start: "2026-12-27T21:00:00Z"), .differentTime, "three hours apart")
    try refused(pick(start: nil, day: "2026-12-28"), .differentTime, "another day")
    try expect(try review([pick(start: nil), jetsPick]).link != nil, "the Eastern day is enough when no time is saved")
    try expect(try review([pick(start: "2026-12-27T18:10:00Z"), jetsPick]).link != nil, "ten minutes apart is one game")
    // A link shown before kickoff must go away once the game starts.
    try expect(try review([pick(), jetsPick], at: WatchlistBookSample.instant(one)!).link == nil, "closes at kickoff")
}

private func checkStale() throws {
    for (captured, isFresh) in [("2026-12-27T03:00:00Z", true), ("2026-12-27T02:59:59Z", false), ("2026-12-27T15:04:00Z", true),
                                ("2026-12-27T15:06:00Z", false), ("yesterday", false)] {
        let data = try sample(captured: captured)
        let result = try review([pick(), jetsPick], .draftkings, data)
        try equal(result.link != nil, isFresh, "captured \(captured)")
        try equal(WatchlistHandoff.linkTest(book: .draftkings, sample: data, now: now) != nil, isFresh, "link test, captured \(captured)")
    }
}

private func checkLegCount() throws {
    try expect(try review([]).link == nil && review([pick()]).link == nil, "needs two legs")
    // Two good legs must not become a two-leg parlay when the third is missing.
    let partial = try review([pick(), jetsPick, pick(away: "Miami", home: "New England")])
    try equal(partial.legs.compactMap(\.match).count, 2, "two of three match")
    try equal(partial.link, nil, "two of three match")
    try expect(partial.blocker?.hasPrefix("1 of 3 legs") == true, "names the shortfall: \(partial.blocker ?? "nil")")
    let sameGame = try review([pick(), pick(.total, .over, line: 47.5)])
    try expect(sameGame.link != nil && sameGame.blocker == nil, "different markets on one event")
    let conflict = try review([pick(), pick(.spread, .home, line: -2.5)])
    try equal(conflict.link, nil, "overlapping results cannot combine")
    try equal(conflict.blocker, "Two legs compete in the same market.", "conflicting markets")
    let a = WatchlistBookSelection.draftkings(outcome: "0ML101_1"), b = WatchlistBookSelection.fanduel(market: "42.1", selection: "1")
    try expect(WatchlistBookLink([a, a], book: .draftkings) == nil, "the same leg twice")
    try expect(WatchlistBookLink([a, b], book: .draftkings) == nil, "legs from two books")
    let three = (1...3).map { WatchlistBookSelection.fanduel(market: "42.\($0)", selection: "\($0)") }
    let url = try review([pick(), jetsPick], .fanduel).link!.url
    try expect(WatchlistBookLink(three, book: .fanduel).map { WatchlistBookLink.selections(in: $0.url, book: .fanduel) == three } == true, "three legs, in order")
    try expect(WatchlistBookLink.selections(in: url, book: .draftkings) == nil, "a FanDuel link is not a DraftKings one")
    for bad in ["https://sportsbook.draftkings.com/?outcomes=a_1%2Bb_1&stake=50", "https://sportsbook.draftkings.com/?outcomes=a_1%2Bb#c",
                "http://sportsbook.draftkings.com/?outcomes=a_1", "https://sportsbook.draftkings.com:8443/?outcomes=a_1"] {
        try expect(WatchlistBookLink.selections(in: URL(string: bad)!, book: .draftkings) == nil, "refuses \(bad)")
    }
}

private func checkNames() throws {
    func same(_ odds: String, _ saved: String, _ sport: String) -> Bool { WatchlistBookNames.isTeam(odds, saved, sport: sport) }
    try expect(same("Los Angeles Rams", "LA Rams", "nfl") && !same("Los Angeles Chargers", "LA Rams", "nfl"), "NFL cities")
    try expect(!same("Unknown", "Unknown", "nfl"), "an unknown NFL team never matches")
    try expect(same("Los Angeles Clippers", "LA Clippers", "nba") && !same("Los Angeles Lakers", "LA Clippers", "nba"), "Clippers")
    try expect(same("Air Force Falcons", "Air Force", "cfb"), "college alias")
    try expect(same("Washington St Cougars", "Washington State", "ncaab"), "shortened State")
    try expect(!same("Washington State Cougars", "Washington", "cfb"), "Washington State is not Washington")
    try expect(!same("Tennessee State Tigers", "Tennessee", "ncaab"), "Tennessee State is not Tennessee")
}

private func checkLinkTest() throws {
    let test = WatchlistHandoff.linkTest(book: .fanduel, sample: try sample([jets(), bills()]), now: now)
    try equal(test?.legs.map(\.title), ["Buffalo Bills to win", "New York Jets to win"], "earliest two games")
    try equal(test?.legs.compactMap(\.match?.price), [-132, 152], "prices")
    try expect(test?.link != nil && test?.legs.allSatisfy { $0.savedPrice == nil && $0.startsAt != nil } == true, "has a link, times and no saved prices")
    func offered(_ events: [[String: Any]]) throws -> Bool {
        WatchlistHandoff.linkTest(book: .draftkings, sample: try sample(events), now: now) != nil
    }
    try expect(!(try offered([])), "empty sample")
    try expect(!(try offered([bills(), bills(id: "e3"), bills()])), "needs different teams")
    try expect(!(try offered([bills("2026-12-27T15:05:00Z"), jets()])), "a game about to start is skipped")
    let noLink = event("e2", "Los Angeles Rams", "New York Jets", four, [bookmaker("draftkings", [market("h2h", [outcome("New York Jets", 150, ids: [:])])])])
    try expect(!(try offered([bills(), noLink])), "a game without a link is skipped")
}

private func checkPricePreview() throws {
    let row = event("e2", "Los Angeles Rams", "New York Jets", four, [bookmaker("draftkings", [market("h2h", [outcome("New York Jets", 150, ids: [:])])])])
    let original = try sample([bills(), row])
    let prices = WatchlistBookSample(pricesOnly: true, capturedAt: original.capturedAt, events: original.events)
    let preview = WatchlistHandoff.linkTest(book: .draftkings, sample: prices, now: now)
    try equal(preview?.legs.compactMap { $0.match?.price }, [-130, 150], "prices retained without identifiers")
    try expect(preview?.link == nil && preview?.blocker != nil, "a price preview can never open a slip")
    let saved = try review([pick(), jetsPick], .draftkings, prices)
    try expect(saved.link == nil && saved.legs.allSatisfy { $0.match != nil }, "saved picks can still compare prices")
}

private func checkPreferredBook() throws {
    try equal(WatchlistBook.preferred([]), .draftkings, "nothing chosen")
    try equal(WatchlistBook.preferred(["fanduel", "betmgm"]), .fanduel, "FanDuel only")
    try equal(WatchlistBook.preferred(["fanduel", "draftkings"]), .draftkings, "both")
    try equal(WatchlistBook.preferred(["betmgm"]), .draftkings, "neither")
}

@main
private enum WatchlistHandoffTests {
    static func main() {
        var passed = 0, failed = 0
        func test(_ name: String, _ body: () throws -> Void) {
            do { try body(); passed += 1 } catch { failed += 1; print("FAIL \(name): \(error)") }
        }
        test("DraftKings link", checkDraftKings)
        test("FanDuel link", checkFanDuel)
        test("every market", checkEveryMarket)
        test("different lines", checkLines)
        test("same-game ticket", checkSameGameTicket)
        test("missing data", checkMissing)
        test("prices and ids", checkPricesAndIDs)
        test("ambiguous matches", checkAmbiguous)
        test("start times", checkTimes)
        test("sample age", checkStale)
        test("legs and link checks", checkLegCount)
        test("team names", checkNames)
        test("two-game link test", checkLinkTest)
        test("preferred book", checkPreferredBook)
        test("price preview", checkPricePreview)
        print("Watchlist handoff — \(passed) passed, \(failed) failed")
        if failed > 0 { exit(1) }
    }
}
