import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// Both feeds put their view menu inside the same horizontally scrolling row.
/// The scroll container owns pinning so the controls follow the large title on pull-down.
struct FeedControls<Sort: View, Modes: View, Pills: View>: View {
    let namespace: String
    let placeholder: String
    let searchLabel: String
    @Binding var query: String
    @FocusState.Binding var searchFocused: Bool
    let modeTitle: String
    var showsSort = true
    @ViewBuilder let sort: () -> Sort
    @ViewBuilder let modes: () -> Modes
    @ViewBuilder let pills: () -> Pills

    var body: some View {
        VStack(spacing: 4) {
            searchField.padding(.horizontal, 15)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    modeMenu
                    pills()
                }
                .padding(.horizontal, 14)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(searchFocused ? Color.appPrimary : Color.appTextMuted)
            TextField(placeholder, text: $query)
                .font(.system(size: 15))
                .foregroundStyle(Color.appTextPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .accessibilityLabel(searchLabel)
                .accessibilityIdentifier("\(namespace).search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.appTextMuted).frame(width: 30, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
            if showsSort {
                Rectangle().fill(Color.appBorder).frame(width: 1, height: 20)
                sort()
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 5)
        .frame(height: 44)
        .liquidGlassBackground(in: Capsule())
    }

    private var modeMenu: some View {
        Menu {
            modes()
        } label: {
            HStack(spacing: 6) {
                Text(modeTitle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.appTextPrimary)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .liquidGlassBackground(in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("View")
        .accessibilityValue(modeTitle)
        .accessibilityIdentifier("\(namespace).mode")
    }
}

struct FeedSortIcon: View {
    let active: Bool
    var body: some View {
        Image(systemName: "arrow.up.arrow.down")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(active ? Color.appPrimary : Color.appTextSecondary)
            .frame(width: 34, height: 44)
            .contentShape(Rectangle())
    }
}

struct FeedFilterPill: View {
    let identifier: String
    let title: String
    let isOn: Bool
    var isAll = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(isOn ? Color.appSurface : Color.appTextPrimary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .liquidGlassBackground(in: Capsule(), tint: isOn ? (isAll ? Color.appTextPrimary : Color.appPrimary) : .clear)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// Search, sorting and the single row of pills. The view-mode pill scrolls
/// with the other filters. A pill is offered only when the board has
/// something for it, so none of them can lead to an empty list by itself.
struct HomeFeedHeader: View {
    @Bindable var feed: HomeFeedStore
    let agentCount: Int
    /// Sports with games loaded. Matchups can show a league that has no picks.
    let gameSports: [GamesStore.Sport]
    let onSort: () -> Void
    @FocusState.Binding var searchFocused: Bool

    var body: some View {
        FeedControls(namespace: "home", placeholder: "Search teams, players…",
                     searchLabel: "Search picks and matchups", query: $feed.filter.query,
                     searchFocused: $searchFocused, modeTitle: feed.mode.label) {
            Button(action: onSort) { FeedSortIcon(active: feed.filter.sort != .forYou) }
                .buttonStyle(.plain)
                .accessibilityLabel("Sort and filter")
                .accessibilityIdentifier("home.sort")
        } modes: {
            Picker("View feed", selection: $feed.mode) {
                Label("Picks", systemImage: "list.bullet").tag(HomeFeedStore.Mode.picks)
                Label("Matchups", systemImage: "rectangle.grid.1x2").tag(HomeFeedStore.Mode.matchups)
            }
        } pills: {
            pills
        }
        .sensoryFeedback(.selection, trigger: feed.filter)
        .sensoryFeedback(.selection, trigger: feed.mode)
    }

    // MARK: - Pills

    private struct Pill: Identifiable {
        let id: String
        let title: String
        let isOn: Bool
        let action: () -> Void
    }

    @ViewBuilder
    private var pills: some View {
        pill(Pill(id: "all", title: "All", isOn: !feed.filter.hasPill) {
            let query = feed.filter.query, sort = feed.filter.sort
            feed.filter.clear()
            feed.filter.query = query
            feed.filter.sort = sort
        }, isAll: true)
        // Active pills move next to All so the current filter is always visible.
        let all = allPills
        ForEach(all.filter(\.isOn) + all.filter { !$0.isOn }) { pill($0) }
    }

    private var allPills: [Pill] {
        var out: [Pill] = []
        let filter = feed.filter
        if feed.hasProps || filter.kind != nil {
            out.append(Pill(id: "games", title: "Games", isOn: filter.kind == .game) {
                feed.filter.toggle(kind: .game)
            })
        }
        // Always offered: on a plan without props it leads to the gate.
        out.append(Pill(id: "props", title: "Props", isOn: filter.kind == .prop) { feed.filter.toggle(kind: .prop) })
        if filter.signalsOnly || (filter.kind == .prop && feed.propSlate.hasSignals) {
            out.append(Pill(id: "signals", title: "Signals", isOn: filter.signalsOnly) { feed.filter.signalsOnly.toggle() })
        }
        if agentCount > 0 {
            out.append(Pill(id: "mine", title: "My agents", isOn: filter.minimumAgents == 1) {
                feed.filter.minimumAgents = filter.minimumAgents == 1 ? 0 : 1
            })
        }
        let sports = GamesStore.Sport.displayOrder().filter { feed.sports.contains($0) || gameSports.contains($0) || filter.sport == $0 }
        for sport in sports {
            out.append(Pill(id: sport.rawValue, title: sport.label, isOn: filter.sport == sport) {
                feed.filter.sport = filter.sport == sport ? nil : sport
            })
        }
        if agentCount > 1 {
            out.append(Pill(id: "agree", title: "2+ agree", isOn: filter.minimumAgents == 2) {
                feed.filter.minimumAgents = filter.minimumAgents == 2 ? 0 : 2
            })
        }
        for option in HomeMarketOption.all(in: feed) {
            out.append(Pill(id: "market-\(option.id)", title: option.title, isOn: filter.market == option.filter) {
                feed.filter.toggle(market: option.filter)
            })
        }
        return out
    }

    private func pill(_ pill: Pill, isAll: Bool = false) -> some View {
        FeedFilterPill(identifier: "home.pill.\(pill.id)", title: pill.title, isOn: pill.isOn,
                       isAll: isAll, action: pill.action)
    }
}

/// Game markets plus every prop market currently on the board.
struct HomeMarketOption: Identifiable {
    let id: String
    let title: String
    let filter: HomeFeedFilter.MarketFilter

    @MainActor
    static func all(in feed: HomeFeedStore) -> [HomeMarketOption] {
        let games = feed.gameMarkets.map { market in
            HomeMarketOption(id: market.rawValue, title: title(market), filter: .game(market))
        }
        let props = feed.propSlate.markets.map { HomeMarketOption(id: $0.key, title: $0.label, filter: .prop($0.key)) }
        // Whichever kind is being browsed has its markets first.
        return feed.filter.kind == .prop ? props + games : games + props
    }

    private static func title(_ market: HomePick.Market) -> String {
        switch market {
        case .spread: return "Spread"
        case .total: return "Game total"
        case .moneyline: return "Moneyline"
        case .prop: return "Props"
        }
    }
}

/// Sort order and pick types.
struct HomeSortSheet: View {
    @Bindable var feed: HomeFeedStore
    @Bindable var games: GamesStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if feed.mode == .picks {
                    Section {
                        option("For you", feed.filter.sort == .forYou) { feed.filter.sort = .forYou }
                        option("Most agents first", feed.filter.sort == .mostAgents) { feed.filter.sort = .mostAgents }
                        option("Starting soon", feed.filter.sort == .startingSoon) { feed.filter.sort = .startingSoon }
                    } header: {
                        Text("Sort")
                    } footer: {
                        Text("For you puts picks your agents made first, then picks furthest from the market, then games starting soon. Extra picks from one game move down the list.")
                    }
                } else {
                    Section("Sort matchups") {
                        ForEach(matchupSorts, id: \.mode) { choice in
                            option(choice.label, matchupSort == choice.mode) {
                                for sport in GamesStore.Sport.allCases { games.sortModes[sport] = choice.mode }
                            }
                        }
                    }
                }
                let markets = HomeMarketOption.all(in: feed)
                if !markets.isEmpty {
                    Section("Pick types") {
                        ForEach(markets) { market in
                            option(market.title, feed.filter.market == market.filter) {
                                feed.filter.toggle(market: market.filter)
                            }
                        }
                    }
                }
                if feed.filter.isNarrowed || feed.filter.sort != .forYou {
                    Section { Button("Reset filters", role: .destructive) { feed.filter.clear() } }
                }
            }
            .tint(Color.appTextPrimary)
            .navigationTitle("Sort and filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Color.appPrimary) } }
        }
        .presentationDetents([.medium, .large])
    }

    /// Baseball has no spread model; its list falls back to the moneyline edge.
    private var matchupSorts: [(mode: GamesStore.SortMode, label: String)] {
        [(.time, "Time"), (.ml, "Moneyline value"), (.spread, "Spread value"), (.ou, "O/U value"), (.signals, "Signals")]
    }

    private var matchupSort: GamesStore.SortMode { games.sortModes[feed.filter.sport ?? .nfl] ?? .time }

    private func option(_ title: String, _ isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Color.appTextPrimary)
                Spacer()
                if isOn { Image(systemName: "checkmark").foregroundStyle(Color.appPrimary).fontWeight(.semibold) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
