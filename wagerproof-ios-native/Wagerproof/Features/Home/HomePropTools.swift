import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// The props tools, shown above the list while Home's Props filter is on. Each
/// appears only for a league in view, and only once it has something to open.
struct HomePropTools: View {
    let sports: [GamesStore.Sport]
    let nflBoard: NflPropBoardStore
    let bestPicks: MLBPlayerPropPicksStore
    let parlays: ParlayGodStore?
    let onOpenBestPicks: () -> Void

    @State private var showCheatSheet = false
    @State private var showRecord = false

    private var hasFootballTools: Bool { sports.contains(.nfl) && !(nflBoard.cheat.isEmpty && nflBoard.ledger.isEmpty) }

    private var isEmpty: Bool { !sports.contains(.mlb) && !hasFootballTools && visibleParlaySports.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if sports.contains(.mlb) {
                MLBBestPicksBanner(store: bestPicks, onTap: onOpenBestPicks)
            }
            if hasFootballTools {
                HStack(spacing: 8) {
                    if !nflBoard.cheat.isEmpty { tool("NFL cheat sheet", "list.clipboard") { showCheatSheet = true } }
                    if !nflBoard.ledger.isEmpty { tool("Spotlight record", "trophy") { showRecord = true } }
                }
            }
            if let parlays {
                ForEach(visibleParlaySports, id: \.self) { sport in
                    ParlayGodRail(
                        title: "Props Cheats", icon: "scope", tickets: parlays.propsTickets(for: sport), isLoading: false,
                        sports: parlays.propsSports(for: sport), bleedInset: 16
                    )
                }
            }
        }
        .padding(.vertical, isEmpty ? 0 : 8)
        .fullScreenCover(isPresented: $showCheatSheet) { NflCheatSheetView(rows: nflBoard.cheat, trenches: nflBoard.trenches) }
        .fullScreenCover(isPresented: $showRecord) { NflSpotlightRecordView(rows: nflBoard.ledger) }
    }

    /// Leagues with tickets. An empty rail would be a gap in the feed.
    private var visibleParlaySports: [ParlaySport] {
        guard let parlays else { return [] }
        var seen = Set<String>()
        // Leagues that are live together share one set of tickets.
        return ([sports.contains(.nfl) ? .nfl : nil, sports.contains(.mlb) ? .mlb : nil] as [ParlaySport?]).compactMap { $0 }.filter { sport in
            let tickets = parlays.propsTickets(for: sport)
            return !tickets.isEmpty && seen.insert(tickets.map(\.id).joined(separator: "|")).inserted
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.appTextPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
