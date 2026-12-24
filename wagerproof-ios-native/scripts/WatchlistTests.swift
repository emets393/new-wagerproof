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

@main
private enum WatchlistTests {
    static func main() {
        var passed = 0, failed = 0
        func test(_ name: String, _ body: () throws -> Void) {
            do { try body(); passed += 1 } catch { failed += 1; print("FAIL \(name): \(error)") }
        }
        test("profit", checkProfit)
        test("combined odds", checkCombined)
        test("unpriced and same-game picks", checkSafety)
        test("implied chance text", checkChanceText)
        test("wager stops", checkWager)
        test("money", checkMoney)
        test("shared text", checkShare)
        test("shared text without odds", checkShareWithoutOdds)
        print("Watchlist — \(passed) passed, \(failed) failed")
        if failed > 0 { exit(1) }
    }
}
