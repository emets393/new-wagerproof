import SwiftUI
import WagerproofModels
import WagerproofDesign
import WagerproofStores

/// MLB markets retain their independent selected lines as the player scrolls.
struct PlayerPropDetailView: View {
    @Environment(AchievementsStore.self) private var achievements
    let selection: PlayerPropSelection

    let initialLine: Double?
    /// Market currently in view — driven by scroll-spy or a picker tap.
    @State private var activeMarket: String
    init(selection: PlayerPropSelection, initialLine: Double? = nil) {
        self.selection = selection
        let preferred = selection.preferredMarket
        let firstRow = preferred.flatMap { m in selection.props.first { $0.market == m } }
            ?? selection.props.first
        let firstMarket = firstRow?.market ?? ""
        _activeMarket = State(initialValue: firstMarket)
        self.initialLine = initialLine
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
                       selected: $activeMarket) { size in
            PlayerHeadshot(playerId: selection.playerId, size: size)
        } content: { key in
            if let row = markets.first(where: { $0.market == key }) {
                marketWidget(row)
            }
        }

        .task { if !selection.props.isEmpty { await achievements.record(.props) } }
    }

    // MARK: - Market cards

    @ViewBuilder
    private func marketWidget(_ row: MLBPlayerPropRow) -> some View {
        let seed = row.market == markets.first?.market ? initialLine : nil
        let original = row.lines.first { $0.line == seed }?.line ?? MLBPlayerProps.defaultLine(row.lines)
        if let l = original, let c = MLBPlayerProps.computePropAtLine(row, line: l) {
            PropMarketWidget(label: MLBPlayerProps.marketLabel(row.market), values: c.chartGames.map(\.value),
                             threshold: c.line,
                             overs: row.lines.compactMap { PropLinePrice(line: $0.line, odds: $0.over) },
                             unders: row.lines.compactMap { PropLinePrice(line: $0.line, odds: $0.under) },
                             analyzesAlternates: true) { adjustment, scrubber in
                PropPrices(sport: .mlb, player: selection.playerName, playerID: String(selection.playerId),
                           gameID: String(selection.gamePk), team: selection.teamAbbr, opponent: selection.opponentAbbr,
                           date: selection.officialDate, time: selection.gameTimeEt, market: row.market,
                           label: MLBPlayerProps.marketLabel(row.market), postedLine: c.line, adjustment: adjustment, scrubber: scrubber, over: c.overOdds, under: c.underOdds)
            } analysis: { alternate in
                let result = alternate.flatMap { MLBPlayerProps.computePropAtLine(row, line: $0) } ?? c
                PropSection(title: "Recent Games", help: "Each bar shows one game against the selected line. Use the line selector above the chart to compare available thresholds.",
                            headline: MLBPlayerProps.buildVerdict(row, result)) {
                    RecentPropBarChart(bars: result.chartGames, line: result.line)
                }
                PropSection(title: "Situations", help: "These splits show how often the player cleared the selected line under different conditions. Smaller samples can be less reliable.") {
                    PropContextTiles(row: row, computed: result)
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
