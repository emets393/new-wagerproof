import Foundation
import WagerproofModels

/// Builds the shared payload used by the configurable Top Outliers widget.
/// Network and CPU-heavy trend engines stay in the main app; the extension
/// only decodes this compact projection from the App Group.
public enum OutliersWidgetService {
    public struct Snapshot: Sendable {
        /// Nil means the legacy alert fetch failed and last-known-good data
        /// should be preserved. An empty array means it succeeded with no hits.
        public let alerts: [OutlierAlertForWidget]?
        /// Nil means every trends source failed. Each successful source may
        /// legitimately contribute zero current market groups.
        public let markets: [OutliersWidgetMarketData]?
    }

    private struct TrendMarketSource: Sendable {
        let sport: OutliersTrendsSport
        var sections: [OutliersTrendsMarketSection] = []
        /// Kickoff by game id, so a row can leave the widget when its game starts.
        var kickoffs: [String: String] = [:]
        /// Nil when the read failed. Only MLB and NFL field Parlay God legs.
        var parlayLegs: [ParlayLeg]?
        let succeeded: Bool
    }

    private struct MarketAccumulator {
        let id: String
        let title: String
        let symbolName: String
        var items: [OutliersWidgetItem]
        var totalCount: Int
    }

    private static let maxLegacyAlerts = 6
    private static let maxPayloadItemsPerMarket = 12

    // MARK: - Public API

    @discardableResult
    public static func sync() async -> [OutlierAlertForWidget] {
        let snapshot = await fetchSnapshot()
        guard snapshot.alerts != nil || snapshot.markets != nil else { return [] }

        var existing = TopAgentsWidgetService.readPayload() ?? WidgetDataPayload.empty()
        if let alerts = snapshot.alerts { existing.topOutliers = alerts }
        if let markets = snapshot.markets { existing.outlierMarkets = markets }
        existing.lastUpdated = Self.nowISO()
        try? TopAgentsWidgetService.writePayload(existing)
        return snapshot.alerts ?? existing.topOutliers
    }

    /// Fetches the legacy value/fade projection and the new configurable
    /// market groups independently. One source failing never erases the other.
    public static func fetchSnapshot() async -> Snapshot {
        async let alertsTask = optionalLegacyAlerts()
        async let marketsTask = optionalMarketGroups()
        return await Snapshot(alerts: alertsTask, markets: marketsTask)
    }

    // MARK: - Legacy alerts

    private static func optionalLegacyAlerts() async -> [OutlierAlertForWidget]? {
        do { return try await fetchLegacyAlerts() }
        catch { return nil }
    }

    private static func fetchLegacyAlerts() async throws -> [OutlierAlertForWidget] {
        let games = try await OutliersService.shared.fetchWeekGames()
        guard !games.isEmpty else { return [] }

        async let valuesTask = OutliersService.shared.fetchValueAlerts(weekGames: games)
        async let fadesTask = OutliersService.shared.fetchFadeAlerts(weekGames: games)
        let (values, fades) = await (valuesTask, fadesTask)
        return Array(
            (values.map(Self.toWidget) + fades.map(Self.toWidget))
                .sorted { $0.confidence > $1.confidence }
                .prefix(maxLegacyAlerts)
        )
    }

    private static func toWidget(_ alert: OutlierValueAlert) -> OutlierAlertForWidget {
        OutlierAlertForWidget(
            id: "value-\(alert.id)",
            kind: .value,
            sport: alert.sport.rawValue,
            awayTeam: alert.awayTeam,
            homeTeam: alert.homeTeam,
            marketType: alert.marketType.rawValue,
            side: alert.side,
            confidence: Int(alert.percentage.rounded()),
            gameTime: alert.game.gameTime
        )
    }

    private static func toWidget(_ alert: OutlierFadeAlert) -> OutlierAlertForWidget {
        OutlierAlertForWidget(
            id: "fade-\(alert.id)",
            kind: .fade,
            sport: alert.sport.rawValue,
            awayTeam: alert.awayTeam,
            homeTeam: alert.homeTeam,
            marketType: alert.pickType.rawValue,
            side: alert.predictedTeam,
            confidence: alert.confidence,
            gameTime: alert.game.gameTime
        )
    }

    // MARK: - Configurable market groups

    private static func optionalMarketGroups() async -> [OutliersWidgetMarketData]? {
        do { return try await fetchMarketGroups() }
        catch { return nil }
    }

