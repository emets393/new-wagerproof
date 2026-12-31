import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

struct OutliersTrendDetailSheet: View {
    let card: OutliersTrendsCard
    var sport: OutliersTrendsSport = .nfl
    var game: OutliersTrendsGame?
    @State private var lines: [OutliersTrendsBettingLine] = []

    var body: some View {
        let picks = lines.compactMap { OutlierSelection.pick(card, $0, sport, game) }
        OutlierSheet(title: card.betTypeLabel, picks: picks, expected: lines.count) {
            OutliersTrendCard(card: card, sport: sport, game: game, displayMode: .expanded,
                              linesChanged: { lines = $0 })
        }
    }
}

/// The same scrollable, translucent sheet hosts every market and slate ticket.
/// Matchup-specific same-game tickets keep their existing single-ticket action.
struct OutlierSheet<Content: View>: View {
    let title: String
    let picks: [WatchlistPick]
    let expected: Int
    var saveTicket: (@MainActor () -> WatchlistPick?)? = nil
    @ViewBuilder var content: () -> Content
    @Environment(AuthStore.self) private var auth: AuthStore?
    @Environment(ProAccessStore.self) private var access: ProAccessStore?
    @Environment(\.dismiss) private var dismiss
    @State private var buttonY: CGFloat?
    @State private var detailsHeight: CGFloat = 300
    @State private var actionsHeight: CGFloat = 88

