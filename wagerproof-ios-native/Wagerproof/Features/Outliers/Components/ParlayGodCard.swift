import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// One assembled Parlay God ticket: category header, 3-5 legs (each backed by
/// a 100% streak), combined odds. Compact = fixed-height rail card; expanded =
/// full evidence rows in the detail sheet. Chrome mirrors `OutliersTrendCard`.
struct ParlayGodCard: View {
    enum DisplayMode { case compact, expanded }

    let ticket: ParlayTicket
    var displayMode: DisplayMode = .compact
    /// Matchup-widget cards hide per-leg matchup labels (the game is the context).
    var showsMatchup: Bool = true
    var onOpen: (() -> Void)?

    @ViewBuilder private func ticketTarget<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        if let onOpen {
            Button(action: onOpen) { label().contentShape(Rectangle()) }.buttonStyle(.plain)
        } else {
            label()
        }
    }

    /// Rail cards lock to one height so a carousel reads as a uniform row.
    private let compactCardHeight: CGFloat = 236

    private var isCompact: Bool { displayMode == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ticketTarget { header }
            VStack(alignment: .leading, spacing: isCompact ? 7 : 12) {
                ForEach(ticket.legs) { leg in
                    if let route = PlayerPropRoute(leg) {
                        NavigationLink {
                            RoutedPlayerProp(route: route)
                        } label: {
                            legRow(leg).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Open player prop")
                    } else {
                        ticketTarget { legRow(leg) }
                    }
                }
            }
            if isCompact {
                Spacer(minLength: 0)
            }
            ticketTarget { footer }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: isCompact ? compactCardHeight : nil, alignment: .top)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.appBorder.opacity(0.35), lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: ticket.category.sfSymbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.appPrimary.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(ticket.category.title)
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(Color.appTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if !showsMatchup {
                    Text("\(ticket.legs.count) legs · same game")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.appTextMuted)
                }
            }
            Spacer(minLength: 4)
            // Sport chips — one glyph per contributing sport (merged live
            // slates put several on one card).
            HStack(spacing: -4) {
                ForEach(ticket.sports) { sport in
                    Image(systemName: sport.sfSymbol)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color.appTextSecondary)
                        .frame(width: 17, height: 17)
                        .background(Color.appSurfaceMuted, in: Circle())
                        .overlay(Circle().stroke(Color.appBorder.opacity(0.5), lineWidth: 0.5))
                }
            }
            Text(ticket.combinedOddsText)
                .font(.system(size: 13, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.appPrimary)
                .monospacedDigit()
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.appPrimary.opacity(0.12), in: Capsule())
        }
    }

    // MARK: - Legs

    @ViewBuilder
    private func legRow(_ leg: ParlayLeg) -> some View {
        HStack(alignment: .top, spacing: 8) {
            legAvatar(leg)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(leg.subject)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(leg.betText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                    .lineLimit(isCompact ? 2 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                if !isCompact {
                    Text(expandedEvidence(leg))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.appTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(leg.oddsText)
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.appTextSecondary)
                    .monospacedDigit()
                Text(leg.fractionText)
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.appWin)
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.appWin.opacity(0.12), in: Capsule())
            }
        }
    }

    private func expandedEvidence(_ leg: ParlayLeg) -> String {
        showsMatchup ? "\(leg.evidence) · \(leg.matchupLabel)" : leg.evidence
    }

    @ViewBuilder
    private func legAvatar(_ leg: ParlayLeg) -> some View {
        let size: CGFloat = isCompact ? 22 : 28
        if leg.kind == .prop, let urlString = leg.headshotUrl, let url = URL(string: urlString) {
            // NFL props ship a CDN headshot URL directly.
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.45))
                        .foregroundStyle(Color.appTextMuted)
                }
            }
            .frame(width: size, height: size)
            .background(Color.appSurfaceMuted)
            .clipShape(Circle())
        } else if leg.kind == .prop, let playerId = leg.playerId {
            PlayerHeadshot(playerId: playerId, size: size)
        } else if leg.sport == .nfl {
            let team = leg.teamAbbr ?? leg.subject
            GameCardTeamAvatar(
                teamName: team,
                sport: "nfl",
                size: size,
                colors: NFLTeamColors.colorPair(for: team)
            )
        } else {
            let team = leg.teamAbbr ?? leg.subject
            GameCardTeamAvatar(
                teamName: team,
                sport: "mlb",
                size: size,
                colors: MLBTeamColors.colorPair(for: team)
            )
        }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle()
                .fill(Color.appBorder.opacity(0.35))
                .frame(height: 0.5)
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.appWin)
                Text(
                    showsMatchup
                        ? "Every leg has hit 100% of its sample"
                        : "Every leg must win · tap for full evidence"
                )
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                if isCompact {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.appTextMuted)
                }
            }
            if !isCompact {
                Text("Streaks are historical, not a prediction — sizes vary per leg. Bet responsibly.")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.appTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Matchup widget

/// Same-game parlay digest used inside a matchup's collapsing widget stack.
///
/// The horizontal ticket rail is intentionally the same finite-height surface
/// used elsewhere in the app. It remains cheap for the collapsing parent to
/// measure while the large summary explains what the options mean.
struct MatchupParlaysWidget: View {
    let tickets: [ParlayTicket]
    let onOpen: (ParlayTicket) -> Void

    var body: some View {
        WidgetCollapsingSection(
            title: "Matchup Parlays",
            systemImage: "bolt.fill",
            iconTint: Color.appPrimary,
            accessory: .verdict(
                text: "\(tickets.count) OPTION\(tickets.count == 1 ? "" : "S")",
                tintHex: 0x22C55E
            )
        ) {
            ProContentSection(title: "Matchup Parlays", minHeight: 236, minimumTier: .premium) {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(tickets) { ticket in
                            ParlayGodCard(ticket: ticket, showsMatchup: false) { onOpen(ticket) }
                                .frame(width: 300)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

// MARK: - Shimmer

/// Loading placeholder matching `ParlayGodCard`'s compact geometry, per the
/// house rule that every list skeleton mirrors its parent card.
struct ParlayGodCardShimmer: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                SkeletonBlock(width: 22, height: 22, cornerRadius: 7)
                SkeletonBlock(width: 130, height: 13)
                Spacer(minLength: 4)
                SkeletonBlock(width: 46, height: 18, cornerRadius: 9)
            }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(0..<5, id: \.self) { _ in
                    HStack(spacing: 8) {
                        SkeletonCircle(22)
                        SkeletonBlock(width: 150, height: 11)
                        Spacer(minLength: 4)
                        SkeletonBlock(width: 30, height: 10)
                    }
                }
            }
            Spacer(minLength: 0)
            SkeletonBlock(width: 180, height: 10)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 236, alignment: .top)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.appBorder.opacity(0.35), lineWidth: 0.5)
        )
        .shimmering()
    }
}

