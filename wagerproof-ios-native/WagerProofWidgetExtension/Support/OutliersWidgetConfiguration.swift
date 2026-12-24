import AppIntents
import WagerproofModels

/// A live Outliers page header exposed in the widget's Edit sheet. Options are
/// read from the same cached payload as the timeline, so new market headers
/// automatically become selectable without an extension update.
struct OutliersMarketEntity: AppEntity, Hashable, Sendable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Outliers Market")
    static var defaultQuery = OutliersMarketQuery()

    let id: String
    let title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }
}

struct OutliersMarketQuery: EntityQuery {
    /// Every id the user has ever chosen resolves, even when that market has no
    /// rows today. Dropping it would clear their choice and silently switch the
    /// widget to a different market.
    func entities(for identifiers: [String]) async throws -> [OutliersMarketEntity] {
        let available = Dictionary(availableMarkets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.map { id in
            available[id] ?? OutliersMarketEntity(id: id, title: OutliersWidgetMarketData.title(forId: id))
        }
    }

    /// No `defaultResult`: an unset market means "whatever is strongest", which
    /// is what a new widget should follow.
    func suggestedEntities() async throws -> [OutliersMarketEntity] {
        availableMarkets
    }

    private var availableMarkets: [OutliersMarketEntity] {
        (WidgetPayloadCache.read()?.outlierMarkets ?? []).map {
            OutliersMarketEntity(id: $0.id, title: $0.title)
        }
    }
}

struct OutliersWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Choose Outliers Market"
    static var description = IntentDescription(
        "Pick one market to follow, such as Parlay God or Moneyline. Leave it empty to follow the strongest one."
    )

    @Parameter(title: "Market")
    var market: OutliersMarketEntity?

    init() {}

    init(market: OutliersMarketEntity?) {
        self.market = market
    }
}
