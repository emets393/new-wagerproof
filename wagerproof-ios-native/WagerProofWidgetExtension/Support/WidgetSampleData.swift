import Foundation
import WagerproofModels

/// Made-up rows for widget placeholders, the iOS widget picker and the in-app
/// gallery when the user has nothing of their own yet. The gallery labels them
/// as an example, and a placed widget never falls back to them.
///
/// Computed, not stored: their dates have to stay in the future.
enum WidgetSampleData {
    private static var tonight: Date { Date().addingTimeInterval(5 * 3600) }
    private static var today: String { WidgetClock.easternDay(Date()) }

    static var picks: [PicksWidgetItem] {
        func pick(
            _ id: Int, _ sport: String, _ matchup: String, _ title: String, _ mark: PicksWidgetItem.Mark, _ price: String,
            _ highlight: String, _ detail: String, _ agents: [PicksWidgetAgent] = []
        ) -> PicksWidgetItem {
            PicksWidgetItem(
                id: "sample-\(id)", sport: sport, matchup: matchup, title: title, mark: mark, price: price,
                startsAt: tonight.addingTimeInterval(Double(id) * 1800), dateKey: today,
                reasonHighlight: highlight, reasonDetail: detail, agents: agents, url: "wagerproof://feed"
            )
        }
        let green = PicksWidgetAgent(color: "#22c55e", spriteIndex: 4)
        let blue = PicksWidgetAgent(color: "#3b82f6", spriteIndex: 2)
        let amber = PicksWidgetAgent(color: "#f59e0b", spriteIndex: 6)
        return [
            pick(0, "NBA", "BOS @ MIA", "Celtics −3.5", .spread, "−110", "3.5 pts", "model edge", [green, blue]),
            pick(1, "NFL", "BUF @ KC", "Under 47.5", .under, "−105", "44.1", "projected total", [amber]),
            pick(2, "CFB", "UGA @ ALA", "Georgia ML", .moneyline, "+120", "52%", "model win chance"),
            pick(3, "NCAAB", "DUKE @ UNC", "Over 151.5", .over, "−110", "155.8", "projected total", [blue]),
            pick(4, "NBA", "LAL @ DEN", "Lakers +6.5", .spread, "−108", "2 pts", "model edge"),
        ]
    }

    static var topAgents: [TopAgentWidgetData] {
        func open(_ id: String, _ sport: String, _ matchup: String, _ selection: String, _ odds: String) -> AgentPickForWidget {
            AgentPickForWidget(id: id, sport: sport, matchup: matchup, pickSelection: selection, odds: odds, gameDate: today)
        }
        return [
            TopAgentWidgetData(
                agentId: "sample-a1", agentName: "Sharp Edge", agentEmoji: "", agentColor: "#22c55e", isFavorite: true,
                netUnits: 8.4, winRate: 0.61, currentStreak: 4, record: "28-18",
                picks: [open("p1", "nba", "BOS @ MIA", "Celtics −3.5", "−110")],
                spriteIndex: 4, form: [0, 1, 0, 1, 1, 2, 4, 5]
            ),
            TopAgentWidgetData(
                agentId: "sample-a2", agentName: "Line Hunter", agentEmoji: "", agentColor: "#3b82f6", isFavorite: false,
                netUnits: 6.1, winRate: 0.57, currentStreak: 2, record: "24-18",
                picks: [open("p2", "ncaab", "DUKE @ UNC", "Over 151.5", "−110")],
                spriteIndex: 2, form: [0, -1, 0, 1, 1, 0, 2, 3]
            ),
            TopAgentWidgetData(
                agentId: "sample-a3", agentName: "Market Fade", agentEmoji: "", agentColor: "#f59e0b", isFavorite: false,
                netUnits: -1.2, winRate: 0.5, currentStreak: -2, record: "17-17",
                picks: [open("p3", "nfl", "BUF @ KC", "Under 47.5", "−105")],
                spriteIndex: 6, form: [0, 1, 2, 1, 1, 0, -1, -2]
            ),
        ]
    }

    static var outlierMarkets: [OutliersWidgetMarketData] {
        func row(
            _ id: Int, _ sport: String, _ matchup: String, _ subject: String, _ line: String, _ odds: String,
            _ hits: Int, _ sample: Int, _ context: String
        ) -> OutliersWidgetItem {
            OutliersWidgetItem(
                id: "sample-o\(id)", sport: sport, matchup: matchup, subject: subject, selection: line, oddsText: odds,
                hitCount: hits, sampleSize: sample, trendText: "\(line.hasPrefix("Over") ? "Over" : "Under") \(hits) of last \(sample) \(context)"
            )
        }
        return [
            OutliersWidgetMarketData(
                id: "total", title: "Total", symbolName: "sum",
                items: [
                    row(1, "nba", "BOS @ MIA", "Boston Celtics", "Over 224.5", "−110", 9, 10, "Away"),
                    row(2, "nfl", "BUF @ KC", "Kansas City Chiefs", "Under 47.5", "−105", 8, 9, "Home"),
                    row(3, "ncaab", "DUKE @ UNC", "North Carolina", "Over 151.5", "−110", 7, 8, "Home"),
                    row(4, "ncaaf", "UGA @ ALA", "Georgia", "Under 52.5", "−112", 6, 7, "As Underdog"),
                    row(5, "nba", "LAL @ DEN", "Denver Nuggets", "Over 231.5", "−108", 8, 10, "As Favorite"),
                ],
                totalCount: 5
            ),
        ]
    }
}
