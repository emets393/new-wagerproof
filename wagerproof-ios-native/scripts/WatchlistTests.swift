// Run with scripts/test-watchlist.sh. Covers the Watchlist's numbers, which picks
// may be multiplied together, and what the shared text says and leaves out.
import Foundation

private struct Failure: Error, CustomStringConvertible {
    let description: String
}

private func expect(_ success: Bool, _ message: @autoclosure () -> String) throws {
    if !success { throw Failure(description: message()) }
}

private func equal<T: Equatable>(_ got: T, _ want: T, _ what: String) throws {
    try expect(got == want, "\(what): got \(got), want \(want)")
}

private func close(_ got: Double, _ want: Double, _ what: String) throws {
    try expect(abs(got - want) < 0.005, "\(what): got \(got), want \(want)")
}

private func pick(_ title: String, game: String, price: Int?, market: WatchlistPick.Market = .moneyline,
                  side: WatchlistPick.Side = .home, line: Double? = nil, saved: Double = 0) -> WatchlistPick {
    WatchlistPick(id: "\(game)|\(title)", sport: "nfl", sportLabel: "NFL", gameKey: game, market: market, side: side,
                  line: line, propKey: nil, title: title, matchup: "KC @ BUF", away: nil, home: nil, price: price,
                  savedPrice: price, priceAt: nil, startsAt: nil, dateKey: "2026-12-27",
                  savedAt: Date(timeIntervalSince1970: saved))
}

private func price(_ value: Int) -> String { value > 0 ? "+\(value)" : "\(value)" }

private func share(_ picks: [WatchlistPick], wager: Int = 10) -> String {
    WatchlistShare.text(picks, estimate: WatchlistEstimate(picks), wager: wager, price: price) { _ in "Sun, Dec 27" }
}

private func checkProfit() throws {
    let favourite = WatchlistEstimate([pick("A", game: "1", price: -110)])
    try close(favourite.profit(wager: 110), 100, "$110 at -110 wins")
    try equal(favourite.american, -110, "single odds")
    let underdog = WatchlistEstimate([pick("A", game: "1", price: 150)])
    try close(underdog.profit(wager: 10), 15, "$10 at +150 wins, without the wager")
    let even = WatchlistEstimate([pick("A", game: "1", price: 100)])
    try close(even.profit(wager: 25), 25, "$25 at +100 wins")
}

private func checkCombined() throws {
    let two = WatchlistEstimate([pick("A", game: "1", price: -110), pick("B", game: "2", price: -110)])
    try equal(two.american, 264, "two -110 legs")
    // From the unrounded price, not from +264.
    try close(two.profit(wager: 10), 26.446, "two -110 legs, $10")
    try close(two.impliedChance, 0.27439, "two -110 legs, chance")
    try equal(two.chanceText, "27%", "chance text")
    try equal(WatchlistEstimate([]).american, nil, "no picks has no odds")
}

private func checkSafety() throws {
    let undecided = pick("Prop", game: "3", price: 200, market: .prop, side: .undecided)
    let picks = [pick("Priced", game: "1", price: 120), pick("Unpriced", game: "2", price: nil), undecided]
    try equal(WatchlistEstimate(picks).countedIDs, ["1|Priced"], "unpriced and undecided picks stay out")

    let sameGame = [pick("Over", game: "1", price: -110, market: .total, side: .over, line: 44, saved: 1),
                    pick("Home", game: "1", price: -150, saved: 2)]
    let estimate = WatchlistEstimate(sameGame)
    try equal(estimate.count, 1, "one pick per game")
    try equal(estimate.american, -110, "same-game prices are never multiplied")

    var left = pick("Left out", game: "1", price: 300)
    left.isExcluded = true
    try equal(WatchlistEstimate([left]).count, 0, "an unticked pick stays out")
}

private typealias Leg = WatchlistPick.SameGameLeg
private typealias Ticket = WatchlistPick.SameGameTicket
private let ml = Leg(gameID: "g", market: "moneyline", side: .away, title: "KC ML", odds: +120)
private let total = Leg(gameID: "g", market: "total", side: .under, title: "Under 48", odds: -110, line: 48)
private let prop = Leg(gameID: "g", market: "player_pass_yds", side: .over,
                       title: "J. Allen · Over 220.5 Passing Yards", odds: -115, line: 220.5, playerID: "12")

