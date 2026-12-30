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

private func close(_ got: Double?, _ want: Double, _ what: String) throws {
    guard let got else { throw Failure(description: "No value for " + what) }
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
    try equal(estimate.count, 2, "total and moneyline can be selected together")
    try equal(estimate.american, nil, "same-game prices are never multiplied")
    try equal(estimate.profit(wager: 10), nil, "no invented payout")
    try equal(estimate.impliedChance, nil, "no invented probability")
    let text = share(sameGame)
    try expect(text.contains("2. Home") && !text.contains("to win") && !text.contains("Implied chance"), "share both legs without pricing")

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
                      pick("Jets ML", game: "3", price: nil), pick("Bills +2", game: "2", price: -105, market: .spread, line: 2, saved: 9)], wager: 25)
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
    • Bills +2 (-105)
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

private func checkSameGameMarkets() throws {
    func nba(_ title: String, _ market: WatchlistPick.Market, _ side: WatchlistPick.Side,
             _ line: Double?, _ prop: String? = nil, price: Int? = -110) -> WatchlistPick {
        WatchlistPick(id: title, sport: "nba", sportLabel: "NBA", gameKey: "nba|123",
            market: market, side: side, line: line, propKey: prop, title: title, matchup: "GSW @ HOU",
            away: .init(name: "Golden State Warriors", abbr: "GSW"), home: .init(name: "Houston Rockets", abbr: "HOU"),
            price: price, savedPrice: price, priceAt: nil, startsAt: nil, dateKey: "2027-01-01", savedAt: Date())
    }
    let assists = nba("Smith Under 4.5 assists", .prop, .under, 4.5, "smith|player_assists")
    let half = nba("1st Half Rockets -2.5", .custom, .home, -2.5, price: nil)
    let saves = [assists, half]
    let rows = try JSONDecoder().decode([BetslipLinkRow].self, from: Data("""
    [{"bookmaker_key":"draftkings","market":"player_assists","player":"Smith","selection":"under","point":4.5,"price":-110,"sid":"assist","link":"https://example.org/a"},
     {"bookmaker_key":"draftkings","market":"spreads_h1","selection":"home","point":-3.5,"price":-115,"sid":"half","link":"https://example.org/b"},
     {"bookmaker_key":"draftkings","market":"spreads","selection":"home","point":-2.5,"price":-102,"sid":"full","link":"https://example.org/c"},
     {"bookmaker_key":"fanduel","market":"player_assists","player":"Smith","selection":"under","point":4.5,"price":-120,"sid":"fd","link":"https://example.org/d?marketId=99"}]
    """.utf8))
    let coverage = WatchlistCoverage(picks: saves, links: [half.gameKey: rows], failed: [], chosen: nil, preferred: .fanduel)
    try equal(coverage.selected.url?.query, "outcomes=assist,half", "both same-game legs, correct period")
    try equal(coverage.selected.lineChanges[half.id], "-3.5", "live half spread")
    try expect(coverage.offers.first { $0.book == .fanduel }?.partial == true, "other book cannot silently drop a leg")
    var unselected = saves
    WatchlistPick.select(half, counted: false, in: &unselected)
    let reduced = WatchlistCoverage(picks: unselected, links: [half.gameKey: rows], failed: [], chosen: .draftkings, preferred: .draftkings)
    try equal(reduced.selected.count, 1, "unchecked half stays off the slip")
    try equal(reduced.selected.priced(half).price, -115, "the unchecked leg retains its live quote")
    var priced = saves.map(coverage.selected.priced)
    try equal(priced[1].price, -115, "live price makes previously unpriced half selectable")
    try equal(WatchlistEstimate(priced).count, 2, "keep prop and first half")
    try expect(half.price == nil && half.line == -2.5, "saved pick unchanged")
    let full = nba("HOU ML", .moneyline, .home, nil)
    let opposite = nba("Smith Over 4.5 assists", .prop, .over, 4.5, "smith|player_assists")
    let points = nba("Smith Under points", .prop, .under, 18.5, "smith|player_points")
    let other = nba("Jones Under assists", .prop, .under, 4.5, "jones|player_assists")
    priced += [full, opposite, points, other]
    try equal(WatchlistEstimate(priced).count, 5, "different players, stats and periods can coexist")
    WatchlistPick.select(opposite, counted: true, in: &priced)
    try equal(WatchlistEstimate(priced).countedIDs, [opposite.id, half.id, full.id, points.id, other.id], "swap only that player's assists")
    WatchlistPick.select(opposite, counted: false, in: &priced)
    try equal(WatchlistEstimate(priced).countedIDs, [half.id, full.id, points.id, other.id], "no implicit alternate or lost markets")
    let mixed = priced + [pick("Elsewhere", game: "other", price: 150)]
    try equal(WatchlistEstimate(mixed).american, nil, "mixed slip still requires a joint quote")
    let spread = nba("HOU -3", .spread, .home, -3)
    try equal(WatchlistEstimate([full, spread]).countedIDs, [spread.id], "avoid overlapping result bets")
    try equal(WatchlistEstimate([assists, nba("Under 3.5", .prop, .under, 3.5, "smith|player_assists")]).count, 1, "one alternate per player stat")
}

