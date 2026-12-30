import SwiftUI
import UIKit
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

extension View {
    /// The tab shell owns the sheet, so any bookmark opens the same one and the
    /// page underneath keeps its place.
    func watchlistSheet(auth: AuthStore, feed: HomeFeedStore, games: GamesStore) -> some View {
        modifier(WatchlistPresenter(auth: auth, feed: feed, games: games))
    }
}

private struct WatchlistPresenter: ViewModifier {
    let auth: AuthStore
    let feed: HomeFeedStore
    let games: GamesStore

    func body(content: Content) -> some View {
        @Bindable var store = WatchlistStore.shared
        content
            .sheet(isPresented: $store.isPresented) {
                WatchlistSheet(user: WatchlistStore.user(auth), feed: feed, games: games)
            }
            .onChange(of: WatchlistStore.user(auth)) { _, _ in store.isPresented = false }
    }
}

struct WatchlistSheet: View {
    let user: String
    let feed: HomeFeedStore
    let games: GamesStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("watchlist.wager") private var storedWager = 10
    @State private var finals: [String: WatchlistFinal] = [:]
    @State private var copied = 0
    @State private var propRoute: PlayerPropRoute?
    @State private var linkRows: [String: [BetslipLinkRow]] = [:]
    @State private var chosenBook: BetslipBook?
    @State private var booksOpen = false
    #if DEBUG
    @State private var handoff: WatchlistBookHandoffSheet.Source?
    #endif

    private var store: WatchlistStore { .shared }
    /// Always one of the slider's stops, whatever is stored.
    private var wager: Int { WatchlistWager.stops[WatchlistWager.position(of: storedWager)] }
    /// The brand green is too light to read on a light background.
    private var oddsColor: Color { colorScheme == .dark ? .appPrimary : .appPrimaryStrong }