private func checkTicketIdentity() throws {
    func id(_ legs: [Leg]) -> String? {
        Ticket(gameID: "g", legs: legs, book: nil)?.id(gameKey: "nfl|g")
    }
    let original = id([ml, total, prop])
    try expect(original != nil, "valid three-leg ticket")
    let repriced = Leg(gameID: "g", market: "moneyline", side: .away, title: "Chiefs ML", odds: +115)
    try equal(id([prop, repriced, total]), original, "order, price and wording do not create a new ticket")
    var alternate = prop
    alternate.line = 225.5
    try expect(id([ml, total, alternate]) != original, "exact prop line matters")
    alternate = prop
    alternate.playerID = "13"
    try expect(id([ml, total, alternate]) != original, "identical display names do not merge players")
    try expect(id([alternate, prop]) != nil, "distinct players may share a market")
    let f5 = Leg(gameID: "g", market: "f5_moneyline", side: .away, title: "F5 KC ML", odds: +140)
    try expect(id([ml, f5]) != nil, "first five is distinct from full game")
}

private func checkTicketSafety() throws {
    let otherGame = Leg(gameID: "h", market: "spread", side: .away, title: "KC +3", odds: -110, line: 3)
    let oppositeTeam = Leg(gameID: "g", market: "spread", side: .home, title: "BUF -3", odds: -110, line: -3)
    let oppositeTotal = Leg(gameID: "g", market: "total", side: .over, title: "Over 48", odds: +100, line: 48)
    let badOdds = Leg(gameID: "g", market: "moneyline", side: .away, title: "KC ML", odds: Int.min)
    let badSide = Leg(gameID: "g", market: "moneyline", side: .under, title: "KC ML", odds: -140)
    var alternate = prop, missingPlayer = prop, missingLine = total, badLine = total
    alternate.line = 225.5
    missingPlayer.playerID = " "
    missingLine.line = nil
    badLine.line = .nan
    for pair in [[], [ml], [ml, ml], [ml, otherGame], [ml, oppositeTeam], [total, oppositeTotal],
                 [prop, alternate], [ml, missingPlayer], [ml, missingLine], [ml, badLine],
                 [total, badOdds], [total, badSide]] {
        try expect(Ticket(gameID: "g", legs: pair, book: nil) == nil, "unsafe ticket accepted: \(pair)")
    }
}

private func checkTicketStorage() throws {
    let single = pick("KC ML", game: "g", price: 120, side: .away)
    var group = pick("Same Game Parlay", game: "g", price: nil, market: .custom, side: .undecided)
    group.sameGameTicket = Ticket(gameID: "g", legs: [ml, total], book: "Sample")
    let saved = ["one": [single, group], "two": [single]]
    let data = try JSONEncoder().encode(saved)
    let loaded = try JSONDecoder().decode([String: [WatchlistPick]].self, from: data)
    try equal(loaded, saved, "single records without ticket field and grouped records round trip by user")
    try equal(WatchlistEstimate([group, single]).countedIDs, [single.id], "group never competes with a counted single")
    let text = share([group])
    try expect(text.contains("KC ML (+120)") && text.contains("Under 48 (-110)") && text.contains("No combined quote"),
               "share includes every leg with its individual price")
    try expect(!text.contains("to win") && !text.contains("Implied chance"), "no calculated group payout")
    let now = Date(timeIntervalSince1970: 0)
    try expect(!group.hasStarted(now: now, today: "2026-12-26"), "future ticket pending kickoff")
    try expect(group.hasStarted(now: now, today: group.dateKey), "unknown time fails closed on game day")
    try expect(!single.hasStarted(now: now, today: single.dateKey), "legacy unknown-time singles unchanged")
    group.startsAt = now.addingTimeInterval(30)
    try expect(!group.hasStarted(now: now, today: group.dateKey), "verified future kickoff is active")
    try expect(group.hasStarted(now: now.addingTimeInterval(30), today: group.dateKey), "inactive at kickoff")
}

