import Foundation
#if canImport(WagerproofServices)
import WagerproofServices
#endif

/// One snapshot drives the picker, the badges and the actual outgoing URL.
/// Only the user's counted picks participate. A book never changes the estimate.
struct WatchlistCoverage {
    enum Issue: String {
        case unsupported = "Link unavailable"
        case moved = "Line changed"
        case missing = "No link at this book"
        case failed = "Couldn’t check link"
        case incompatible = "Can’t combine at this book"
    }

    struct Offer {
        let book: BetslipBook
        let included: [WatchlistPick]
        let omitted: [WatchlistPick]
        let issues: [String: Issue]
        let rows: [BetslipLinkRow]
        let url: URL?

        var count: Int { included.count }
        var total: Int { included.count + omitted.count }
        var partial: Bool { count > 0 && count < total }

        init(book: BetslipBook, picks: [WatchlistPick], links: [String: [BetslipLinkRow]], failed: Set<String>) {
            self.book = book
            var matches: [(WatchlistPick, BetslipLinkRow)] = []
            var issues: [String: Issue] = [:]
            for pick in picks {
                guard !BetslipLinksService.hides(market: pick.market.rawValue, title: pick.title),
                      pick.sameGameTicket == nil, pick.side != .undecided else {
                    issues[pick.id] = .unsupported
                    continue
                }
                if failed.contains(pick.gameKey) {
                    issues[pick.id] = .failed
                    continue
                }
                let prop = pick.propKey?.split(separator: "|", maxSplits: 1)
                let market = pick.market == .prop ? "prop" : BetslipLinksService.market(for: pick.market.rawValue)
                guard let market, market != "prop" || prop?.count == 2 else {
                    issues[pick.id] = .unsupported
                    continue
                }
                let candidates = BetslipLinksService.match(
                    rows: (links[pick.gameKey] ?? []).filter { $0.bookmakerKey == book.rawValue },
                    market: market, selection: pick.side.rawValue,
                    player: prop?.first.map(String.init), propMarket: prop?.last.map(String.init)
                )
                // The feed may replace a saved line with a new main line. Never
                // silently send a different spread, total or player threshold.
                let exact = candidates.filter { pick.line == $0.point }
                guard let row = exact.first(where: { row in
                    guard let url = BetslipLinksService.url(book: book.rawValue, legs: [row]) else { return false }
                    return url.scheme == "https" && url.host != nil
                }) else {
                    issues[pick.id] = !candidates.isEmpty && exact.isEmpty ? .moved : .missing
                    continue
                }
                matches.append((pick, row))
            }
            // A single-leg URL can lack the identifiers needed for a parlay.
            // Never choose an arbitrary single when none can be combined.
            if matches.count > 1 {
                matches.removeAll { pick, row in
                    guard !BetslipLinksService.canCombine(row) else { return false }
                    issues[pick.id] = .incompatible
                    return true
                }
            }
            let url = BetslipLinksService.url(book: book.rawValue, legs: matches.map { $0.1 })
            if url == nil {
                for (pick, _) in matches { issues[pick.id] = .incompatible }
                matches.removeAll()
            }
            self.url = url
            self.issues = issues
            included = matches.map { $0.0 }
            rows = matches.map { $0.1 }
            omitted = picks.filter { issues[$0.id] != nil }
        }
    }

    let offers: [Offer]
    let selected: Offer

    init(picks: [WatchlistPick], links: [String: [BetslipLinkRow]], failed: Set<String>,
         chosen: BetslipBook?, preferred: BetslipBook) {
        let all = BetslipBook.allCases.map { Offer(book: $0, picks: picks, links: links, failed: failed) }
        offers = all
        let best = all.map(\.count).max() ?? 0
        selected = all.first { $0.book == chosen && $0.count > 0 }
            ?? all.first { $0.book == preferred && $0.count == best }
            ?? all.first { $0.count == best } ?? all[0]
    }
}
