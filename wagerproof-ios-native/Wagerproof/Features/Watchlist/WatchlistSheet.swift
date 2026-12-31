import SwiftUI
import UIKit
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

extension View {
    /// The tab shell owns the sheet, so either bolt opens the same one and the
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
    @State private var failedGames: Set<String> = []
    @State private var loadingLinks = true
    @State private var retry = 0
    @State private var pendingOffer: WatchlistCoverage.Offer?
    @State private var chosenBook: BetslipBook?
    @State private var booksOpen = false
    @State private var pendingBetslipScroll = true
    @State private var showingPriceInfo = false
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
        .onAppear {
            AnalyticsService.shared.track("Watchlist Opened", properties: ["list_size": store.picks(for: user).count])
        }
        .task(id: feed.revision) { store.sync(feed: feed, games: games, for: user) }
        #if DEBUG
        .sheet(item: $handoff) { WatchlistBookHandoffSheet(source: $0, sample: .bundled) }
        #endif
    }

    private func page(now: Date) -> some View {
        let today = HomeFeedFormat.dateKey(now)
        let saved = store.picks(for: user)
        let savedUpcoming = grouped(saved.filter { !$0.hasStarted(now: now, today: today) })
        let started = saved.filter { $0.hasStarted(now: now, today: today) }
        // A pick with no saved odds can still get a quote from a sportsbook.
        let savedIDs = WatchlistEstimate(savedUpcoming).countedIDs
        let requested = savedUpcoming.filter { savedIDs.contains($0.id) || $0.price == nil }
        let coverage = WatchlistCoverage(
            picks: savedUpcoming,
            links: loadingLinks ? [:] : linkRows, failed: failedGames, chosen: chosenBook,
            preferred: BetslipBook.preferred(SportsbookPreference.selectedBookKeys)
        )
        let upcoming = savedUpcoming.map(coverage.selected.priced)
        let estimate = WatchlistEstimate(upcoming, quotedIDs: coverage.quotedIDs)
        return NavigationStack {
            Group {
                if saved.isEmpty {
                    ContentUnavailableView("No saved picks", systemImage: "bolt.fill",
                                           description: Text("Swipe left on any pick to save it here."))
                } else {
                    ScrollViewReader { proxy in
                        list(upcoming: upcoming, started: started, estimate: estimate, coverage: coverage, now: now)
                            // Availability labels change row heights as the list loads.
                            // Keep the opening target in view until it settles or the user takes over.
                            .onScrollPhaseChange { _, phase in
                                if phase == .tracking || phase == .interacting { pendingBetslipScroll = false }
                            }
                            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                                geometry.contentSize.height
                            } action: { _, _ in
                                guard pendingBetslipScroll, estimate.count > 0 else { return }
                                proxy.scrollTo("watchlist.estimate", anchor: .center)
                            }
                            .onChange(of: booksOpen) { _, expanded in
                                guard expanded else { return }
                                pendingBetslipScroll = false
                                withAnimation(reduceMotion ? nil : .snappy) {
                                    proxy.scrollTo("watchlist.estimate", anchor: .top)
                                }
                            }
                    }
                }
            }
            .background(Color.appSurface.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { undoRow }
            .task(id: [String(retry)] + requested.map(\.id)) {
                await loadBetslipLinks(requested)
                guard !Task.isCancelled, !requested.isEmpty else { return }
                let latest = WatchlistCoverage(picks: savedUpcoming, links: linkRows, failed: failedGames,
                    chosen: chosenBook, preferred: BetslipBook.preferred(SportsbookPreference.selectedBookKeys))
                AnalyticsService.shared.track("Sportsbook Coverage", properties: [
                    "source": "watchlist", "requested_legs": requested.count,
                    "available_books": latest.offers.filter { $0.url != nil }.count, "failed_games": failedGames.count,
                ])
            }
            .alert("Price pending", isPresented: $showingPriceInfo) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The sportsbook hasn’t published a price yet. Please check back closer to game time.")
            }
            .alert("Open fewer picks?", isPresented: Binding(
                get: { pendingOffer != nil }, set: { if !$0 { pendingOffer = nil } }
            ), presenting: pendingOffer) { offer in
                Button("Open \(offer.count) at \(offer.book.title)") { launch(offer) }
                Button("Cancel", role: .cancel) {}
            } message: { offer in
                Text("Only \(offer.count) of \(offer.total) picks will open. You selected \(offer.total).\n\nLeft out\n" +
                    offer.omitted.map { "• \($0.title) · \($0.matchup)" }.joined(separator: "\n"))
            }
            .task(id: started.map(\.id)) { await refreshResults(started) }
            .navigationDestination(item: $propRoute) { RoutedPlayerProp(route: $0) }
            .navigationTitle("Watchlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !saved.isEmpty {
                        Menu {
                            Button("Copy list", systemImage: "doc.on.doc") { copy(upcoming, estimate, coverage.selected) }
                                .disabled(upcoming.isEmpty)
                            Button("Remove all", systemImage: "trash", role: .destructive) { remove(saved) }
                        } label: { Image(systemName: "ellipsis") }
                        .accessibilityLabel("Watchlist options")
                    }
                }
                if !upcoming.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: shareText(upcoming, estimate, coverage.selected), subject: Text("WagerProof Watchlist"),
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
        Button("Remove", systemImage: "bolt.slash.fill", role: .destructive) { remove([pick]) }
    }

    private func list(upcoming: [WatchlistPick], started: [WatchlistPick], estimate: WatchlistEstimate, coverage: WatchlistCoverage, now: Date) -> some View {
        let pendingPrices = upcoming.filter(coverage.selected.pricePending).count
        return List {
            if !upcoming.isEmpty {
                Section {
                    ForEach(upcoming) { pick in
                        row(pick, estimate: estimate, picks: upcoming, now: now, offer: loadingLinks ? nil : coverage.selected)
                            .swipeActions(edge: .leading) { removeAction(pick) }
                            .swipeActions(edge: .trailing) { removeAction(pick) }
                    }
                } header: {
                    HStack {
                        if pendingPrices > 0 {
                            Button { showingPriceInfo = true } label: {
                                HStack(spacing: 5) {
                                    Text(pendingPrices == 1 ? "1 price pending" : "\(pendingPrices) prices pending")
                                    Image(systemName: "info.circle")
                                }
                                .foregroundStyle(warningColor)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Explains when to check for a price")
                            .accessibilityIdentifier("watchlist.priceInfo")
                        } else {
                            Text("Pregame")
                        }
                        Spacer()
                        Text("\(estimate.count) selected").font(.caption)
                    }
                    .textCase(nil)
                }
            }
            if upcoming.contains(where: { $0.sameGameTicket == nil }) {
                Section {
                    totals(estimate, picks: upcoming, now: now, coverage: coverage)
                        .id("watchlist.estimate")
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                        .listRowBackground(Color.appSurfaceElevated)
                } header: {
                    HStack {
                        Text(estimate.decimal == nil && estimate.count > 0 ? "Betslip" : "Estimate")
                        Spacer()
                        Text("\(estimate.count) \(estimate.count == 1 ? "pick" : "picks")").font(.caption)
                    }
                    .textCase(nil)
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
                            .opacity(0.86)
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

    @ViewBuilder private func row(_ pick: WatchlistPick, estimate: WatchlistEstimate, picks: [WatchlistPick], now: Date, offer: WatchlistCoverage.Offer?) -> some View {
        let isCounted = estimate.countedIDs.contains(pick.id)
        let selectable = estimate.selectableIDs.contains(pick.id)
        let rival = isCounted ? nil : picks.first {
            $0.selectionGroup == pick.selectionGroup && estimate.countedIDs.contains($0.id)
        }
        if let ticket = pick.sameGameTicket {
            ticketDetails(ticket, pick: pick, now: now)
                .listRowBackground(Color.appSurfaceElevated)
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Remove from Watchlist") { remove([pick]) }
                .accessibilityIdentifier("watchlist.pick.\(pick.id)")
        } else if let route = PlayerPropRoute(pick) {
            HStack(spacing: 8) {
                Button { store.setCounted(pick, !isCounted, for: user) } label: {
                    Image(systemName: isCounted ? "checkmark.circle.fill" : selectable ? "circle" : "circle.dashed")
                        .font(.title3).foregroundStyle(isCounted ? Color.appPrimary : Color.appTextMuted)
                        .frame(width: 40, height: 44)
                }
                .disabled(!selectable)
                .accessibilityLabel(isCounted ? "Deselect pick" : "Select pick")
                Button { propRoute = route } label: {
                    details(pick, now: now, note: note(pick, rival: rival, selectable: selectable), offer: offer).contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.appSurfaceElevated)
            .sensoryFeedback(.selection, trigger: isCounted)
            .accessibilityAction(named: "Remove from Watchlist") { remove([pick]) }
            .accessibilityIdentifier("watchlist.pick.\(pick.id)")
        } else {
            gameRow(pick, isCounted: isCounted, selectable: selectable, rival: rival, now: now, offer: offer)
        }
    }

    private func gameRow(_ pick: WatchlistPick, isCounted: Bool, selectable: Bool, rival: WatchlistPick?, now: Date, offer: WatchlistCoverage.Offer?) -> some View {
        Button { store.setCounted(pick, !isCounted, for: user) } label: {
            HStack(spacing: 12) {
                Image(systemName: isCounted ? "checkmark.circle.fill" : selectable ? "circle" : "circle.dashed")
                    .font(.title3)
                    .foregroundStyle(isCounted ? Color.appPrimary : Color.appTextMuted)
                    .contentTransition(.symbolEffect(.replace))
                details(pick, now: now, note: note(pick, rival: rival, selectable: selectable), offer: offer)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!selectable)
        .listRowBackground(Color.appSurfaceElevated)
        .sensoryFeedback(.selection, trigger: isCounted)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCounted ? .isSelected : [])
        .accessibilityHint(!selectable ? "" : isCounted ? "Deselects this pick" : "Selects this pick")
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

    private func pickTitleColor(_ outcome: WatchlistPick.Outcome?) -> Color {
        Color.appTextPrimary.opacity(outcome == nil ? 1 : 0.74)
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
                        .foregroundStyle(pickTitleColor(outcome))
                    Text("\(pick.matchup) · \(pick.sportLabel) · \(time)")
                        .font(.caption).foregroundStyle(Color.appTextSecondary)
                }
            }
            if let outcome { resultBadge(outcome) }
            ForEach(ticket.legs.indices, id: \.self) { index in
                let leg = ticket.legs[index]
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(leg.title).foregroundStyle(pickTitleColor(outcome))
                        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func note(_ pick: WatchlistPick, rival: WatchlistPick?, selectable: Bool) -> String? {
        if pick.side == .undecided { return "No side picked, so it isn’t counted" }
        if !selectable { return "Price pending · Not counted" }
        if let rival { return "Tap to replace \(rival.title)" }
        if pick.price == nil { return "Check another sportsbook for odds" }
        if let old = pick.savedPrice, old != pick.price { return "Was \(HomeFeedFormat.price(old)) when saved" }
        return nil
    }

    private func details(_ pick: WatchlistPick, now: Date, note: String?, offer: WatchlistCoverage.Offer? = nil, outcome: WatchlistPick.Outcome? = nil) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        let time = pick.startsAt.map { HomeFeedFormat.timeLabel($0, now: now) } ?? HomeFeedFormat.dayLabel(pick.dateKey, now: now)
        return layout {
            WatchlistTeamPair(pick: pick)
            VStack(alignment: .leading, spacing: 3) {
                if let offer, let line = offer.lineChanges[pick.id] {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 7) {
                            Text(pick.title).fixedSize()
                            currentLine(line, book: offer.book).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(pick.title)
                            currentLine(line, book: offer.book)
                        }
                    }
                    .font(.callout.weight(.semibold)).foregroundStyle(Color.appTextPrimary)
                } else {
                    Text(pick.title).font(.callout.weight(.semibold))
                        .foregroundStyle(pickTitleColor(outcome))
                }
                Text([pick.matchup, pick.sportLabel, time].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Color.appTextSecondary)
                if let issue = offer?.issues[pick.id] {
                    Text(issue.rawValue)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(warningColor)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.appAccentAmber.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
                }
                if pick.price != nil, offer?.pricePending(for: pick) == true {
                    Text("Price pending · Using saved odds").font(.caption).foregroundStyle(warningColor)
                } else if let note {
                    Text(note).font(.caption).foregroundStyle(warningColor)
                }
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

    private func currentLine(_ line: String, book: BetslipBook) -> some View {
        HStack(spacing: 5) {
            SportsbookLogoView(logoURL: nil, bookKey: book.rawValue, bookName: book.title, style: .compact)
            Text("Now \(line)").font(.caption.weight(.semibold)).monospacedDigit()
        }
        .foregroundStyle(Color.appTextPrimary)
        .padding(.vertical, 3).padding(.leading, 4).padding(.trailing, 8)
        .background(Color.appAccentBlue.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(book.title) will open at \(line)")
    }

    // MARK: - Sportsbook

    /// System browser / universal link only. A failed betslip URL falls back to the event page.
    private func openBetslip(_ url: URL, fallback: String?, offer: WatchlistCoverage.Offer) {
        let handoff = UUID().uuidString.lowercased()
        let book = offer.book.rawValue
        AnalyticsService.shared.track("Sportsbook Open Tapped", properties: [
            "handoff_id": handoff, "book": book, "source": "watchlist",
            "requested_legs": offer.total, "matched_legs": offer.count,
            "selection_ids": offer.included.map { AnalyticsService.selectionKey($0.id) },
        ])
        let report: @Sendable (String) -> Void = { result in
            AnalyticsService.shared.track("Sportsbook Handoff Result", properties: [
                "handoff_id": handoff, "book": book, "result": result, "source": "watchlist",
            ])
        }
        UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { opened in
            if opened { report("app"); return }
            UIApplication.shared.open(url) { opened in
                if opened { report("url_accepted"); return }
                guard let fallback, let event = URL(string: fallback), !fallback.contains("{") else {
                    report("failed"); return
                }
                UIApplication.shared.open(event) { report($0 ? "event_fallback" : "failed") }
            }
        }
    }

    private var warningColor: Color { colorScheme == .dark ? .appAccentAmber : Color(hex: 0x92400E) }

    private func loadBetslipLinks(_ upcoming: [WatchlistPick]) async {
        loadingLinks = true
        var next: [String: [BetslipLinkRow]] = [:]
        var failed = Set<String>()
        let picks = Dictionary(grouping: upcoming.filter { $0.linkTarget != nil }, by: \.gameKey)
        let keys = picks.keys
        for key in keys {
            guard !Task.isCancelled else { return }
            guard let parts = BetslipLinksService.gameId(fromGameKey: key) else { continue }
            do {
                next[key] = try await BetslipLinksService.fetch(sport: parts.sport, gameId: parts.gameId)
            } catch {
                failed.insert(key)
            }
        }
        guard !Task.isCancelled else { return }
        linkRows = next
        failedGames = failed
        loadingLinks = false

        // Publish the initial read immediately. Recheck only incomplete or stale
        // markets, grouping all counted selections on a game into one request.
        for (key, group) in picks {
            guard !Task.isCancelled else { return }
            guard let rows = next[key], let parts = BetslipLinksService.gameId(fromGameKey: key) else { continue }
            let markets = Set(group.compactMap { pick -> String? in
                guard let target = pick.linkTarget else { return nil }
                let age: TimeInterval = pick.market == .prop ? 3600 : 900
                let fresh = rows.filter { ($0.updatedAt?.timeIntervalSinceNow ?? 0) > -age }
                let needsLink = BetslipBook.allCases.contains { book in
                    let offer = WatchlistCoverage.Offer(book: book, picks: [pick], links: [key: fresh], failed: [])
                    guard let row = offer.rows.first else { return true }
                    return WatchlistPick.valid(row.price) == nil ||
                        (upcoming.count > 1 && !BetslipLinksService.canCombine(row))
                }
                return needsLink ? target.market : nil
            })
            guard !markets.isEmpty else { continue }
            // One refresh per event. The server accepts up to twelve distinct markets.
            if let updated = try? await BetslipLinksService.refresh(sport: parts.sport, gameId: parts.gameId,
                                                                 markets: Array(markets.sorted().prefix(12))),
               !Task.isCancelled {
                linkRows[key] = updated
            }
        }
    }

    private func launch(_ offer: WatchlistCoverage.Offer) {
        let now = Date(), today = HomeFeedFormat.dateKey(now)
        guard let url = offer.url, !offer.included.contains(where: { $0.hasStarted(now: now, today: today) }) else {
            retry += 1
            return
        }
        openBetslip(url, fallback: offer.count == 1 ? offer.rows.first?.eventLink : nil, offer: offer)
    }

    private func availability(_ offer: WatchlistCoverage.Offer) -> String {
        if loadingLinks { return "Checking availability…" }
        if offer.partial { return "\(offer.count) of \(offer.total) picks will open" }
        if Set(offer.included.map(\.gameKey)).count < offer.count {
            return "Review \(offer.count) picks at the sportsbook"
        }
        if offer.total == 1, let price = optionDetail(offer.rows) { return "1 of 1 available · \(price)" }
        return "\(offer.count) of \(offer.total) \(offer.total == 1 ? "pick" : "picks") available"
    }

    private func betslipBar(_ coverage: WatchlistCoverage) -> some View {
        let offer = coverage.selected
        let enabled = !loadingLinks && offer.url != nil
        let theme = WatchlistBookTheme(book: offer.book)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Button {
                    if offer.partial { pendingOffer = offer } else { launch(offer) }
                } label: {
                    HStack(spacing: 10) {
                        theme.logo
                        VStack(alignment: .leading, spacing: 2) {
                            Text(loadingLinks || enabled ? "Open in \(offer.book.title)" : "\(offer.book.title) unavailable")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            Text(availability(offer))
                                .font(.caption.weight(.medium)).foregroundStyle(theme.ink)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if loadingLinks {
                            ProgressView().tint(.white)
                        } else if enabled {
                            Image(systemName: "arrow.up.right").accessibilityHidden(true)
                        }
                    }
                    .padding(12)
                    .frame(minHeight: 62)
                    .contentShape(Rectangle())
                }
                .disabled(!enabled)
                .accessibilityIdentifier("watchlist.betslip")
                if !loadingLinks {
                    Button {
                        booksOpen.toggle()
                        if booksOpen { AnalyticsService.shared.track("Sportsbook Options Viewed", properties: ["source": "watchlist"]) }
                    } label: {
                        Image(systemName: "chevron.down")
                            .rotationEffect(.degrees(booksOpen ? 180 : 0))
                            .frame(width: 48)
                            .frame(maxHeight: .infinity)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(theme.ink.opacity(0.28)).frame(width: 1).padding(.vertical, 12)
                            }
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(booksOpen ? "Hide sportsbooks" : "Change sportsbook")
                    .accessibilityValue(offer.book.title)
                    .accessibilityIdentifier("watchlist.betslip.books")
                    .sensoryFeedback(.selection, trigger: booksOpen)
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.ink)
            .buttonStyle(WatchlistBookPressStyle())
            .modifier(theme)

            if !loadingLinks && booksOpen {
                ForEach(coverage.offers, id: \.book) { option in
                    bookOption(option, selected: option.book == offer.book)
                }
            }
            if !loadingLinks && offer.issues.values.contains(.failed) {
                Button("Retry loading links") { retry += 1 }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(oddsColor)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: offer.book)
        .animation(reduceMotion ? nil : .snappy, value: booksOpen)
    }

    private func bookOption(_ option: WatchlistCoverage.Offer, selected: Bool) -> some View {
        let theme = WatchlistBookTheme(book: option.book)
        return Button {
            AnalyticsService.shared.track("Sportsbook Selected", properties: ["book": option.book.rawValue, "source": "watchlist"])
            chosenBook = option.book
            booksOpen = false
        } label: {
            HStack(spacing: 10) {
                theme.logo
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.book.title).font(.subheadline.weight(.semibold))
                    Text(availability(option)).font(.caption).foregroundStyle(theme.ink)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(theme.ink)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .modifier(theme)
            .contentShape(Rectangle())
        }
        .buttonStyle(WatchlistBookPressStyle())
        .disabled(option.url == nil)
        .opacity(option.url == nil ? 0.65 : 1)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("watchlist.betslip.book.\(option.book.rawValue)")
    }

    // MARK: - Estimate

    private func totals(_ estimate: WatchlistEstimate, picks: [WatchlistPick], now: Date, coverage: WatchlistCoverage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if estimate.count > 0 {
                if let profit = estimate.profit(wager: wager) {
                    headline(estimate, profit: profit).animation(reduceMotion ? nil : .snappy, value: wager)
                    wagerSlider(estimate)
                } else {
                    Text(estimate.sameGame ? "Same-game parlay" : "Price at sportsbook")
                        .font(.headline)
                    Text("The sportsbook confirms which picks can be combined and sets the final odds.")
                        .font(.subheadline).foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                #if DEBUG
                if estimate.count >= 2, WatchlistBookSample.bundled?.offersLinkTest(now: now) == true {
                    Button("Review in a sportsbook (test)", systemImage: "hammer") {
                        handoff = .picks(picks.filter { estimate.countedIDs.contains($0.id) }, leftOut: picks.count - estimate.count)
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(oddsColor).frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("watchlist.reviewInBook")
                }
                #endif
                betslipBar(coverage)
                    .onScrollVisibilityChange(threshold: 0.99) { visible in
                        if visible && !loadingLinks { pendingBetslipScroll = false }
                    }
                if estimate.decimal != nil {
                    Text([ageNote(estimate, picks: picks, now: now),
                          "Estimate for \(estimate.count) selected \(estimate.count == 1 ? "pick" : "picks") at \(coverage.selected.priceSource). Check final odds at the sportsbook. WagerProof doesn’t place bets."]
                        .compactMap { $0 }.joined(separator: " "))
                        .font(.caption2).foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
    private func headline(_ estimate: WatchlistEstimate, profit: Double) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 16))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(estimate.count == 1 ? "If it wins" : estimate.count == 2 ? "If both win" : "If all \(estimate.count) win")
                    .font(.caption).foregroundStyle(Color.appTextSecondary)
                Text("\(WatchlistWager.money(Double(wager))) to win \(WatchlistWager.money(profit))")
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
                    Text(HomeFeedFormat.price(odds))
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
        if let point = row.point, !row.market.hasPrefix("h2h") {
            if row.market.hasPrefix("spreads") {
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
    private func shareText(_ picks: [WatchlistPick], _ estimate: WatchlistEstimate, _ offer: WatchlistCoverage.Offer) -> String {
        WatchlistShare.text(picks, estimate: estimate, wager: wager, price: HomeFeedFormat.price,
                            lineChanges: offer.lineChanges, priceSource: offer.priceSource) { pick in
            pick.startsAt.map { HomeFeedFormat.timeLabel($0, now: .distantPast) }
                ?? HomeFeedFormat.dayLabel(pick.dateKey, now: .distantPast)
        }
    }

    private func copy(_ picks: [WatchlistPick], _ estimate: WatchlistEstimate, _ offer: WatchlistCoverage.Offer) {
        UIPasteboard.general.string = shareText(picks, estimate, offer)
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
                Image(systemName: "bolt.fill").foregroundStyle(Color.appTextSecondary).frame(width: 35, height: 43)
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

/// The launch control and its picker rows use the same dark surface in both appearances.
private struct WatchlistBookTheme: ViewModifier {
    let book: BetslipBook
    private let tint: Color
    private let base: Color
    let ink: Color
    private let accent: Color

    init(book: BetslipBook) {
        self.book = book
        let colors: (Int, Int, Int, Int) = switch book {
        case .draftkings:     (0x153A2A, 0x0D1E18, 0x6DE79E, 0xFF872E)
        case .fanduel:        (0x12376C, 0x0C1C34, 0x75BDFF, 0x118FFF)
        case .williamhill_us: (0x22403C, 0x102321, 0xEFCF83, 0xE6B454)
        case .fanatics:       (0x522027, 0x270F18, 0xFF9398, 0xFF3F50)
        }
        tint = Color(hex: colors.0)
        base = Color(hex: colors.1)
        ink = Color(hex: colors.2)
        accent = Color(hex: colors.3)
    }

    var logo: some View {
        Group {
            if book == .fanatics {
                Image("sportsbook_fanatics").resizable().scaledToFit()
                    .padding(3).blendMode(.screen)
                    .frame(width: 30, height: 30)
                    .background(Color(hex: 0xE42438))
                    .compositingGroup()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                SportsbookLogoView(logoURL: nil, bookKey: book.rawValue, bookName: book.title, style: .regular)
            }
        }
        .accessibilityHidden(true)
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        content
            .foregroundStyle(.white)
            .background {
                LinearGradient(colors: [tint, base], startPoint: .leading, endPoint: .trailing)
                    .overlay {
                        Canvas { context, size in
                            var stripes = Path()
                            for x in stride(from: size.width * 0.4, through: size.width, by: 8) {
                                stripes.move(to: CGPoint(x: x, y: size.height))
                                stripes.addLine(to: CGPoint(x: x + size.height / 2, y: 0))
                            }
                            context.stroke(stripes, with: .color(ink.opacity(0.1)), lineWidth: 1)
                        }
                    }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(ink.opacity(0.35), lineWidth: 1) }
            .overlay(alignment: .topLeading) {
                Capsule().fill(accent).frame(width: 46, height: 2).padding(.leading, 17)
            }
    }
}

private struct WatchlistBookPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.62), value: configuration.isPressed)
    }
}