private func checkChanceText() throws {
    func text(_ legs: Int, _ price: Int) -> String {
        WatchlistEstimate((0..<legs).map { pick("P", game: "\($0)", price: price) }).chanceText
    }
    try equal(text(1, 100), "50%", "even")
    try equal(text(4, 100), "6.2%", "one decimal under 10%")
    try equal(text(12, 100), "under 0.1%", "never 0%")
    try equal(text(1, -100_000), "over 99%", "never 100%")
}

private func checkWager() throws {
    let stops = WatchlistWager.stops
    try expect(zip(stops, stops.dropFirst()).allSatisfy { $0 < $1 }, "stops must rise")
    for (index, amount) in stops.enumerated() {
        try equal(WatchlistWager.position(of: amount), index, "position of $\(amount)")
        try equal(WatchlistWager.amount(at: Double(index)), amount, "amount at \(index)")
    }
    try equal(WatchlistWager.amount(at: 3.4), 10, "rounds down mid-drag")
    try equal(WatchlistWager.amount(at: 3.6), 15, "rounds up mid-drag")
    try equal(WatchlistWager.amount(at: -5), 1, "below the track")
    try equal(WatchlistWager.amount(at: 1e30), 1_000, "past the track")
    try equal(WatchlistWager.amount(at: .nan), 1, "not a number")
    try equal(stops[WatchlistWager.position(of: 0)], 1, "stored zero")
    try equal(stops[WatchlistWager.position(of: Int.max / 2)], 1_000, "stored amount too large")
}

private func checkMoney() throws {
    try equal(WatchlistWager.money(25), "$25", "whole dollars")
    try equal(WatchlistWager.money(26.446), "$26.45", "cents")
    try equal(WatchlistWager.money(1_234.56), "$1,235", "no cents from $1,000")
}

private func checkShare() throws {
    let text = share([pick("Chiefs ML", game: "1", price: -110), pick("Bills ML", game: "2", price: -110),
                      pick("Jets ML", game: "3", price: nil), pick("Over 44", game: "2", price: -105, saved: 9)], wager: 25)
    try equal(text, """
    WagerProof Watchlist

    1. Chiefs ML (-110)
       KC @ BUF · NFL · Sun, Dec 27
    2. Bills ML (-110)
       KC @ BUF · NFL · Sun, Dec 27

    Combined odds: +264 (estimate)
    $25 to win $66.12
    Implied chance: 27%

    Also saved, not in these odds:
    • Jets ML
       KC @ BUF · NFL · Sun, Dec 27
    • Over 44 (-105)
       KC @ BUF · NFL · Sun, Dec 27

    Worked out from saved prices. Not a sportsbook quote or a prediction. Check current prices at your sportsbook.
    """, "shared text")
}

private func checkShareWithoutOdds() throws {
    let text = share([pick("Jets ML", game: "3", price: nil)])
    try expect(text.contains("Saved picks:\n• Jets ML"), "lists the pick: \(text)")
    for word in ["odds:", "to win", "Implied", "$"] {
        try expect(!text.contains(word), "no counted price, so no “\(word)”")
    }
    let one = share([pick("Chiefs ML", game: "1", price: 150)])
    try expect(one.contains("\nOdds: +150") && !one.contains("Combined"), "one pick isn’t a combination")
}

