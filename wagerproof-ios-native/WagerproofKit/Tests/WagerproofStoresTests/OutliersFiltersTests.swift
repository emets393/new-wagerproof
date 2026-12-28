#if DEBUG
import XCTest
import WagerproofModels
import WagerproofStores

@MainActor
final class OutliersFiltersTests: XCTestCase {
    func testFilteringCanReachBeyondTheCarouselLimit() {
        let game = OutliersTrendsGame(id: "game", season: 2026, week: 16, awayAb: "DET", homeAb: "MIN",
                                     awayTeam: "Detroit Lions", homeTeam: "Minnesota Vikings",
                                     fgSpreadClose: nil, fgTotalClose: nil, kickoff: nil, slot: nil, assignedReferee: nil)
        let cards = (0...OutliersTrendsStore.sectionCardCap).map { i in
            OutliersTrendsCard(id: "\(i)", gameId: game.id, matchupLabel: "DET @ MIN",
                               subjectKind: .player, subjectName: "Player \(i)", subjectDetail: nil,
                               teamAbbr: "DET", playerId: "\(i)", marketKey: "player_receptions",
                               betTypeLabel: "Receptions", trendValue: 0.9, trendSampleN: 10,
                               lineContext: nil, bettingLines: [.init(id: "line", label: "Over", lineText: "3.5")],
                               rows: [.init(id: "r", text: "Over", coverageNote: nil, dominantPct: 0.9, sampleN: 10)])
        }
        let store = OutliersTrendsStore()
        store.debugSet(games: [game], cards: cards)
        XCTAssertEqual(store.marketSections.first?.cards.count, cards.count)
        store.subject = .teams
        XCTAssertTrue(store.marketSections.isEmpty)
        store.subject = .players
        store.matchupFilter = .game(id: "other")
        XCTAssertTrue(store.marketSections.isEmpty)
        store.matchupFilter = .allGames
        XCTAssertEqual(store.marketSections.first?.cards.count, cards.count)
    }
}
#endif
