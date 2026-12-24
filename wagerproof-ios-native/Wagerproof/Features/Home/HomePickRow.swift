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

    @ScaledMetric(relativeTo: .callout) private var titleSize = 16.0
    @ScaledMetric(relativeTo: .caption) private var metaSize = 12.0

    private func odds(_ price: Int, size: CGFloat) -> some View {
        Text(HomeFeedFormat.price(price))
            .font(.system(size: size, weight: .medium))
            .monospacedDigit()
            .fixedSize()
            .foregroundStyle(Color.appTextPrimary)
    }

    var body: some View {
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
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text([pick.matchup, pick.sport.label, pick.timeLabel].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: metaSize))
                                .foregroundStyle(Color.appTextSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .padding(.top, 3)
                            if !pick.reasons.isEmpty {
                                HomeReasonLine(reasons: pick.reasons, seed: pick.id, size: metaSize, isActive: isActive)
                                    .padding(.top, 6)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if !pick.agents.isEmpty {
                            HomeAgentStack(pick: pick, isActive: isActive)
                                .fixedSize()
                                .padding(.top, 5)
                        }
                    }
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
        .overlay(alignment: .bottom) { Rectangle().fill(Color.appBorder.opacity(0.5)).frame(height: 0.5) }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(pick.accessibilityText)
        .accessibilityHint("Opens the matchup")
        .accessibilityIdentifier("home.pick.\(pick.id)")
    }
}

private struct HomeRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// Away badge above, home badge below and to the right.
struct HomeTeamPair: View {
    let pick: HomePick
    var size: CGFloat = 30

    var body: some View {
        ZStack(alignment: .topLeading) {
            badge(pick.away)
            badge(pick.home).offset(x: size / 3, y: size * 2 / 3)
        }
        .frame(width: size * 4 / 3, height: size * 5 / 3, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func badge(_ team: HomePick.Team) -> some View {
        // Nil colours let the avatar resolve football and baseball itself.
        GameCardTeamAvatar(
            teamName: team.name, sport: pick.sport.rawValue, size: size,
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
final class HomeMatchArrivals {
    private var known = Set<String>()
    private var pending: [String: ContinuousClock.Instant] = [:]
    private var owner: String?
    private var day = ""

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
    @State private var pop = false

    var body: some View {
        let color = AgentColorPalette.primary(for: agent.color)
        InlineAgentMascot(id: agent.id, size: 34, color: color, spriteIndex: agent.spriteIndex,
                          crownRank: rank, pickID: key, hasFire: hasFire)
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
            .task(id: key) {
                guard arrivals?.claim(key) == true, !reduceMotion, scene == .active else { return }
                if position > 0 { try? await Task.sleep(for: .milliseconds(65 * position)) }
                guard !Task.isCancelled else { return }
                pop.toggle()
            }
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
        HStack(alignment: .center, spacing: 9) {
            Circle().fill(Color.appSurfaceMuted).frame(width: 30, height: 30).padding(.trailing, 10)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(Color.appSurfaceMuted).frame(width: 170, height: 15)
                RoundedRectangle(cornerRadius: 4).fill(Color.appSurfaceMuted).frame(width: 130, height: 10)
                RoundedRectangle(cornerRadius: 4).fill(Color.appSurfaceMuted).frame(width: 150, height: 10)
            }
            Spacer()
        }
        .padding(.vertical, 14)
        .shimmering()
        .accessibilityHidden(true)
    }
}