    private static func fetchMarketGroups() async throws -> [OutliersWidgetMarketData] {
        let now = Date()
        async let mlbTask = fetchMLBSource()
        async let nflTask = fetchPrecomputedSource(sport: .nfl)
        async let ncaafTask = fetchPrecomputedSource(sport: .ncaaf)
        async let nbaTask = fetchPrecomputedSource(sport: .nba)
        async let ncaabTask = fetchPrecomputedSource(sport: .ncaab)
        async let nflLegsTask = fetchNFLParlayLegs()

        let (mlb, nfl, ncaaf, nba, ncaab, nflLegs) = await (
            mlbTask, nflTask, ncaafTask, nbaTask, ncaabTask, nflLegsTask
        )
        let sources = [nfl, ncaaf, nba, ncaab, mlb]
        guard nflLegs != nil || sources.contains(where: \.succeeded) else {
            throw NSError(
                domain: "Wagerproof.OutliersWidget",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No Outliers market source was available"]
            )
        }
        let cached = TopAgentsWidgetService.readPayload()?.outlierMarkets ?? []

        var groups: [String: MarketAccumulator] = [:]
        var order: [String] = []

        // Parlay God is the first header on the in-app page, so it is also the
        // default widget market whenever qualifying tickets exist. Its slate
        // rail is built from team legs only, so no player props are fetched.
        let tickets = ParlayGodEngine.slateTickets(from: (mlb.parlayLegs ?? []) + (nflLegs ?? []), now: now)
        // Started games go before the cap, or a busy afternoon would fill the
        // payload with rows the widget then hides.
        func hasNotStarted(_ item: OutliersWidgetItem) -> Bool { (item.expiresAt ?? .distantFuture) > now }
        let parlayItems = tickets.compactMap(Self.parlayWidgetItem).filter(hasNotStarted)
        if !parlayItems.isEmpty {
            let id = "parlay-god"
            groups[id] = MarketAccumulator(
                id: id,
                title: "Parlay God",
                symbolName: "bolt.fill",
                items: parlayItems,
                totalCount: parlayItems.count
            )
            order.append(id)
        }

        for source in sources where source.succeeded {
            for section in source.sections {
                let identity = canonicalMarketIdentity(for: section)
                let mapped = section.cards.compactMap {
                    trendWidgetItem($0, sport: source.sport, kickoff: source.kickoffs[$0.gameId])
                }.filter(hasNotStarted)
                guard !mapped.isEmpty else { continue }

                if var existing = groups[identity.id] {
                    existing.items.append(contentsOf: mapped)
                    existing.totalCount += mapped.count
                    groups[identity.id] = existing
                } else {
                    groups[identity.id] = MarketAccumulator(
                        id: identity.id,
                        title: identity.title,
                        symbolName: identity.symbol,
                        items: mapped,
                        totalCount: mapped.count
                    )
                    order.append(identity.id)
                }
            }
        }

        // One league failing must not drop its rows. Keep what was last
        // fetched for it, as long as those games have not started.
        let failed = Set(sources.filter { !$0.succeeded }.map(\.sport.rawValue))
        let parlaysFailed = mlb.parlayLegs == nil || nflLegs == nil
        var carried: [String: Date] = [:]
        for market in cached {
            let isParlay = market.id == "parlay-god"
            guard isParlay ? (parlaysFailed && groups[market.id] == nil) : !failed.isEmpty else { continue }
            // Rows written before expiry dates existed cannot be aged, so they go.
            let kept = market.items.filter { item in
                (isParlay || failed.contains(item.sport)) && (item.expiresAt.map { $0 > now } ?? false)
            }
            guard !kept.isEmpty else { continue }
            var group = groups[market.id] ?? MarketAccumulator(
                id: market.id, title: market.title, symbolName: market.symbolName, items: [], totalCount: 0
            )
            group.items.append(contentsOf: kept)
            group.totalCount += kept.count
            if groups[market.id] == nil {
                if isParlay { order.insert(market.id, at: 0) } else { order.append(market.id) }
            }
            groups[market.id] = group
            carried[market.id] = market.updatedAt ?? .distantPast
        }

        return order.compactMap { id in
            guard var group = groups[id] else { return nil }
            // Tickets keep the in-app rail order. Trends go strongest first.
            if id != "parlay-god" { group.items.sort(by: strongerTrendFirst) }
            return OutliersWidgetMarketData(
                id: group.id,
                title: group.title,
                symbolName: group.symbolName,
                items: Array(group.items.prefix(maxPayloadItemsPerMarket)),
                totalCount: group.totalCount,
                // A market with carried rows is as old as those rows.
                updatedAt: carried[id] ?? now
            )
        }
    }