    var body: some View {
        NavigationStack {
            ScrollView {
                content().padding(.horizontal, 16).padding(.vertical, 12)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { detailsHeight = $0 }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if access?.hasAccess(to: .premium) == true {
                    actions.padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial)
                        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { actionsHeight = $0 }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .containerBackground(.thinMaterial, for: .navigation)
        }
        .presentationBackground(.clear)
        .presentationDragIndicator(.visible)
        .presentationDetents([.height(detailsHeight + actionsHeight + 74), .large])
    }

    private func addAll(for user: String) {
        guard !picks.isEmpty, picks.count == expected,
              !WatchlistStore.shared.containsAll(picks.map(\.id), for: user) else { return }
        WatchlistAction.apply(picks, user: user, rowY: buttonY, analyticsSource: "outliers")
        dismiss()
    }

    @ViewBuilder private var actions: some View {
        if let saveTicket {
            Label("Save to Watchlist", systemImage: "bolt.fill")
                .font(.headline).foregroundStyle(Color.appPrimary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .sameGameSave(saveButton: true, pick: saveTicket)
        } else {
            let user = WatchlistStore.user(auth)
            let saved = WatchlistStore.shared.containsAll(picks.map(\.id), for: user)
            let complete = !picks.isEmpty && picks.count == expected
            VStack(spacing: 8) {
                if !complete {
                    Text("A selection or game time is unavailable.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if picks.count > 1 {
                    Text("\(picks.count) selections · Saved individually")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    addAll(for: user)
                } label: {
                    Label(saved && complete ? "Added to Watchlist" : "Add all to Watchlist",
                          systemImage: saved && complete ? "checkmark" : "bolt.fill")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .tint(Color.appPrimary).foregroundStyle(.black)
                .disabled(saved || !complete)
                .accessibilityIdentifier("outliers.addAll")
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midY } action: { buttonY = $0 }
            }
        }
    }
}

/// Watchlist uses the same identities as Feed. Never infer a side from the
/// historical trend, which may be about a coach or a referee.
@MainActor enum OutlierSelection {
    private static func validTime(_ time: String) -> Bool {
        if HomeFeedFormat.instant(time) != nil { return true }
        // Some slates supply only the official game date.
        return time.count == 10 && (try? Date(time + "T00:00:00Z", strategy: .iso8601)) != nil
    }

    static func pick(_ leg: ParlayLeg) -> WatchlistPick? {
        let sport: GamesStore.Sport = leg.sport == .mlb ? .mlb : .nfl
        guard let time = leg.gameTimeEt, validTime(time) else { return nil }
        if leg.kind == .prop {
            guard let player = leg.fullPlayerName, let over = leg.propOver else { return nil }
            let label = sport == .mlb ? MLBPlayerProps.marketLabel(leg.marketKey) : NFLPlayerProps.marketLabel(leg.marketKey)
            return .playerProp(sport: sport, gameID: leg.gameKey, matchup: leg.matchupLabel,
                               date: time, time: time, player: player, market: leg.marketKey, label: label,
                               side: over ? .over : .under, line: leg.propLine, odds: leg.odds, game: nil)
        }
        let teams = leg.matchupLabel.components(separatedBy: " @ ")
        guard teams.count == 2 else { return nil }
        return teamPick(sport, leg.gameKey, time, teams[0], teams[1], leg.marketKey,
                        leg.backedTeamAbbr, leg.totalsSide, leg.teamLine, leg.odds)
    }

    static func pick(_ card: OutliersTrendsCard, _ quote: OutliersTrendsBettingLine,
                     _ league: OutliersTrendsSport, _ game: OutliersTrendsGame?) -> WatchlistPick? {
        guard let game, game.id == card.gameId, let time = game.kickoff, validTime(time),
              let sport = GamesStore.Sport(rawValue: league == .ncaaf ? "cfb" : league.rawValue) else { return nil }
        let text = quote.lineText.replacingOccurrences(of: "−", with: "-").lowercased()
        let tokens = (quote.label.lowercased() + " " + text).split(whereSeparator: { !$0.isLetter })
        let over = tokens.contains("over") || tokens.contains("yes")
        let under = tokens.contains("under") || tokens.contains("no")
        let direction = over == under ? nil : (over ? "over" : "under")
        let numbers = text.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        let line = numbers.count == 1 ? numbers[0] : (text.uppercased() == "PK" ? 0 : nil)
        let odds = WatchlistPick.price(quote.oddsText)
        if card.subjectKind == .player {
            guard let direction else { return nil }
            return .playerProp(sport: sport, gameID: game.id, matchup: game.label, date: time, time: time,
                               player: card.subjectName, market: card.marketKey, label: card.betTypeLabel,
                               side: direction == "over" ? .over : .under, line: line, odds: odds, game: nil)
        }
        var team = quote.teamAbbr ?? card.teamAbbr
        if team == game.awayTeam { team = game.awayAb }
        if team == game.homeTeam { team = game.homeAb }
        return teamPick(sport, game.id, time, game.awayAb, game.homeAb, card.marketKey,
                        team, direction, line, odds)
    }

    private static func teamPick(_ sport: GamesStore.Sport, _ id: String, _ time: String,
                                 _ away: String, _ home: String, _ key: String, _ team: String?,
                                 _ direction: String?, _ line: Double?, _ odds: Int?) -> WatchlistPick? {
        guard !away.isEmpty, !home.isEmpty, away != home, time.count >= 10 else { return nil }
        let qualifier = key.hasPrefix("f5_") ? "1st 5" : key.hasPrefix("h1_") ? "1st Half" : nil
        let market: WatchlistPick.Market
        let side: WatchlistPick.Side
        let title: String
        switch key {
        case "total", "h1_total", "ou", "f5_ou", "team_total":
            guard let line, let direction, ["over", "under"].contains(direction) else { return nil }
            market = .total
            side = direction == "over" ? .over : .under
            title = "\(direction.capitalized) \(HomeFeedFormat.number(line))"
        case "moneyline", "ml", "f5_ml", "h1_ml", "spread", "rl", "f5_rl", "h1_spread":
            guard let team = team?.uppercased(), [away.uppercased(), home.uppercased()].contains(team) else { return nil }
            side = team == away.uppercased() ? .away : .home
            if key == "moneyline" || key.hasSuffix("ml") {
                market = .moneyline
                title = "\(team) ML"
            } else {
                guard let line else { return nil }
                market = .spread
                title = "\(team) \(line > 0 ? "+" : "")\(HomeFeedFormat.number(line))"
            }
        default: return nil
        }
        var prefix = qualifier
        if key == "team_total" {
            guard let team, [home, away].contains(team) else { return nil }
            prefix = "\(team) Team Total"
        }
        return .matchupPick(sport, id: id, date: time, time: time, away: away, home: home,
                            awayCode: away, homeCode: home, market: market, side: side,
                            line: line, title: title, odds: odds, qualifier: prefix)
    }
}
