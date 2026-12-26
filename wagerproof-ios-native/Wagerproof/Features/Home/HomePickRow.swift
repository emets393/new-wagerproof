import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// One pick in the Home feed: paired team avatars, the pick with its market
/// mark, price and game time, then one real reason at a time. The trailing slot
/// shows the user's own agents that made this exact pick, or a chevron.
struct HomePickRow: View {
    let pick: HomePick
    /// Stops the reason line while Home is covered or in the background.
    var isActive = true
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var titleSize = 16.0
    @ScaledMetric(relativeTo: .caption) private var metaSize = 12.0

    private func odds(_ price: Int, size: CGFloat) -> some View {
        Text(HomeFeedFormat.price(price))
            .font(.system(size: size, weight: .medium))
            .monospacedDigit()
            .fixedSize()
            .foregroundStyle(Color.appTextPrimary)
    }

    @State private var showingAgents = false

    var body: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            matchup
            if !pick.agents.isEmpty {
                Button { showingAgents = true } label: {
                    HomeAgentStack(pick: pick, isActive: isActive)
                        .fixedSize()
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show agent picks for \(pick.title)")
                .accessibilityIdentifier("home.agents.\(pick.id)")
                .popover(isPresented: $showingAgents) {
                    HomeAgentSummary(pick: pick)
                        .presentationCompactAdaptation(.popover)
                }
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.appBorder.opacity(0.5)).frame(height: 0.5) }
    }

    private var matchup: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 9) {
                HomeTeamPair(pick: pick)
                    .padding(.top, 3)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        HomeMarketMark(market: pick.market, side: pick.side, isTouchdown: pick.prop?.marketKey == "player_anytime_td")
                        Text(pick.title)
                            .font(.system(size: titleSize, weight: .semibold))
                            .foregroundStyle(Color.appTextPrimary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if !pick.agents.isEmpty, let price = pick.price {
                            Spacer(minLength: 0)
                            odds(price, size: titleSize)
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text([pick.matchup, pick.sport.label, pick.timeLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: metaSize))
                            .foregroundStyle(Color.appTextSecondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 3)
                        if !pick.reasons.isEmpty {
                            HomeReasonLine(reasons: pick.reasons, seed: pick.id, size: metaSize, isActive: isActive,
                                           maxLines: typeSize.isAccessibilitySize ? 4 : 2)
                                .padding(.top, 6)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Unmatched rows keep the price and chevron centered together.
                if pick.agents.isEmpty {
                    if let price = pick.price { odds(price, size: 14) }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.appTextMuted)
                        .frame(height: 24)
                }
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(HomeRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(pick.accessibilityText)
        .accessibilityHint("Opens the matchup")
        .accessibilityIdentifier("home.pick.\(pick.id)")
    }
}

private struct HomeAgentSummary: View {
    @Environment(AgentsStore.self) private var store: AgentsStore?
    @State private var height: CGFloat = 200
    let pick: HomePick

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(pick.title).font(.headline)
                ForEach(pick.agents) { agent in
                    Divider()
                    HStack(spacing: 10) {
                        AgentPortrait(
                            index: agent.spriteIndex.flatMap { (0...7).contains($0) ? $0 : nil } ?? AgentSpriteIndex.forSeed(agent.id),
                            color: AgentColorPalette.primary(for: agent.color), size: 34
                        )
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.name).font(.subheadline.bold())
                            if let stats = store?.agents.first(where: { $0.agent.id == agent.id })?.performance {
                                Text("\(stats.recordLabel) · \(stats.netUnitsLabel)").font(.caption)
                            }
                            if let confidence = agent.confidence, (1...5).contains(confidence) {
                                Text("\(confidence)/5 confidence").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let reason = agent.rationale, !reason.isEmpty {
                        Text(reason).font(.subheadline)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(idealWidth: 300, idealHeight: min(height, 400), maxHeight: 400)
    }
}

private struct HomeRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// Game rows show the two teams. Props keep the same footprint but give
/// the player the large circle, with their team at the lower edge.
struct HomeTeamPair: View {
    let pick: HomePick
    var size: CGFloat = 30

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let prop = pick.prop {
                headshot(prop)
                if let team = prop.team {
                    badge(team, diameter: size * 0.73)
                        .offset(x: size * 0.60, y: size * 0.88)
                }
            } else {
                badge(pick.away, diameter: size)
                badge(pick.home, diameter: size).offset(x: size / 3, y: size * 2 / 3)
            }
        }
        .frame(width: size * 4 / 3, height: size * 5 / 3, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func headshot(_ prop: HomePick.Prop) -> some View {
        let initials = prop.playerName.split(separator: " ").prefix(2).compactMap(\.first)
        let diameter = size * 1.23
        return CachedAsyncImage(url: prop.headshotURL.flatMap { URL(string: $0) }) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                Text(String(initials).uppercased())
                    .font(.system(size: diameter * 0.34, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
            }
        }
        .frame(width: diameter, height: diameter)
        .background(Color.appSurfaceMuted)
        .clipShape(Circle())
    }

    private func badge(_ team: HomePick.Team, diameter: CGFloat) -> some View {
        // Nil colours let the avatar resolve football and baseball itself.
        GameCardTeamAvatar(
            teamName: team.name, sport: pick.sport.rawValue, size: diameter,
            colors: pick.sport == .nba ? NBATeams.colorPair(for: team.name) : nil,
            logoURL: team.logoURL, showsTeamRing: false
        )
        .background(Circle().fill(Color.appSurface).padding(-1))
    }
}

/// ± for a spread, ML for a moneyline, ↑ or ↓ for over and under. A posted prop
/// with no side reads O/U, or TD for a touchdown.
struct HomeMarketMark: View {
    let market: HomePick.Market
    let side: HomePick.Side
    var isTouchdown = false

    var body: some View {
        Text(text)
            .font(.system(size: isArrow ? 13 : (market == .spread ? 14 : 10), weight: .bold))
            .foregroundStyle(tint)
            .frame(width: isArrow ? 18 : 26, height: isArrow ? 18 : 17)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 0.5))
            .accessibilityHidden(true)
    }

    private var isArrow: Bool { side == .over || side == .under }
    private var text: String {
        switch side {
        case .over: return "↑"
        case .under: return "↓"
        case .home, .away: return market == .moneyline ? "ML" : "±"
        case .undecided: return isTouchdown ? "TD" : "O/U"
        }
    }
    private var tint: Color {
        switch side {
        case .over: return .appPrimary
        case .under: return .appAccentAmber
        case .home, .away: return market == .moneyline ? .appAccentPurple : .appAccentBlue
        case .undecided: return .appTextSecondary
        }
    }
}

/// Track exact matches across the whole slate. Filtering and lazy row reuse
/// must never make an existing agreement look like a newly delivered pick.
@MainActor
@Observable
final class HomeMatchArrivals {
    var scrolling = false
    // Only reserve a slot when the caller is still visible and ready. A fast
    // scroll can cancel dozens of cells without delaying the ones that remain.
    @ObservationIgnored private var nextStart = ContinuousClock.now

    func waitForTurn(position: Int) async throws {
        // Let the text paint first. Give leading faces a head start over the
        // overlapping second and third agents, even across different rows.
        try await Task.sleep(for: .milliseconds(45 + position * 85))
        while nextStart > .now {
            try await Task.sleep(until: nextStart, clock: .continuous)
        }
        try Task.checkCancellation()
        nextStart = .now + .milliseconds(32)
    }

    @ObservationIgnored private var known = Set<String>()
    @ObservationIgnored private var pending: [String: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var owner: String?
    @ObservationIgnored private var day = ""

    func record(_ picks: [HomePick], owner: String?, visible: Bool) {
        let today = HomeFeedFormat.dateKey(Date())
        if self.owner != owner || day != today {
            known.removeAll()
            pending.removeAll()
            self.owner = owner
            day = today
        }
        let now = ContinuousClock.now
        pending = pending.filter { $0.value > now }
        for pick in picks {
            for agent in pick.agents {
                let key = pick.id + "|" + agent.id
                if known.insert(key).inserted && visible {
                    pending[key] = now + .seconds(2)
                }
            }
        }
    }

    func claim(_ key: String) -> Bool {
        guard let deadline = pending.removeValue(forKey: key) else { return false }
        return deadline > .now
    }
}

extension EnvironmentValues {
    @Entry var matchArrivals: HomeMatchArrivals? = nil
}

private struct MatchPortrait: View {
    let key: String
    let hasFire: Bool
    let agent: HomePick.AgentRef
    let rank: Int?
    let position: Int
    @Environment(\.matchArrivals) private var arrivals
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @Environment(\.rosterMotionEnabled) private var visible
    @State private var mountedKey: String?
    @State private var pop = false

    private struct Request: Equatable {
        let key: String
        let active: Bool
        let scrolling: Bool
    }

    var body: some View {
        let color = AgentColorPalette.primary(for: agent.color)
        let request = Request(key: key, active: visible && scene == .active, scrolling: arrivals?.scrolling == true)
        Group {
            if mountedKey == key {
                InlineAgentMascot(id: agent.id, size: 34, color: color, spriteIndex: agent.spriteIndex,
                                  crownRank: rank, pickID: key, hasFire: hasFire)
                    .environment(\.rosterMotionEnabled, request.active && !request.scrolling)
                    .environment(\.secondaryPickPortrait, position > 0)
            } else {
                // The saved shape and tint, with no timeline, projection or
                // particle system. Keep the row geometry stable during startup.
                let index = agent.spriteIndex.flatMap { (0...7).contains($0) ? $0 : nil } ?? AgentSpriteIndex.forSeed(agent.id)
                AgentPortrait(index: index, color: color, size: 34)
                    .scaleEffect(x: -1, y: 1)
            }
        }
            .keyframeAnimator(initialValue: 1.0, trigger: pop) { face, scale in
                face.scaleEffect(scale)
                    .offset(x: (1 - scale) * 9, y: (1 - scale) * 5)
                    .rotationEffect(.degrees((1 - scale) * 14))
            } keyframes: { _ in
                MoveKeyframe(0.18)
                CubicKeyframe(1.28, duration: 0.18)
                CubicKeyframe(0.94, duration: 0.11)
                SpringKeyframe(1, duration: 0.21, spring: .snappy)
            }
            .task(id: request) {
                guard request.active, !request.scrolling, mountedKey != key else { return }
                do { try await arrivals?.waitForTurn(position: position) }
                catch { return }
                guard !Task.isCancelled else { return }
                mountedKey = key
                if arrivals?.claim(key) == true && !reduceMotion { pop.toggle() }
            }
            .onDisappear { mountedKey = nil }
    }
}

struct HomeAgentStack: View {
    let pick: HomePick
    let isActive: Bool
    private var agents: [HomePick.AgentRef] { pick.agents }
    @State private var inViewport = false
    private let shown = 3
    @Environment(LeaderboardStore.self) private var rankings: LeaderboardStore?

    var body: some View {
        HStack(spacing: -8) {
            ForEach(Array(agents.prefix(shown).enumerated()), id: \.element.id) { index, agent in
                MatchPortrait(key: pick.id + "|" + agent.id, hasFire: pick.hasMassiveSignal, agent: agent,
                              rank: rankings?.crownRanks[agent.id.lowercased()], position: index)
                    // Keep the leading face on top as later agents pop in behind it.
                    .zIndex(Double(shown - index))
            }
            if agents.count > shown {
                Text("+\(agents.count - shown)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.leading, 12)
            }
        }
        // A lazy stack can keep offscreen rows mounted. Stop those clocks too.
        .onScrollVisibilityChange(threshold: 0.1) { inViewport = $0 }
        .environment(\.rosterMotionEnabled, isActive && inViewport)
    }
}

/// Shows up to four facts one at a time. Each line changes on its own beat, so
/// the screen never flips all at once. With Reduce Motion on it stays on the
/// first, strongest fact. VoiceOver always reads every fact from the row.
struct HomeReasonLine: View {
    let reasons: [HomePick.Reason]
    let seed: String
    let size: CGFloat
    let isActive: Bool
    var maxLines = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var index = 0

    private struct Beat: Equatable { let runs: Bool; let count: Int }
    private var beat: Beat {
        Beat(runs: isActive && !reduceMotion && scenePhase == .active && reasons.count > 1, count: reasons.count)
    }

    private func reasonText(_ reason: HomePick.Reason) -> some View {
        (Text(reason.highlight).fontWeight(.medium).foregroundColor(.appPrimary)
            + Text("  \(reason.detail)").foregroundColor(.appTextSecondary))
            .font(.system(size: size))
            .monospacedDigit()
            .lineLimit(maxLines)
            .multilineTextAlignment(.leading)
            .truncationMode(.tail)
    }

    var body: some View {
        let reason = reasons[min(index, reasons.count - 1)]
        ZStack(alignment: .topLeading) {
            // Reserve only the lines this row actually needs, so the next
            // reason can fade in without shifting other tickets vertically.
            if maxLines > 1 {
                ForEach(reasons.indices, id: \.self) { i in
                    reasonText(reasons[i]).hidden().accessibilityHidden(true)
                }
            }
            reasonText(reason)
                .id(index)
                .transition(.asymmetric(insertion: .offset(y: 5).combined(with: .opacity), removal: .opacity))
        }
        .frame(minHeight: size + 5, alignment: .leading)
        .clipped()
        .task(id: beat) {
            guard beat.runs else {
                if reduceMotion { index = 0 }
                return
            }
            // Lines start up to four seconds apart, from a stable hash of the row.
            let offset = Double(seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 40) / 10
            try? await Task.sleep(for: .seconds(3.6 + offset))
            while !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.35)) { index = (index + 1) % reasons.count }
                try? await Task.sleep(for: .seconds(4.5))
            }
        }
        .onChange(of: reasons) { _, _ in index = 0 }
    }
}

struct HomePickSkeleton: View {
    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .topLeading) {
                Circle().fill(Color.appSkeleton).frame(width: 29, height: 29)
                Circle().fill(Color.appSkeleton).frame(width: 29, height: 29)
                    .offset(x: 14, y: 18)
            }
            .frame(width: 43, height: 47, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 8) {
                SkeletonCapsule(height: 15).frame(maxWidth: 175)
                SkeletonCapsule(height: 10).frame(maxWidth: 122)
                SkeletonCapsule(height: 11).frame(maxWidth: 208)
            }
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                SkeletonCapsule(width: 38, height: 11)
                Circle().fill(Color.appSkeleton).frame(width: 31, height: 31)
            }
        }
        .padding(.vertical, 14)
        .shimmering()
        .accessibilityHidden(true)
    }
}
