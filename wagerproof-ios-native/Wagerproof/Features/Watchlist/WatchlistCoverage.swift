import Foundation
#if canImport(WagerproofServices)
import WagerproofServices
#endif

extension WatchlistPick {
    struct LinkTarget {
        let market: String
        let line: Double?
        let side: Side
    }

    /// Older tickets may have only the literal "Over 21.5 1H". Require a complete
    /// selection and an explicit period. A team total must never become a game total.
    var linkTarget: LinkTarget? {
        guard sameGameTicket == nil, side != .undecided else { return nil }
        let text = title.lowercased().replacingOccurrences(of: "−", with: "-")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let markers = ["1h", "h1", "1st half", "first half"]
        let marker = markers.first { text.hasPrefix($0 + " ") || text.hasSuffix(" " + $0) }
        if let marker {
            guard sport == "cfb" || sport == "nfl", market != .prop else { return nil }
            let selection = text.hasPrefix(marker + " ") ? String(text.dropFirst(marker.count + 1))
                : String(text.dropLast(marker.count + 1))
            if let periodMarket, title.hasPrefix("1st Half "),
               let name = BetslipLinksService.market(for: periodMarket.rawValue) {
                guard periodMarket == .moneyline || line != nil else { return nil }
                return LinkTarget(market: name + "_h1", line: line, side: side)
            }
            let words = selection.split(separator: " ")
            guard let last = words.last else { return nil }
            if side == .over || side == .under {
                guard words.count == 2, words[0] == side.rawValue,
                      last.range(of: #"^\d+(\.\d+)?$"#, options: .regularExpression) != nil,
                      let value = Double(last), value.isFinite, line == nil || line == value else { return nil }
                return LinkTarget(market: "totals_h1", line: value, side: side)
            }
            let team = side == .home ? home : away
            let name = words.dropLast().joined(separator: " ")
            guard !name.isEmpty, name == team?.name.lowercased() || name == team?.abbr.lowercased() else { return nil }
            if (last == "ml" || last == "moneyline") && line == nil {
                return LinkTarget(market: "h2h_h1", line: nil, side: side)
            }
            guard last.first == "+" || last.first == "-", let value = Double(last), value.isFinite,
                  line == nil || line == value else { return nil }
            return LinkTarget(market: "spreads_h1", line: value, side: side)
        }
        guard !BetslipLinksService.hides(market: market.rawValue, title: title),
              text.range(of: #"\b(1st half|h1|f5|1st 5)\b"#, options: .regularExpression) == nil else { return nil }
        if market == .prop, let parts = propKey?.split(separator: "|", maxSplits: 1), parts.count == 2 {
            return LinkTarget(market: String(parts[1]), line: line, side: side)
        }
        guard let name = BetslipLinksService.market(for: market.rawValue) else { return nil }
        return LinkTarget(market: name, line: line, side: side)
    }
}

/// One snapshot drives the picker, the badges and the actual outgoing URL.
/// Each offer keeps the saved selection separate from the book's current line and price.
struct WatchlistCoverage {
    enum Issue: String {
        case unsupported = "Link unavailable"
        case missing = "No link at this book"
        case failed = "Couldn’t check link"
        case incompatible = "Can’t combine at this book"
    }

    struct Offer {
        let book: BetslipBook
        let included: [WatchlistPick]
        let omitted: [WatchlistPick]
        let issues: [String: Issue]
        let lineChanges: [String: String]
        private let quotes: [String: BetslipLinkRow]

        /// Only presentation copies get the book's price. Saved picks retain
        /// their original identity, selection and grading threshold.
        func priced(_ pick: WatchlistPick) -> WatchlistPick {
            guard let row = quotes[pick.id], let price = WatchlistPick.valid(row.price) else { return pick }
            var copy = pick
            copy.price = price
            copy.priceAt = row.updatedAt
            return copy
        }

        /// A missing deep link alone says nothing about whether odds are posted.
        /// A usable link can also arrive without a live price, in which case
        /// the estimate keeps the saved odds until the book supplies a quote.
        func pricePending(for pick: WatchlistPick) -> Bool {
            guard pick.sameGameTicket == nil, pick.side != .undecided else { return false }
            if let quote = quotes[pick.id] { return WatchlistPick.valid(quote.price) == nil }
            return pick.price == nil
        }

        var priceSource: String {
            let count = rows.filter { WatchlistPick.valid($0.price) != nil }.count
            if count == 0 { return "saved prices" }
            return count == total ? "\(book.title) prices" : "\(book.title) prices where available, otherwise saved prices"
        }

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
                guard let target = pick.linkTarget else {
                    issues[pick.id] = .unsupported
                    continue
                }
                if failed.contains(pick.gameKey) {
                    issues[pick.id] = .failed
                    continue
                }
                let prop = pick.propKey?.split(separator: "|", maxSplits: 1)
                let candidates = BetslipLinksService.match(
                    rows: (links[pick.gameKey] ?? []).filter { $0.bookmakerKey == book.rawValue },
                    market: pick.market == .prop ? "prop" : target.market, selection: target.side.rawValue,
                    player: prop?.first.map(String.init), propMarket: prop?.last.map(String.init)
                )
                // The feed has one main line per book, period, market, player and
                // side. Prefer an exact line if present. Never guess among alternates.
                let usable = candidates.filter { row in
                    guard let url = BetslipLinksService.url(book: book.rawValue, legs: [row]) else { return false }
                    return url.scheme == "https" && url.host != nil
                }
                let exact = usable.first { target.line == $0.point }
                let current = usable.count == 1 && target.line != nil && usable.first?.point?.isFinite == true
                    ? usable.first : nil
                guard let row = exact ?? current else {
                    issues[pick.id] = .missing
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
            quotes = Dictionary(uniqueKeysWithValues: matches.map { ($0.0.id, $0.1) })
            lineChanges = Dictionary(uniqueKeysWithValues: matches.compactMap { pick, row -> (String, String)? in
                guard let point = row.point, point != pick.linkTarget?.line else { return nil }
                let sign = point > 0 && row.market.hasPrefix("spreads") ? "+" : ""
                return (pick.id, sign + point.formatted(.number.precision(.fractionLength(0...3))))
            })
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