// MARK: - Rail

/// Section header + horizontal ticket carousel — the shared Parlay God surface
/// for the Outliers tab, Search, and Home's Props filter ("Props Cheats"). Pro-gated:
/// free users see the rail blurred behind the standard unlock overlay.
struct ParlayGodRail: View {
    let title: String
    let icon: String
    let tickets: [ParlayTicket]
    let isLoading: Bool
    /// Sports feeding this rail — rendered as a right-aligned "Supports"
    /// overlapping-icon cluster in the section header. Empty = no cluster.
    var sports: [ParlaySport] = []
    /// Rails hosted in a padded column bleed edge-to-edge past that inset
    /// (Outliers: Spacing.lg, Props: 12). nil = no bleed (Search's List rows
    /// manage their own margins).
    var bleedInset: CGFloat? = Spacing.lg
    /// Search hosts the rail inside a List `Section` that supplies its own header.
    var showsHeader: Bool = true
    /// When set, an empty (loaded) rail shows this note instead of vanishing —
    /// for hosts where props post each morning and the overnight
    /// gap would otherwise read as a broken section.
    var emptyNote: String? = nil

    @State private var selectedTicket: ParlayTicket?

    private let cardWidth: CGFloat = 300

    var body: some View {
        TieredAccessGate(minimum: .premium, title: "Parlay God") { railContent }
    }

