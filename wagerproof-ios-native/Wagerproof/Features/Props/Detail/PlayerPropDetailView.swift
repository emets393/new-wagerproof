import SwiftUI
import WagerproofModels
import WagerproofDesign
import WagerproofStores

/// MLB markets retain their independent selected lines as the player scrolls.
struct PlayerPropDetailView: View {
    @Environment(AchievementsStore.self) private var achievements
    let selection: PlayerPropSelection

    /// Per-market selected line (lazily falls back to each market's fair line).
    @State private var selectedLines: [String: Double] = [:]
    /// Market currently in view — driven by scroll-spy or a picker tap.
    @State private var activeMarket: String
    /// Keep only one market’s line selector open at a time.
    @State private var lineExpanded = false
    init(selection: PlayerPropSelection, initialLine: Double? = nil) {
        self.selection = selection
        let preferred = selection.preferredMarket
        let firstRow = preferred.flatMap { m in selection.props.first { $0.market == m } }
            ?? selection.props.first
        let firstMarket = firstRow?.market ?? ""
        _activeMarket = State(initialValue: firstMarket)
        var seed: [String: Double] = [:]
        if let firstRow, let initialLine, firstRow.lines.contains(where: { $0.line == initialLine }) {
            seed[firstMarket] = initialLine
        }
        _selectedLines = State(initialValue: seed)
    }

    private var markets: [MLBPlayerPropRow] {
        let key = selection.preferredMarket
        return selection.props.filter { $0.market == key } + selection.props.filter { $0.market != key }
    }

    private var teamColor: Color { Color(hex: Int(MLBTeams.colors(for: selection.teamName).primary)) }
    private var oppColor: Color { Color(hex: Int(MLBTeams.colors(for: selection.opponentName).primary)) }

    var body: some View {
        TieredAccessGate(minimum: .premium, title: "Player Props") { tierContent }
    }

    @ViewBuilder
    private var tierContent: some View {
        PropDetailPage(name: selection.playerName,
                       subtitle: [selection.teamAbbr + " vs " + selection.opponentAbbr,
                                  MLBFormatting.gameTime(selection.gameTimeEt), subtitle]
                           .filter { !$0.isEmpty && $0 != "TBD" }.joined(separator: " · "),
                       team: teamColor, opponent: oppColor,
                       markets: markets.map { PropMarketOption(id: $0.market, label: MLBPlayerProps.marketLabel($0.market)) },
                       selected: $activeMarket, onScroll: collapseLineIfExpanded) { size in
            PlayerHeadshot(playerId: selection.playerId, size: size)
        } content: { key in
            if let row = markets.first(where: { $0.market == key }) {
                marketWidget(row)
            }
        }

        .task { if !selection.props.isEmpty { await achievements.record(.props) } }
    }

    private func line(for market: String) -> Double {
        if let l = selectedLines[market] { return l }
        guard let row = markets.first(where: { $0.market == market }),
              let dl = MLBPlayerProps.defaultLine(row.lines) else { return 0 }
        return dl
    }

    private func collapseLineIfExpanded() {
        guard lineExpanded else { return }
        lineExpanded = false
    }

    // MARK: - Market cards

    @ViewBuilder
    private func marketWidget(_ row: MLBPlayerPropRow) -> some View {
        let l = line(for: row.market)
        if let c = MLBPlayerProps.computePropAtLine(row, line: l) {
            PropMarketWidget(label: MLBPlayerProps.marketLabel(row.market), values: c.chartGames.map(\.value),
                             threshold: c.line) {
                PropPrices(sport: .mlb, player: selection.playerName, playerID: String(selection.playerId),
                           gameID: String(selection.gamePk), team: selection.teamAbbr, opponent: selection.opponentAbbr,
                           date: selection.officialDate, time: selection.gameTimeEt, market: row.market,
                           label: MLBPlayerProps.marketLabel(row.market), line: c.line, over: c.overOdds, under: c.underOdds)
                if row.lines.count > 1 {
                    PropLineScrubber(lines: row.lines,
                                     selectedLine: Binding(get: { line(for: row.market) }, set: { selectedLines[row.market] = $0 }),
                                     isExpanded: Binding(get: { lineExpanded && activeMarket == row.market },
                                                         set: { activeMarket = row.market; lineExpanded = $0 }))
                }
            } analysis: {
                PropSection(title: "Recent Games", help: "Each bar shows one game against the selected line. Use the line selector above the chart to compare available thresholds.",
                            headline: MLBPlayerProps.buildVerdict(row, c)) {
                    RecentPropBarChart(bars: c.chartGames, line: l)
                }
                PropSection(title: "Situations", help: "These splits show how often the player cleared the selected line under different conditions. Smaller samples can be less reliable.") {
                    PropContextTiles(row: row, computed: c)
                }
            }
        } else {
            Text("No posted line for " + MLBPlayerProps.marketLabel(row.market)).padding(.vertical)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let pos = selection.position, !pos.isEmpty { parts.append(pos) }
        if let side = selection.batSide, !side.isEmpty { parts.append(side) }
        if !selection.isPitcher {
            parts.append("vs \(selection.opposingStarterName) (\(selection.opposingStarterHand)HP)")
        }
        if let meta = MLBPitcherArchetypes.displayMeta(selection.opposingArchetypeName), !selection.isPitcher {
            parts.append("\(meta.icon) \(meta.label)")
        }
        return parts.joined(separator: " · ")
    }
}