private func checkFinals() throws {
    let final = WatchlistFinal(home: 24, away: 21, partialHome: 7, partialAway: 14)
    func result(_ market: WatchlistPick.Market, _ side: WatchlistPick.Side, _ line: Double? = nil) -> WatchlistPick.Outcome {
        pick("Bet", game: "g", price: nil, market: market, side: side, line: line).outcome(final)
    }
    try equal(pick("KC ML", game: "g", price: 120, side: .away).outcome(nil), .pending, "no final")
    try equal(result(.moneyline, .away), .lost, "away moneyline")
    try equal(result(.moneyline, .home), .won, "home moneyline without price")
    try equal(result(.spread, .home, -3.5), .lost, "favorite wins but does not cover")
    try equal(result(.spread, .away, 3.5), .won, "underdog covers")
    try equal(result(.spread, .away, 3), .push, "push")
    try equal(result(.total, .over, 45), .push, "total push")
    try equal(result(.total, .under, 45.5), .won, "under")
    try equal(result(.total, .over, 45.5), .lost, "over")
    try equal(result(.custom, .home), .ungraded, "unknown market")
    try equal(result(.spread, .away), .ungraded, "missing spread")
    try equal(result(.moneyline, .undecided), .ungraded, "undecided")
    let half = pick("1st Half Over 24", game: "g", price: nil, market: .custom, side: .over, line: 24)
    var halfML = pick("1st Half KC ML", game: "g", price: 100, market: .custom, side: .away)
    try equal(halfML.outcome(final), .ungraded, "unstructured agent text")
    halfML.periodMarket = .moneyline
    try equal(halfML.outcome(final), .won, "structured period moneyline")
    try equal(half.outcome(final), .lost, "half uses partial scores")
    try equal(half.outcome(WatchlistFinal(home: 24, away: 21)), .ungraded, "no fallback to full score")
}

private func checkPropAndTicketResults() throws {
    let name = "J. Allen", market = "player_pass_yds"
    let saved = WatchlistPick(id: "prop", sport: "nfl", sportLabel: "NFL", gameKey: "g", market: .prop, side: .over,
        line: 220.5, propKey: "j. allen|player_pass_yds", title: "Allen", matchup: "KC @ BUF", away: nil, home: nil,
        price: nil, savedPrice: nil, priceAt: nil, startsAt: nil, dateKey: "2026-12-27", savedAt: Date())
    let stat = WatchlistFinal.Stat(playerID: "12", name: name, market: market, value: 221)
    let final = WatchlistFinal(home: 21, away: 24, stats: [stat])
    try equal(saved.outcome(final), .won, "actual compared to saved prop line")
    try equal(saved.outcome(WatchlistFinal(home: 21, away: 24)), .ungraded, "no player result")
    let other = WatchlistFinal.Stat(playerID: "13", name: name, market: market, value: 200)
    try equal(saved.outcome(WatchlistFinal(home: 21, away: 24, stats: [stat, other])), .ungraded, "ambiguous player")
    let voided = WatchlistFinal.Stat(playerID: "12", name: name, market: market, value: nil, voided: true)
    try equal(saved.outcome(WatchlistFinal(home: 21, away: 24, stats: [voided])), .void, "void is not a loss")
    var ticket = pick("SGP", game: "g", price: nil, market: .custom, side: .undecided)
    ticket.sameGameTicket = Ticket(gameID: "g", legs: [ml, total, prop], book: nil)
    try equal(ticket.outcome(final), .won, "all legs won")
    try equal(ticket.outcome(WatchlistFinal(home: 24, away: 21, stats: [stat])), .lost, "losing leg")
    try equal(ticket.outcome(WatchlistFinal(home: 21, away: 24, stats: [other])), .ungraded, "other player id")
}

@main
private enum WatchlistTests {
    static func main() {
        var passed = 0, failed = 0
        func test(_ name: String, _ body: () throws -> Void) {
            do { try body(); passed += 1 } catch { failed += 1; print("FAIL \(name): \(error)") }
        }
        test("game grades", checkFinals)
        test("prop and ticket grades", checkPropAndTicketResults)
        test("profit", checkProfit)
        test("combined odds", checkCombined)
        test("unpriced and same-game picks", checkSafety)
        test("same-game identity", checkTicketIdentity)
        test("same-game safety", checkTicketSafety)
        test("same-game storage and sharing", checkTicketStorage)
        test("implied chance text", checkChanceText)
        test("wager stops", checkWager)
        test("money", checkMoney)
        test("shared text", checkShare)
        test("shared text without odds", checkShareWithoutOdds)
        print("Watchlist — \(passed) passed, \(failed) failed")
        if failed > 0 { exit(1) }
    }
}