    @ViewBuilder
    private var railContent: some View {
        if tickets.isEmpty && !isLoading {
            if let emptyNote {
                VStack(alignment: .leading, spacing: 10) {
                    if showsHeader {
                        sectionHeader
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.appTextMuted)
                        Text(emptyNote)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.appTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.appBorder.opacity(0.35), lineWidth: 0.5)
                    )
                }
            } else {
                EmptyView()
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if showsHeader {
                    sectionHeader
                }
                ProContentSection(title: title, minHeight: 236, minimumTier: .premium) {
                    carousel
                }
            }
            .sheet(item: $selectedTicket) { ticket in
                ParlayGodDetailSheet(ticket: ticket)
            }
        }
    }

    private var sectionHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
            Text(title)
                .font(.footnote.weight(.semibold))
                .textCase(.uppercase)
            Spacer(minLength: 0)
            if !sports.isEmpty {
                supportsCluster
            }
        }
        .foregroundStyle(.secondary)
    }

    /// "Supports ⚾🏈" — overlapping circular sport icons, ordered per
    /// `ParlaySport.displayOrder`. Tells users the rail pulls from every
    /// sport with Outliers markets, not just the one the page filter shows.
    private var supportsCluster: some View {
        HStack(spacing: 5) {
            Text("Supports")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.appTextMuted)
            HStack(spacing: -5) {
                ForEach(sports) { sport in
                    Image(systemName: sport.sfSymbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.appTextSecondary)
                        .frame(width: 19, height: 19)
                        .background(Color.appSurfaceElevated, in: Circle())
                        .overlay(Circle().stroke(Color.appBorder.opacity(0.6), lineWidth: 0.5))
                }
            }
        }
    }

    @ViewBuilder
    private var carousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                if isLoading && tickets.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in
                        ParlayGodCardShimmer()
                            .frame(width: cardWidth)
                    }
                } else {
                    ForEach(tickets) { ticket in
                        ParlayGodCard(ticket: ticket) { selectedTicket = ticket }
                            .frame(width: cardWidth)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 2)
        }
        // Tickets snap onto the host's gutter instead of stopping mid-card. Search passes
        // bleedInset nil, where inset 0 means "align to the List row's own margin".
        .snappingCardCarousel(inset: bleedInset ?? 0)
        .padding(.horizontal, -(bleedInset ?? 0))
        .scrollDisabled(isLoading && tickets.isEmpty)
    }
}

// MARK: - Detail sheet

/// Expanded ticket in a bottom sheet — same presentation pattern as the
/// Outliers trend detail sheet.
struct ParlayGodDetailSheet: View {
    let ticket: ParlayTicket
    var saveTicket: (@MainActor () -> WatchlistPick?)?
    @Environment(ProAccessStore.self) private var access: ProAccessStore?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack { ticketContent }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
    }

    private var ticketContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Parlay God")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.appTextSecondary)
                        .textCase(.uppercase)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(Color.appTextMuted)
                    }
                    .buttonStyle(.plain)
                }
                ParlayGodCard(ticket: ticket, displayMode: .expanded)
                if let saveTicket, access?.hasAccess(to: .premium) == true {
                    Label("Save to Watchlist", systemImage: "bolt.fill")
                        .font(.subheadline.bold()).foregroundStyle(Color.appPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .sameGameSave(saveButton: true, pick: saveTicket)
                }
            }
            .padding(Spacing.lg)
        }
        .background(Color.appSurface)
    }
}

extension ParlayTicket {
    /// Preserve the displayed ticket as one unit. Team lines and prop direction
    /// come from the engine, never from parsing abbreviated labels.
    func wishlistLegs(sport: ParlaySport, gameID: String, sourceID: String,
                      away: String, home: String) -> [WatchlistPick.SameGameLeg]? {
        guard sports == [sport], !sourceID.isEmpty else { return nil }
        var result: [WatchlistPick.SameGameLeg] = []
        for leg in legs {
            guard leg.gameKey == sourceID, leg.sport == sport else { return nil }
            switch leg.kind {
            case .prop:
                guard let player = leg.propPlayerID, let over = leg.propOver else { return nil }
                result.append(.init(gameID: gameID, market: leg.marketKey, side: over ? .over : .under,
                                    title: "\(leg.subject) · \(leg.betText)", odds: leg.odds,
                                    line: leg.propLine, playerID: player))
            case .team:
                guard sport == .mlb else { return nil }
                let prefix = leg.marketKey.hasPrefix("f5_") ? "f5_" : ""
                let market: String
                let side: WatchlistPick.Side
                switch String(leg.marketKey.dropFirst(prefix.count)) {
                case "ml", "rl":
                    guard let team = leg.backedTeamAbbr?.uppercased(),
                          team == home.uppercased() || team == away.uppercased() else { return nil }
                    side = team == home.uppercased() ? .home : .away
                    market = leg.marketKey.hasSuffix("ml") ? "moneyline" : "spread"
                case "ou":
                    guard leg.totalsSide == "over" || leg.totalsSide == "under" else { return nil }
                    side = leg.totalsSide == "over" ? .over : .under
                    market = "total"
                default: return nil
                }
                result.append(.init(gameID: gameID, market: prefix + market, side: side,
                                    title: leg.betText, odds: leg.odds, line: leg.teamLine))
            }
        }
        return result
    }
}