    var body: some View {
        // Moves twice a minute so a game leaves the total when it starts.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            page(now: context.date)
        }
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.success, trigger: copied)
        .task(id: feed.revision) { store.sync(feed: feed, games: games, for: user) }
        .task(id: store.picks(for: user).map(\.gameKey).joined(separator: ",")) {
            await loadBetslipLinks()
        }
        #if DEBUG
        .sheet(item: $handoff) { WatchlistBookHandoffSheet(source: $0, sample: .bundled) }
        #endif
    }

    private func page(now: Date) -> some View {
        let today = HomeFeedFormat.dateKey(now)
        let saved = store.picks(for: user)
        let upcoming = grouped(saved.filter { !$0.hasStarted(now: now, today: today) })
        let started = saved.filter { $0.hasStarted(now: now, today: today) }
        let estimate = WatchlistEstimate(upcoming)
        return NavigationStack {
            Group {
                if saved.isEmpty {
                    ContentUnavailableView("No saved picks", systemImage: "bookmark",
                                           description: Text("Swipe left on any pick to save it here."))
                } else {
                    list(upcoming: upcoming, started: started, estimate: estimate, now: now)
                }
            }
            .background(Color.appSurface.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { undoRow }
            .task(id: started.map(\.id)) { await refreshResults(started) }
            .navigationDestination(item: $propRoute) { RoutedPlayerProp(route: $0) }
            .navigationTitle("Watchlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !saved.isEmpty {
                        Menu {
                            Button("Copy list", systemImage: "doc.on.doc") { copy(upcoming, estimate) }
                                .disabled(upcoming.isEmpty)
                            Button("Remove all", systemImage: "trash", role: .destructive) { remove(saved) }
                        } label: { Image(systemName: "ellipsis") }
                        .accessibilityLabel("Watchlist options")
                    }
                }
                if !upcoming.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: shareText(upcoming, estimate), subject: Text("WagerProof Watchlist"),
                                  preview: SharePreview("WagerProof Watchlist", image: Image("WagerproofLogo"))) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share Watchlist")
                        .accessibilityIdentifier("watchlist.share")
                    }
                }
                #if DEBUG
                // Works with an empty Watchlist, and never reads or changes it.
                if WatchlistBookSample.bundled?.offersLinkTest(now: now) == true {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Preview two games at a sportsbook", systemImage: "hammer") { handoff = .linkTest }
                            .accessibilityIdentifier("watchlist.linkTest")
                    }
                }
                #endif
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    /// Picks from one game sit together, in the order the games were first saved.
    private func grouped(_ picks: [WatchlistPick]) -> [WatchlistPick] {
        var order: [String] = []
        for pick in picks where !order.contains(pick.gameKey) { order.append(pick.gameKey) }
        return order.flatMap { key in picks.filter { $0.gameKey == key } }
    }

    // MARK: - List

    private func removeAction(_ pick: WatchlistPick) -> some View {
        Button("Remove", systemImage: "bookmark.slash", role: .destructive) { remove([pick]) }
    }

    private func list(upcoming: [WatchlistPick], started: [WatchlistPick], estimate: WatchlistEstimate, now: Date) -> some View {
        let crowded = Dictionary(grouping: upcoming.filter(\.canCount), by: \.gameKey).contains { $0.value.count > 1 }
        return List {
            if upcoming.contains(where: { $0.sameGameTicket == nil }) {
                Section {
                    totals(estimate, picks: upcoming, now: now)
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                        .listRowBackground(Color.appSurfaceElevated)
                }
            }
            if !upcoming.isEmpty {
                Section {
                    ForEach(upcoming) { pick in
                        row(pick, estimate: estimate, picks: upcoming, now: now)
                            .swipeActions(edge: .leading) { removeAction(pick) }
                            .swipeActions(edge: .trailing) { removeAction(pick) }
                    }
                } header: {
                    Text("Upcoming").textCase(nil)
                } footer: {
                    if crowded {
                        Text("One pick per game counts. Combining picks from the same game needs a sportsbook’s own quote.")
                    }
                }
            }
            if !started.isEmpty {
                Section {
                    ForEach(started) { pick in
                        startedRow(pick, now: now)
                            .swipeActions(edge: .leading) { removeAction(pick) }
                            .swipeActions(edge: .trailing) { removeAction(pick) }
                    }
                } header: {
                    HStack {
                        Text(started.contains { $0.sameGameTicket != nil && $0.startsAt == nil && $0.dateKey == HomeFeedFormat.dateKey(now) }
                             ? "Started or time unknown" : "Started or finished")
                        Spacer()
                        Button("Clear") { remove(started) }.font(.footnote.weight(.semibold))
                    }
                    .textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(16)
        .scrollContentBackground(.hidden)
        .animation(reduceMotion ? nil : .snappy, value: upcoming.map(\.id))
    }

    @ViewBuilder private func row(_ pick: WatchlistPick, estimate: WatchlistEstimate, picks: [WatchlistPick], now: Date) -> some View {
        let isCounted = estimate.countedIDs.contains(pick.id)
        let rival = isCounted ? nil : picks.first { $0.gameKey == pick.gameKey && estimate.countedIDs.contains($0.id) }
        if let ticket = pick.sameGameTicket {
            ticketDetails(ticket, pick: pick, now: now)
                .listRowBackground(Color.appSurfaceElevated)
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Remove from Watchlist") { remove([pick]) }
                .accessibilityIdentifier("watchlist.pick.\(pick.id)")
        } else if let route = PlayerPropRoute(pick) {
            HStack(spacing: 8) {
                Button { store.setCounted(pick, !isCounted, for: user) } label: {
                    Image(systemName: isCounted ? "checkmark.circle.fill" : pick.canCount ? "circle" : "circle.dashed")
                        .font(.title3).foregroundStyle(isCounted ? Color.appPrimary : Color.appTextMuted)
                        .frame(width: 40, height: 44)
                }
                .disabled(!pick.canCount)
                .accessibilityLabel(isCounted ? "Exclude from estimate" : "Count in estimate")
                Button { propRoute = route } label: {
                    details(pick, now: now, note: note(pick, rival: rival)).contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.appSurfaceElevated)
            .sensoryFeedback(.selection, trigger: isCounted)
            .accessibilityAction(named: "Remove from Watchlist") { remove([pick]) }
            .accessibilityIdentifier("watchlist.pick.\(pick.id)")
        } else {
            gameRow(pick, isCounted: isCounted, rival: rival, now: now)
        }
    }

    private func gameRow(_ pick: WatchlistPick, isCounted: Bool, rival: WatchlistPick?, now: Date) -> some View {
        Button { store.setCounted(pick, !isCounted, for: user) } label: {
            HStack(spacing: 12) {
                Image(systemName: isCounted ? "checkmark.circle.fill" : pick.canCount ? "circle" : "circle.dashed")
                    .font(.title3)
                    .foregroundStyle(isCounted ? Color.appPrimary : Color.appTextMuted)
                    .contentTransition(.symbolEffect(.replace))
                details(pick, now: now, note: note(pick, rival: rival))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!pick.canCount)
        .listRowBackground(Color.appSurfaceElevated)
        .sensoryFeedback(.selection, trigger: isCounted)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCounted ? .isSelected : [])
        .accessibilityHint(!pick.canCount ? "" : isCounted ? "Leaves this pick out of the estimate" : "Counts this pick in the estimate")
        .accessibilityAction(named: "Remove from Watchlist") { remove([pick]) }
        .accessibilityIdentifier("watchlist.pick.\(pick.id)")
    }

    /// Recheck only unsettled games while the sheet is open. Results may arrive
    /// after the game ends, and player stats can lag the final score.
    private func refreshResults(_ started: [WatchlistPick]) async {
        var remaining = started
        while !remaining.isEmpty && !Task.isCancelled {
            for (sport, picks) in Dictionary(grouping: remaining, by: \.sport) {
                let ids = Array(Set(picks.compactMap { BetslipLinksService.gameId(fromGameKey: $0.gameKey)?.gameId }))
                let props = Set(picks.filter(\.needsPlayerStats).compactMap { BetslipLinksService.gameId(fromGameKey: $0.gameKey)?.gameId })
                for batch in stride(from: 0, to: ids.count, by: 40) {
                    guard !Task.isCancelled else { return }
                    let keys = Set(ids.dropFirst(batch).prefix(40))
                    guard let results = try? await WatchlistResultsService.finals(sport: sport, ids: keys, includingStats: props),
                          !Task.isCancelled else { continue }
                    for (id, final) in results {
                        let key = "\(sport)|\(id)"
                        if finals[key]?.stats.isEmpty != false || !final.stats.isEmpty { finals[key] = final }
                    }
                }
            }
            remaining = remaining.filter { pick in
                let outcome = pick.outcome(finals[pick.gameKey])
                return outcome == .pending || (outcome == .ungraded && pick.needsPlayerStats)
            }
            if !remaining.isEmpty { try? await Task.sleep(for: .seconds(120)) }
        }
    }

    private func startedRow(_ pick: WatchlistPick, now: Date) -> some View {
        let outcome = pick.outcome(finals[pick.gameKey])
        return Group {
            if let ticket = pick.sameGameTicket {
                ticketDetails(ticket, pick: pick, now: now, outcome: outcome)
            } else if let route = PlayerPropRoute(pick) {
                Button { propRoute = route } label: {
                    details(pick, now: now, note: nil, outcome: outcome)
                }.buttonStyle(.plain)
            } else {
                details(pick, now: now, note: nil, outcome: outcome)
            }
        }
        .listRowBackground(Color.appSurfaceElevated)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Remove from Watchlist") { remove([pick]) }
    }

    private func resultBadge(_ outcome: WatchlistPick.Outcome) -> some View {
        let color: Color = switch outcome {
        case .won: oddsColor
        case .lost: .appLoss
        default: .appTextSecondary
        }
        return Text(outcome.rawValue)
            .font(.caption.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }

    private func ticketDetails(_ ticket: WatchlistPick.SameGameTicket, pick: WatchlistPick, now: Date, outcome: WatchlistPick.Outcome? = nil) -> some View {
        let time = pick.startsAt.map { HomeFeedFormat.timeLabel($0, now: now) }
            ?? HomeFeedFormat.dayLabel(pick.dateKey, now: now) + " · Time TBD"
        let source = ticket.book.map { " at \($0)" } ?? ""
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                WatchlistTeamPair(pick: pick)
                VStack(alignment: .leading, spacing: 3) {
                    Text(pick.title).font(.callout.weight(.semibold))
                    Text("\(pick.matchup) · \(pick.sportLabel) · \(time)")
                        .font(.caption).foregroundStyle(Color.appTextSecondary)
                }
            }
            if let outcome { resultBadge(outcome) }
            ForEach(ticket.legs.indices, id: \.self) { index in
                let leg = ticket.legs[index]
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(leg.title).frame(maxWidth: .infinity, alignment: .leading)
                    Text(HomeFeedFormat.price(leg.odds)).monospacedDigit().fixedSize()
                }.font(.subheadline)
            }
            if outcome == nil {
                Text("Saved leg prices\(source). No combined quote, so this ticket stays out of the estimate.")
                    .font(.caption).foregroundStyle(Color.appTextSecondary)
            }
        }
        .foregroundStyle(Color.appTextPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
    }

    private func note(_ pick: WatchlistPick, rival: WatchlistPick?) -> String? {
        if pick.side == .undecided { return "No side picked, so it isn’t counted" }
        if pick.price == nil { return "No price yet, so it isn’t counted" }
        if let rival { return "Same game as \(rival.title). Tap the circle to swap" }
        if let old = pick.savedPrice, old != pick.price { return "Was \(HomeFeedFormat.price(old)) when saved" }
        return nil
    }

    private func details(_ pick: WatchlistPick, now: Date, note: String?, outcome: WatchlistPick.Outcome? = nil) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        let time = pick.startsAt.map { HomeFeedFormat.timeLabel($0, now: now) } ?? HomeFeedFormat.dayLabel(pick.dateKey, now: now)
        return layout {
            WatchlistTeamPair(pick: pick)
            VStack(alignment: .leading, spacing: 3) {
                Text(pick.title).font(.callout.weight(.semibold)).foregroundStyle(Color.appTextPrimary)
                Text([pick.matchup, pick.sportLabel, time].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Color.appTextSecondary)
                if let note { Text(note).font(.caption).foregroundStyle(Color.appAccentAmber) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                if let outcome { resultBadge(outcome) }
                if pick.price != nil || outcome == nil {
                    Text(pick.price.map(HomeFeedFormat.price) ?? "—")
                        .font(outcome == nil ? .callout.weight(.medium) : .caption)
                        .monospacedDigit().foregroundStyle(outcome == nil ? Color.appTextPrimary : .appTextSecondary).fixedSize()
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Sportsbook

    /// System browser / universal link only. A failed betslip URL falls back to the event page.
    private func openBetslip(_ url: URL, fallback: String?) {
        UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { opened in
            if opened { return }
            UIApplication.shared.open(url) { browserOpened in
                guard !browserOpened, let fallback, let event = URL(string: fallback), !fallback.contains("{") else { return }
                UIApplication.shared.open(event)
            }
        }
    }

    private func loadBetslipLinks() async {
        var next: [String: [BetslipLinkRow]] = [:]
        let now = Date(), today = HomeFeedFormat.dateKey(now)
        let upcoming = store.picks(for: user).filter { !$0.hasStarted(now: now, today: today) }
        for key in Set(upcoming.map(\.gameKey)) {
            guard let parts = BetslipLinksService.gameId(fromGameKey: key) else { continue }
            if let rows = try? await BetslipLinksService.fetch(sport: parts.sport, gameId: parts.gameId) {
                next[key] = rows
            }
        }
        linkRows = next
    }

    private func propParts(_ pick: WatchlistPick) -> (player: String, market: String)? {
        guard let key = pick.propKey else { return nil }
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }

    private func legs(for picks: [WatchlistPick], book: String) -> [BetslipLinkRow]? {
        var matched: [BetslipLinkRow] = []
        for pick in picks {
            if pick.sameGameTicket != nil || BetslipLinksService.hides(market: pick.market.rawValue, title: pick.title) {
                return nil
            }
            if pick.side == .undecided || pick.hasStarted(now: Date(), today: HomeFeedFormat.dateKey(Date())) {
                return nil
            }
            let rows = linkRows[pick.gameKey] ?? []
            let prop = propParts(pick)
            let mapped = pick.market == .prop ? (prop?.market ?? "") : (BetslipLinksService.market(for: pick.market.rawValue) ?? "")
            let hit = BetslipLinksService.match(
                rows: rows.filter { $0.bookmakerKey == book },
                market: pick.market == .prop ? "prop" : mapped,
                selection: pick.side.rawValue,
                player: prop?.player,
                propMarket: prop?.market
            )
            guard let row = hit.first else { return nil }
            matched.append(row)
        }
        return matched
    }

    @ViewBuilder
    private func betslipBar(estimate: WatchlistEstimate, picks: [WatchlistPick]) -> some View {
        let counted = picks.filter { estimate.countedIDs.contains($0.id) }
        if counted.isEmpty {
            EmptyView()
        } else {
            let preferred = SportsbookPreference.selectedBookKeys
            let order = [chosenBook ?? BetslipBook.preferred(preferred)] + BetslipBook.allCases
            let book = order.first { legs(for: counted, book: $0.rawValue) != nil } ?? order[0]
            let matched = legs(for: counted, book: book.rawValue)
            let available = BetslipBook.allCases.filter { legs(for: counted, book: $0.rawValue) != nil }
            if let matched, let url = BetslipLinksService.url(book: book.rawValue, legs: matched) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Button {
                            openBetslip(url, fallback: matched.compactMap(\.eventLink).first)
                        } label: {
                            HStack(spacing: 8) {
                                SportsbookLogoView(logoURL: nil, bookKey: book.rawValue, bookName: book.title, style: .compact)
                                Text(matched.count == 1
                                     ? "Bet this at \(BetslipLinksService.label(for: matched[0]))"
                                     : "Bet \(matched.count) at \(book.title)")
                                    .font(.body.weight(.semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.65)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(oddsColor, in: Capsule())
                        }
                        .buttonStyle(WatchlistBookPressStyle())
                        .accessibilityIdentifier("watchlist.betslip")
                        if available.count > 1 {
                            WatchlistBookChip(
                                selected: book,
                                expanded: $booksOpen
                            )
                        }
                    }
                    if available.count > 1, booksOpen {
                        WatchlistBookList(
                            books: available,
                            selected: book,
                            detail: { option in
                                legs(for: counted, book: option.rawValue).flatMap { optionDetail($0) }
                            },
                            onSelect: { option in
                                chosenBook = option
                                withAnimation(reduceMotion ? nil : .snappy) { booksOpen = false }
                            }
                        )
                    }
                    if matched.count > 1 {
                        Text("Combined price is an estimate. The sportsbook sets the final price, and same-game legs usually price lower.")
                            .font(.caption2)
                            .foregroundStyle(Color.appTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .animation(reduceMotion ? nil : .snappy, value: book)
                .animation(reduceMotion ? nil : .snappy, value: booksOpen)
            }
        }
    }

    // MARK: - Estimate

    private func totals(_ estimate: WatchlistEstimate, picks: [WatchlistPick], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if estimate.count > 0 {
                // Kept off the slider, whose thumb must follow the finger.
                headline(estimate).animation(reduceMotion ? nil : .snappy, value: wager)
                wagerSlider(estimate)
                #if DEBUG
                if estimate.count >= 2 {
                    Button("Review in a sportsbook (test)", systemImage: "hammer") {
                        handoff = .picks(picks.filter { estimate.countedIDs.contains($0.id) }, leftOut: picks.count - estimate.count)
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(oddsColor).frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("watchlist.reviewInBook")
                }
                #endif
                betslipBar(estimate: estimate, picks: picks)
                Text([ageNote(estimate, picks: picks, now: now),
                      "Estimate from saved prices. Not a sportsbook quote or a prediction. WagerProof doesn’t place bets. Check the price at your sportsbook."]
                    .compactMap { $0 }.joined(separator: " "))
                    .font(.caption2).foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No picks counted").font(.headline)
                Text("Tap a pick with a price to add it.").font(.callout).foregroundStyle(Color.appTextSecondary)
            }
        }
        .foregroundStyle(Color.appTextPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .snappy, value: estimate)
    }

    /// The two numbers that matter: what the wager wins and the combined odds.
    private func headline(_ estimate: WatchlistEstimate) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 16))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(estimate.count == 1 ? "If it wins" : estimate.count == 2 ? "If both win" : "If all \(estimate.count) win")
                    .font(.caption).foregroundStyle(Color.appTextSecondary)
                Text("\(WatchlistWager.money(Double(wager))) to win \(WatchlistWager.money(estimate.profit(wager: wager)))")
                    .font(.title2.weight(.bold)).monospacedDigit().contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("watchlist.toWin")
            if let odds = estimate.american {
                VStack(alignment: stacked ? .leading : .trailing, spacing: 2) {
                    Text(estimate.count == 1 ? "Odds" : "Est. combined odds")
                        .font(.caption).foregroundStyle(Color.appTextSecondary)
                    Text(estimate.count == 1 ? HomeFeedFormat.price(odds) : "Est. \(HomeFeedFormat.price(odds))")
                        .font(.title.weight(.bold)).monospacedDigit().contentTransition(.numericText())
                        .foregroundStyle(oddsColor).lineLimit(1).minimumScaleFactor(0.6)
                }
                .layoutPriority(1)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("watchlist.odds")
            }
        }
    }

    private func wagerSlider(_ estimate: WatchlistEstimate) -> some View {
        let last = WatchlistWager.stops.count - 1
        // Snapped here rather than with `step`, which draws a mark per stop.
        let position = Binding(get: { Double(WatchlistWager.position(of: wager)) },
                               set: { storedWager = WatchlistWager.amount(at: $0) })
        return VStack(spacing: 4) {
            HStack {
                Text("Wager").accessibilityHidden(true)
                Spacer(minLength: 8)
                Text("\(estimate.chanceText) implied chance").monospacedDigit()
                    .accessibilityIdentifier("watchlist.chance")
            }
            .font(.footnote.weight(.medium)).foregroundStyle(Color.appTextSecondary)
            Slider(value: position, in: 0...Double(last))
                .tint(Color.appPrimary)
                .frame(minHeight: 44)
                .sensoryFeedback(.selection, trigger: wager)
                // One swipe moves one stop. The built-in action skips several.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Wager")
                .accessibilityValue(WatchlistWager.money(Double(wager)))
                .accessibilityAdjustableAction { direction in
                    let current = Double(WatchlistWager.position(of: wager))
                    switch direction {
                    case .increment: storedWager = WatchlistWager.amount(at: current + 1)
                    case .decrement: storedWager = WatchlistWager.amount(at: current - 1)
                    @unknown default: break
                    }
                }
                .accessibilityIdentifier("watchlist.wager")
        }
    }

    /// Only counted prices matter, and the oldest one decides.
    private func ageNote(_ estimate: WatchlistEstimate, picks: [WatchlistPick], now: Date) -> String? {
        let counted = picks.filter { estimate.countedIDs.contains($0.id) }
        guard let oldest = counted.compactMap(\.priceAt).min(), now.timeIntervalSince(oldest) > 30 * 60 else { return nil }
        let prefix = counted.count == 1 ? "Price from" : "Oldest price from"
        return "\(prefix) \(HomeFeedFormat.timeLabel(oldest, now: now))."
    }

    // MARK: - Actions

    @ViewBuilder
    private var undoRow: some View {
        if let undo = store.undo, undo.user == user {
            HStack {
                Text(undo.message).font(.subheadline)
                Spacer()
                Button("Undo") { withAnimation(.snappy) { store.restore() } }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityIdentifier("watchlist.undo")
            }
            .foregroundStyle(Color.appTextPrimary)
            .padding(.horizontal, 20)
            .background(Color.appSurfaceMuted)
            .task(id: undo.id) {
                AccessibilityNotification.Announcement("\(undo.message). Undo available.").post()
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                withAnimation(.snappy) { store.dismissUndo(undo.id) }
            }
        }
    }

    private func remove(_ picks: [WatchlistPick]) {
        withAnimation(.snappy) { store.remove(Set(picks.map(\.id)), for: user) }
    }

    /// Point and price for one counted pick. A parlay keeps the book name only.
    private func optionDetail(_ rows: [BetslipLinkRow]) -> String? {
        guard rows.count == 1, let row = rows.first else { return nil }
        var parts: [String] = []
        if let point = row.point, row.market != "h2h" {
            if row.market == "spreads" {
                parts.append(point > 0 ? "+\(Self.trimmed(point))" : Self.trimmed(point))
            } else {
                parts.append("\(row.selection == "under" ? "U" : "O") \(Self.trimmed(point))")
            }
        }
        if let price = row.price { parts.append(HomeFeedFormat.price(price)) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func trimmed(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    /// Always names the day: "4:25 PM" means nothing in a message read tomorrow.
    private func shareText(_ picks: [WatchlistPick], _ estimate: WatchlistEstimate) -> String {
        WatchlistShare.text(picks, estimate: estimate, wager: wager, price: HomeFeedFormat.price) { pick in
            pick.startsAt.map { HomeFeedFormat.timeLabel($0, now: .distantPast) }
                ?? HomeFeedFormat.dayLabel(pick.dateKey, now: .distantPast)
        }
    }

    private func copy(_ picks: [WatchlistPick], _ estimate: WatchlistEstimate) {
        UIPasteboard.general.string = shareText(picks, estimate)
        copied += 1
        AccessibilityNotification.Announcement("List copied").post()
    }
}

/// Away badge above, home badge below and to the right, as on every pick row.
private struct WatchlistTeamPair: View {
    let pick: WatchlistPick

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let away = pick.away, let home = pick.home {
                badge(away)
                badge(home).offset(x: 9, y: 17)
            } else {
                Image(systemName: "bookmark").foregroundStyle(Color.appTextSecondary).frame(width: 35, height: 43)
            }
        }
        .frame(width: 35, height: 43, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func badge(_ team: WatchlistPick.Team) -> some View {
        GameCardTeamAvatar(teamName: team.name, sport: pick.sport, size: 26,
                           colors: pick.sport == "nba" ? NBATeams.colorPair(for: team.name) : nil,
                           logoURL: team.logoURL, showsTeamRing: false)
            .background(Circle().fill(Color.appSurfaceElevated).padding(-1))
    }
}

/// Compact Liquid Glass chip beside the bet button. Tap to reveal the other
/// launch books with their logos; tap one to move the bet button onto it.
private struct WatchlistBookChip: View {
    let selected: BetslipBook
    @Binding var expanded: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                SportsbookLogoView(logoURL: nil, bookKey: selected.rawValue, bookName: selected.title, style: .compact)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(Color.appTextMuted)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 52, minHeight: 48)
            .liquidGlassBackground(in: Capsule(), interactive: true)
            .contentShape(Capsule())
        }
        .buttonStyle(WatchlistBookPressStyle())
        .accessibilityLabel(expanded ? "Hide sportsbooks" : "Change sportsbook")
        .accessibilityValue(selected.title)
        .accessibilityIdentifier("watchlist.betslip.books")
        .sensoryFeedback(.selection, trigger: expanded)
    }
}

/// The expanded book list sits under the bet row so the chip can stay compact.
private struct WatchlistBookList: View {
    let books: [BetslipBook]
    let selected: BetslipBook
    let detail: (BetslipBook) -> String?
    let onSelect: (BetslipBook) -> Void

    var body: some View {
        VStack(spacing: 6) {
            ForEach(books, id: \.rawValue) { option in
                optionRow(option)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func optionRow(_ option: BetslipBook) -> some View {
        let on = option == selected
        return Button {
            onSelect(option)
        } label: {
            HStack(spacing: 10) {
                SportsbookLogoView(logoURL: nil, bookKey: option.rawValue, bookName: option.title, style: .compact)
                Text(option.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                Spacer(minLength: 8)
                if let detail = detail(option) {
                    Text(detail)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(on ? Color.appPrimary : Color.appTextSecondary)
                }
                if on {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .black))
                        .foregroundStyle(Color.appPrimary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .liquidGlassBackground(in: Capsule(), interactive: true)
            .overlay {
                if on { Capsule().strokeBorder(Color.appPrimary.opacity(0.55), lineWidth: 1) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(WatchlistBookPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("watchlist.betslip.book.\(option.rawValue)")
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// Same squeeze as the signal pills, so the glass chip answers the finger.
private struct WatchlistBookPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.62), value: configuration.isPressed)
    }
}
