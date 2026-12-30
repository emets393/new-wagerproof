import XCTest
@testable import WagerproofStores

final class SearchMarketTests: XCTestCase {
    private let line = SearchMarket(.nba("a"), "a", "Nikola Jokić", "player_rebounds", "Rebounds", "NBA · DEN @ LAL", 11.5)

    func testPlayerMarketTokensAndTeam() {
        for q in ["Jokic reb", "rebounds Nikola", "DEN jokic", "jokić 11.5"] {
            XCTAssertEqual(SearchMarket.results([line], query: q, limit: 3).first?.id, "a")
        }
        for q in ["", "Jokic assists", "Jokic 10.5", "Jokic 115", "Jokic 11", "Jokic 1", "DEN NYK"] {
            XCTAssertTrue(SearchMarket.results([line], query: q, limit: 3).isEmpty)
        }
    }

    func testNameMatchesOutrankTeamBeforeLimit() {
        let other = SearchMarket(.nba("b"), "b", "Player", "player_points", "Points", "NBA · DEN @ LAL", 17.5)
        let named = SearchMarket(.nba("c"), "c", "Deni Avdija", "player_points", "Points", "NBA · POR @ LAL", 16.5)
        XCTAssertEqual(SearchMarket.results([other, named], query: "den", limit: 1).first?.id, "c")
    }

    func testQueryAliases() {
        let names = ["A.J. Brown", "Ja’Marr Chase", "Josh Allen"]
        let rows = names.map { SearchMarket(.nfl($0), $0, $0, "player_pass_yds", "Pass Yards", "NFL", 10.5, aliases: "Kansas City Chiefs") }
        for q in ["AJ Brown", "Jamarr vs Chiefs", "Allen passing yards"] {
            XCTAssertEqual(SearchMarket.results(rows, query: q, limit: 3).count, 1)
        }
    }
}