private func checkCoverage() throws {
    func link(_ book: BetslipBook, _ id: String, point: Double? = nil, market: String = "h2h",
              selection: String = "home", player: String = "", valid: Bool = true, price: Int? = nil) throws -> BetslipLinkRow {
        var data: [String: Any] = ["bookmaker_key": book.rawValue, "selection": selection, "market": market,
                                  "player": player, "link": "https://example.org/?marketId=1&selectionId=\(id)", "sid": valid ? id : ""]
        if let point { data["point"] = point }
        if let price { data["price"] = price }
        return try JSONDecoder().decode(BetslipLinkRow.self, from: JSONSerialization.data(withJSONObject: data))
    }
    let full = (1...4).map { pick("ML \($0)", game: "g\($0)", price: -110) }
    let half = pick("Over 21.5 1H", game: "g5", price: -110, market: .custom, side: .over)
    let picks = full + [half]
    var links: [String: [BetslipLinkRow]] = [:]
    for (i, saved) in full.enumerated() {
        links[saved.gameKey] = try [link(.draftkings, "dk\(i)"), link(.fanduel, "fd\(i)")]
        if i != 3 { links[saved.gameKey]?.append(try link(.williamhill_us, "cz\(i)")) }
    }
    links["g5"] = [try link(.draftkings, "wrong", point: 21.5, market: "totals", selection: "over")]
    func coverage(_ chosen: BetslipBook? = nil, _ failed: Set<String> = []) -> WatchlistCoverage {
        WatchlistCoverage(picks: picks, links: links, failed: failed, chosen: chosen, preferred: .williamhill_us)
    }
    let offer = coverage().selected
    try equal(offer.book, .draftkings, "choose greatest coverage before preference")
    try equal(offer.count, 4, "four available")
    try equal(offer.total, 5, "all five counted")
    try equal(offer.omitted, [half], "first half stays out of full game")
    try equal(offer.issues[half.id], .missing, "first half links are separate")
    try expect(!offer.pricePending(for: half), "a missing link is not a missing price")
    try expect(offer.pricePending(for: full[0]), "link without live odds shows saved-price fallback")
    try expect(offer.pricePending(for: pick("No price", game: "empty", price: nil)), "unpriced pick shows info")
    try expect(!offer.pricePending(for: pick("Undecided", game: "g", price: nil, side: .undecided)),
               "unselected side has a different explanation")
    let period = try link(.draftkings, "period", point: 21.5, market: "totals_h1", selection: "over")
    let changed = try link(.fanduel, "moved", point: 22.5, market: "totals_h1", selection: "over", price: -114)
    links["g5"]?.append(contentsOf: [period, changed])
    try equal(coverage().selected.rows.last?.sid, "period", "recover exact legacy first half")
    let fd = coverage(.fanduel).selected
    try equal(fd.count, 5, "keep the moved first half in the parlay")
    try equal(fd.lineChanges[half.id], "22.5", "show the new threshold")
    try expect(fd.url?.query?.contains("selectionIds=fd0,fd1,fd2,fd3,moved") == true, "outgoing FanDuel parlay includes moved outcome")
    try equal(coverage(.draftkings).selected.lineChanges[half.id], nil, "line display follows the book")
    try expect(!fd.pricePending(for: half), "the current quote clears pending status")
    try equal(fd.priced(half).price, -114, "use sportsbook odds")
    try equal(half.price, -110, "preserve stored odds")
    let priced = picks.map(fd.priced)
    let estimate = WatchlistEstimate(priced)
    try close(estimate.decimal, pow(1 + 100.0 / 110, 4) * (1 + 100.0 / 114), "combined estimate uses new odds")
    let shared = WatchlistShare.text(priced, estimate: estimate, wager: 10, price: price,
                                     lineChanges: fd.lineChanges, priceSource: fd.priceSource) { _ in "Today" }
    try expect(shared.contains("Over 21.5 1H → now 22.5 (-114)"), "share uses updated threshold")
    try equal(pick("KC Over 21.5 1H", game: "g5", price: -110, market: .custom, side: .over).linkTarget?.market,
              nil, "team total must not become game total")
    try equal(pick("Under 21.5 1H", game: "g5", price: -110, market: .custom, side: .over).linkTarget?.market,
              nil, "contradictory side")
    try equal(pick("1st Half Over 22.5", game: "g5", price: -110, market: .custom, side: .over, line: 21.5).linkTarget?.market,
              nil, "contradictory line")
    links["g5"] = [try link(.draftkings, "full", point: 21.5, market: "totals", selection: "over")]
    try equal(offer.url?.query, "outcomes=dk0,dk1,dk2,dk3", "only listed legs go into URL")
    try equal(coverage(.williamhill_us).selected.count, 3, "explicit book respected")
    try equal(coverage(.fanduel).selected.book, .fanduel, "switch book")
    try equal(coverage().offers.map(\.count), [4, 4, 3, 0], "counts for every book")
    try equal(coverage(nil, ["g1"]).selected.issues[full[0].id], .failed, "failed request distinct from missing")
    let zero = WatchlistCoverage(picks: [half], links: links, failed: [], chosen: nil, preferred: .draftkings).selected
    try equal(zero.url, nil, "no link at zero")
    try equal(zero.total, 1, "unsupported still counted")
    let total = pick("Over 21.5", game: "g5", price: -110, market: .total, side: .over, line: 21.5)
    func single() -> WatchlistCoverage.Offer {
        .init(book: .draftkings, picks: [total], links: links, failed: [])
    }
    try equal(single().count, 1, "exact line")
    links["g5"] = [try link(.draftkings, "moved", point: 22.5, market: "totals", selection: "over")]
    try equal(single().rows.first?.sid, "moved", "use new total")
    links["g5"]?.append(try link(.draftkings, "alternate", point: 23.5, market: "totals", selection: "over"))
    try equal(single().count, 0, "do not guess among alternate lines")
    links["g5"]?.append(try link(.draftkings, "exact", point: 21.5, market: "totals", selection: "over"))
    try equal(single().rows.first?.sid, "exact", "prefer exact match when available")
    links["g5"] = [try link(.draftkings, "under", point: 22.5, market: "totals", selection: "under")]
    try equal(single().count, 0, "do not change direction")
    links["g5"] = [try link(.draftkings, "empty", market: "totals", selection: "over")]
    try equal(single().count, 0, "never substitute a missing threshold")
    let spread = pick("BUF +3", game: "g5", price: -110, market: .spread, side: .home, line: 3)
    links["g5"] = [try link(.draftkings, "spread", point: 2.5, market: "spreads")]
    let spreadOffer = WatchlistCoverage.Offer(book: .draftkings, picks: [spread], links: links, failed: [])
    try equal(spreadOffer.lineChanges[spread.id], "+2.5", "retain the sign on positive spreads")
    links["g5"] = [try link(.draftkings, "bad", point: 21.5, market: "totals", selection: "over", valid: false)]
    try equal(single().url, nil, "missing id")
    let all = WatchlistCoverage(picks: full, links: links, failed: [], chosen: nil, preferred: .fanduel).selected
    try expect(!all.partial && all.count == 4 && all.url != nil, "complete slip")
    try equal(WatchlistEstimate(picks).count, 5, "estimate unchanged")
    let player = WatchlistPick(id: "prop", sport: "nba", sportLabel: "NBA", gameKey: "pg", market: .prop,
        side: .under, line: 3.5, propKey: "marcus smart|player_assists", title: "Smart Under 3.5 assists",
        matchup: "", away: nil, home: nil, price: -105, savedPrice: -105, priceAt: nil,
        startsAt: nil, dateKey: "2026-12-30", savedAt: Date())
    links["pg"] = [try link(.draftkings, "ast", point: 3.5, market: "player_assists", selection: "under", player: "Marcus Smart")]
    let partial = WatchlistCoverage.Offer(book: .draftkings, picks: [player, half], links: links, failed: [])
    try equal(partial.rows.first?.sid, "ast", "player market matches")
    try equal(partial.url?.absoluteString, partial.rows.first?.link, "one remaining leg uses single URL")
    try expect(partial.partial, "one of two still requires review")
    links["pg"] = [try link(.draftkings, "other", point: 4.5, market: "player_assists", selection: "under", player: "Other"),
                   try link(.draftkings, "ast2", point: 4.5, market: "player_assists", selection: "under", player: "Marcus Smart")]
    let propOffer = WatchlistCoverage.Offer(book: .draftkings, picks: [player], links: links, failed: [])
    try equal(propOffer.rows.first?.sid, "ast2", "moved player prop stays on the same player")
    try equal(propOffer.lineChanges[player.id], "4.5", "prop shows updated line")
    let malformed = try JSONDecoder().decode(BetslipLinkRow.self, from: Data(#"{"bookmaker_key":"fanduel","market":"h2h","selection":"home","sid":"broken","link":"https://example.org/"}"#.utf8))
    links["g1"] = [malformed]
    let combo = WatchlistCoverage.Offer(book: .fanduel, picks: full, links: links, failed: [])
    try equal(combo.issues[full[0].id], .incompatible, "missing FanDuel market ID")
    try equal(combo.count, 3, "other legs remain available")
    try expect(combo.url != nil && combo.url?.absoluteString.contains("broken") == false, "invalid leg absent")
}

@main
private enum WatchlistTests {
    static func main() {
        var passed = 0, failed = 0
        func test(_ name: String, _ body: () throws -> Void) {
            do { try body(); passed += 1 } catch { failed += 1; print("FAIL \(name): \(error)") }
        }
        test("sportsbook coverage", checkCoverage)
        test("game grades", checkFinals)
        test("prop and ticket grades", checkPropAndTicketResults)
        test("profit", checkProfit)
        test("combined odds", checkCombined)
        test("unpriced and same-game picks", checkSafety)
        test("same-game markets and NBA halves", checkSameGameMarkets)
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