    private static func fetchMLBSource() async -> TrendMarketSource {
        do {
            let bundle = try await OutliersTrendsService.shared.fetchMLBBundle()
            let cards = MLBTrendsEngine.buildCards(
                bundle: bundle,
                gameFilter: .allGames,
                subject: .teams,
                gameMarket: .all,
                visibleLimit: Int.max
            )
            return TrendMarketSource(
                sport: .mlb,
                sections: OutliersTrendsMarketSection.sections(from: cards, cap: Int.max),
                kickoffs: kickoffs(of: bundle.games),
                parlayLegs: ParlayGodEngine.teamLegs(bundle: bundle),
                succeeded: true
            )
        } catch {
            return TrendMarketSource(sport: .mlb, succeeded: false)
        }
    }

    private static func fetchNFLParlayLegs() async -> [ParlayLeg]? {
        do { return ParlayGodEngine.nflTeamLegs(bundle: try await OutliersTrendsService.shared.fetchNFLBundle()) }
        catch { return nil }
    }

    private static func kickoffs(of games: [OutliersTrendsGame]) -> [String: String] {
        Dictionary(games.compactMap { game in game.kickoff.map { (game.id, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    private static func fetchPrecomputedSource(sport: OutliersTrendsSport) async -> TrendMarketSource {
        // Football and college rows are labelled from these team lists, which
        // the Outliers tab also loads first.
        switch sport {
        case .nfl: await NFLTeamsService.shared.ensureLoaded()
        case .ncaaf: await CFBTeamsService.shared.ensureLoaded()
        case .ncaab:
            await CFBTeamsService.shared.ensureLoaded()
            await NCAABTeamIdentityService.shared.ensureLoaded()
        case .nba, .mlb: break
        }
        do {
            let games = try await OutliersTrendsService.shared.fetchSlateGames(sport: sport)
            guard let first = games.first else {
                return TrendMarketSource(sport: sport, succeeded: true)
            }
            let precomputed = try await OutliersTrendsService.shared.fetchPrecomputedCards(
                sport: sport,
                season: first.season,
                week: first.week
            )
            let cards = NFLTrendsEngine.filterPrecomputedCards(
                precomputed,
                games: games,
                sport: sport,
                gameFilter: .allGames,
                subject: .all,
                gameMarket: .all,
                propMarket: .all,
                includeAllPlayers: true,
                visibleLimit: Int.max
            )
            return TrendMarketSource(
                sport: sport,
                sections: OutliersTrendsMarketSection.sections(from: cards, cap: Int.max),
                kickoffs: kickoffs(of: games),
                succeeded: true
            )
        } catch {
            return TrendMarketSource(sport: sport, succeeded: false)
        }
    }

    /// Internal, not private, so package tests can pin the wording rules.
    static func trendWidgetItem(
        _ card: OutliersTrendsCard,
        sport: OutliersTrendsSport,
        kickoff: String?
    ) -> OutliersWidgetItem? {
        guard let strongest = card.rows.max(by: { lhs, rhs in
            if lhs.dominantPct != rhs.dominantPct { return lhs.dominantPct < rhs.dominantPct }
            return lhs.sampleN < rhs.sampleN
        }), strongest.sampleN > 0 else { return nil }

        // The card shows the percentage separately, and so does the widget.
        let trend = strongest.text.replacingOccurrences(of: #" \(\d{1,3}%\)$"#, with: "", options: .regularExpression)
        let line = bettingLine(for: card, trend: trend)
        let hits = min(
            strongest.sampleN,
            max(0, Int((strongest.dominantPct * Double(strongest.sampleN)).rounded()))
        )

        return OutliersWidgetItem(
            id: "\(sport.rawValue)-\(card.id)",
            sport: sport.rawValue,
            matchup: card.matchupLabel,
            subject: card.subjectName,
            selection: line?.lineText ?? card.lineContext ?? card.betTypeLabel,
            oddsText: line?.oddsText,
            hitCount: hits,
            sampleSize: strongest.sampleN,
            additionalTrendCount: max(0, card.rows.count - 1),
            trendText: trend,
            expiresAt: WidgetClock.expiry(ofKickoff: kickoff)
        )
    }

    /// The posted line to show beside a trend. A totals card carries both an
    /// Over and an Under, and printing the Over next to "Under 8 of last 10"
    /// would state the opposite bet, so only a line that agrees is used.
    private static func bettingLine(for card: OutliersTrendsCard, trend: String) -> OutliersTrendsBettingLine? {
        let words = Set(trend.lowercased().split { !$0.isLetter }.map(String.init))
        if let direction = ["over", "under"].first(where: { words.contains($0) }) {
            return card.bettingLines.first { "\($0.label) \($0.lineText)".lowercased().contains(direction) }
        }
        return card.bettingLines.first { $0.teamAbbr != nil && $0.teamAbbr == card.teamAbbr } ?? card.bettingLines.first
    }

    static func parlayWidgetItem(_ ticket: ParlayTicket) -> OutliersWidgetItem? {
        guard let topLeg = ticket.legs.max(by: { $0.streakN < $1.streakN }) else { return nil }
        // The ticket is dead once its first leg starts.
        let starts = ticket.legs.map { WidgetClock.expiry(ofKickoff: $0.gameTimeEt) }
        return OutliersWidgetItem(
            id: "parlay-\(ticket.id)",
            sport: ticket.sports.map(\.rawValue).joined(separator: "/"),
            matchup: topLeg.matchupLabel,
            subject: ticket.category.title,
            selection: ticket.legs.prefix(3).map(legText).joined(separator: ", "),
            oddsText: ticket.combinedOddsText,
            hitCount: topLeg.streakN,
            sampleSize: topLeg.streakN,
            additionalTrendCount: max(0, ticket.legs.count - 1),
            trendText: topLeg.evidence,
            legCount: ticket.legs.count,
            expiresAt: starts.compactMap { $0 }.min()
        )
    }

    /// `betText` already names a team by its abbreviation ("CWS ML"), so putting
    /// the subject in front read "White Sox CWS ML". A total names the game.
    private static func legText(_ leg: ParlayLeg) -> String {
        guard let team = leg.backedTeamAbbr else { return "\(leg.matchupLabel) \(leg.betText)" }
        return leg.betText.split(separator: " ").map { $0 == team ? leg.subject : String($0) }.joined(separator: " ")
    }

    private static func strongerTrendFirst(_ lhs: OutliersWidgetItem, _ rhs: OutliersWidgetItem) -> Bool {
        let lhsRate = Double(lhs.hitCount) / Double(max(1, lhs.sampleSize))
        let rhsRate = Double(rhs.hitCount) / Double(max(1, rhs.sampleSize))
        if lhsRate != rhsRate { return lhsRate > rhsRate }
        if lhs.sampleSize != rhs.sampleSize { return lhs.sampleSize > rhs.sampleSize }
        return lhs.subject.localizedCaseInsensitiveCompare(rhs.subject) == .orderedAscending
    }

    private static func canonicalMarketIdentity(
        for section: OutliersTrendsMarketSection
    ) -> (id: String, title: String, symbol: String) {
        switch section.marketKey {
        case "moneyline", "ml": return ("moneyline", "Moneyline", "dollarsign.circle.fill")
        case "spread": return ("spread", "Spread", "arrow.left.and.right")
        case "rl": return ("run-line", "Run Line", "arrow.left.and.right")
        case "total", "ou": return ("total", "Total", "sum")
        case "team_total": return ("team-total", "Team Total", "person.2.fill")
        case "h1_spread": return ("first-half-spread", "1H Spread", "clock.fill")
        case "h1_total": return ("first-half-total", "1H Total", "clock.badge.checkmark")
        case "f5_ml": return ("first-five-moneyline", "1st 5 Moneyline", "5.circle.fill")
        case "f5_rl": return ("first-five-run-line", "1st 5 Run Line", "5.circle.fill")
        case "f5_ou": return ("first-five-total", "1st 5 Total", "5.circle.fill")
        case "player_pass_yds": return ("passing-yards", "Passing Yards", "paperplane.fill")
        case "player_pass_tds": return ("passing-tds", "Passing TDs", "trophy.fill")
        case "player_pass_attempts": return ("pass-attempts", "Pass Attempts", "paperplane")
        case "player_pass_completions": return ("completions", "Completions", "checkmark.circle.fill")
        case "player_rush_yds": return ("rushing-yards", "Rushing Yards", "figure.run")
        case "player_rush_attempts": return ("rush-attempts", "Rush Attempts", "figure.run")
        case "player_reception_yds": return ("receiving-yards", "Receiving Yards", "arrow.down.right.circle.fill")
        case "player_receptions": return ("receptions", "Receptions", "hand.raised.fill")
        case "player_anytime_td": return ("anytime-td", "Anytime TD", "figure.run.circle.fill")
        default:
            return (slug(section.marketKey), section.title, "chart.line.uptrend.xyaxis")
        }
    }

    private static func slug(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let scalars = value.lowercased().unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" }
        return String(scalars).split(separator: "-").joined(separator: "-")
    }

    private static func nowISO() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
    }
}
