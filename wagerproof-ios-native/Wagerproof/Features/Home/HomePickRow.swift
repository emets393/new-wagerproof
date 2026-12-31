import WagerproofServices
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

    @Environment(\.matchArrivals) private var arrivals
    @State private var showingAgents = false

    var body: some View {
        matchup
            .background {
                Button {
                    AnalyticsService.shared.track("Pick Opened", properties: [
                        "source": "feed", "selection_id": AnalyticsService.selectionKey(WatchlistPick.id(pick)),
                        "sport": pick.sport.rawValue, "market": pick.market.rawValue,
                    ])
                    onTap()
                } label: {
                    Rectangle().fill(Color.clear).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(pick.accessibilityText)
                .accessibilityHint("Opens the matchup")
                .accessibilityIdentifier("home.pick.\(pick.id)")
            }
            .overlay(alignment: .bottom) { Rectangle().fill(Color.appBorder.opacity(0.5)).frame(height: 0.5) }
    }

    @ViewBuilder
    private var agentsButton: some View {
        if !pick.agents.isEmpty {
            Button { AnalyticsService.shared.track("Consensus Opened"); showingAgents = true } label: {
                HomeAgentStack(pick: pick, isActive: isActive)
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show agent picks for \(pick.title)")
            .accessibilityIdentifier("home.agents.\(pick.id)")
            #if DEBUG
            .onAppear {
                if ScreenshotHarness.isActive, ProcessInfo.processInfo.arguments.contains("-showAgentReport"), pick.agents.count > 1 {
                    showingAgents = true
                }
            }
            #endif
            .onChange(of: showingAgents) { _, shown in arrivals?.presenting = shown ? pick.id : nil }
            .onDisappear { if arrivals?.presenting == pick.id { arrivals?.presenting = nil } }
            .popover(isPresented: $showingAgents) {
                HomeAgentSummary(pick: pick)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }

    private var speech: String? {
        guard isActive, !showingAgents, typeSize < .xxLarge, let lead = pick.agents.first,
              let arrivals, !arrivals.scrolling, arrivals.visible.contains(pick.id),
              let message = arrivals.speech, message.key == pick.id + "|" + lead.id else { return nil }
        return message.text
    }

    private var matchup: some View {
        HStack(alignment: .center, spacing: 9) {
            HomeTeamPair(pick: pick).allowsHitTesting(false).accessibilityHidden(true)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    HomeMarketMark(market: pick.market, side: pick.side, isTouchdown: pick.prop?.marketKey == "player_anytime_td")
                    Text(pick.title)
                        .font(.system(size: titleSize, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let price = pick.price {
                        Spacer(minLength: 0)
                        odds(price, size: titleSize)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                let details = typeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 8))
                details {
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
                    .opacity(speech == nil ? 1 : 0)
                    .overlay(alignment: .trailing) {
                        if let speech, let lead = pick.agents.first {
                            AgentSpeechBubble(text: speech, accent: AgentColorPalette.primary(for: lead.color), compact: true, peer: AgentVoice.Cue(pick, lead).peer)
                                .offset(x: 6, y: 2)
                                .allowsHitTesting(false)
                                .transition(.scale(scale: 0.7, anchor: .trailing).combined(with: .opacity))
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    if pick.agents.isEmpty {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.appTextMuted)
                            .frame(height: 44)
                            .padding(.top, 4)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    } else {
                        agentsButton.padding(.top, pick.hasMassiveSignal ? 14 : 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
    }
}

private struct HomeAgentSummary: View {
    @Environment(AgentsStore.self) private var store: AgentsStore?
    @State private var height: CGFloat = 200
    let pick: HomePick

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    HomeTeamPair(pick: pick, size: 24)
                    Text(pick.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                }
                if !pick.reasons.isEmpty {
                    HomeReasonLine(reasons: pick.reasons, seed: pick.id, size: 13, isActive: true, maxLines: 2)
                }
                ForEach(pick.agents) { agent in
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(agent.name).font(.subheadline.bold())
                        HStack(spacing: 5) {
                            AgentPortrait(
                                index: agent.spriteIndex.flatMap { (0...7).contains($0) ? $0 : nil } ?? AgentSpriteIndex.forSeed(agent.id),
                                color: AgentColorPalette.primary(for: agent.color), size: 34
                            )
                            let cue = AgentVoice.Cue(pick, agent)
                            if cue.point != nil {
                                AgentReportComment(cue: cue, accent: AgentColorPalette.primary(for: agent.color))
                            }
                        }
                        HStack(spacing: 8) {
                            if let stats = store?.agents.first(where: { $0.agent.id == agent.id })?.performance {
                                Text("\(stats.recordLabel) · \(stats.netUnitsLabel)").font(.caption)
                            }
                            if let confidence = agent.confidence, (1...5).contains(confidence) {
                                Text("\(confidence)/5 confidence").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let reason = agent.rationale, !reason.isEmpty {
                        Text(reason).font(.subheadline).fixedSize(horizontal: false, vertical: true)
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

private struct AgentReportComment: View {
    let cue: AgentVoice.Cue
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var response: (cue: AgentVoice.Cue, text: String)?

    var body: some View {
        Group {
            if let line = response?.cue == cue ? response?.text : AgentVoice.cached(cue) {
                if !line.isEmpty {
                    AgentLineLabel(text: line, peer: cue.peer)
                        .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    Capsule().fill(accent.opacity(0.5)).frame(height: 9)
                    Capsule().fill(accent.opacity(0.35)).frame(width: 120, height: 9)
                }
                .shimmering()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Generating agent commentary")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).padding(.leading, 7)
        .background {
            SpeechShape().fill(accent.opacity(0.18)).scaleEffect(x: -1, y: 1)
        }
        .task(id: cue) {
            let line = await AgentVoice.pickLine(cue)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { response = (cue, line) }
        }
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

/// A single owner for the visible list. Lazy rows report visibility, but never
/// start their own timers or compete for the next entrance.
@MainActor
@Observable
final class HomeMatchArrivals {
    var scrolling = false
    var visible: Set<String> = []
    var presenting: String?
    private(set) var revealed: Set<String> = []
    private(set) var speech: (key: String, text: String)?
    @ObservationIgnored private var spoken: Set<String> = []
    @ObservationIgnored private var owner: String?
    @ObservationIgnored private var day = ""
    @ObservationIgnored private var lastSpeech: ContinuousClock.Instant?

    func resetIfNeeded(owner: String?, day: String) {
        guard self.owner != owner || self.day != day else { return }
        self.owner = owner
        self.day = day
        revealed.removeAll()
        spoken.removeAll()
        lastSpeech = nil
        speech = nil
    }

    func run(_ rows: [HomePick], reduced: Bool) async throws {
        speech = nil
        let queue = rows.flatMap { pick in
            var keys = pick.agents.prefix(3).map { pick.id + "|" + $0.id }
            if pick.agents.count > 3 { keys.append(pick.id + "|+more") }
            return keys
        }.filter { !revealed.contains($0) }
        if reduced || scrolling {
            revealed.formUnion(queue)
        } else {
            // Absolute deadlines keep slow frames from extending the stagger.
            let start = ContinuousClock.now
            let step = min(110, 680 / max(1, queue.count - 1))
            for (index, item) in queue.enumerated() {
                if index > 0 {
                    try await Task.sleep(until: start + .milliseconds(index * step), clock: .continuous)
                }
                try Task.checkCancellation()
                withAnimation(.spring(response: 0.31, dampingFraction: 0.55)) {
                    _ = revealed.insert(item)
                }
            }
        }
        guard !scrolling else { return }
        // Speak at most once per settled viewport. An offscreen or stale
        // generation is cancelled by the parent task's visibility identity.
        try await Task.sleep(for: .milliseconds(750))
        guard let pick = rows.first(where: { !spoken.contains($0.id) }),
              let agent = pick.agents.first else { return }
        if let lastSpeech {
            try await Task.sleep(until: lastSpeech + .seconds(9), clock: .continuous)
        }
        let line = await AgentVoice.pickLine(.init(pick, agent))
        try Task.checkCancellation()
        guard visible.contains(pick.id), !scrolling, presenting == nil else { return }
        spoken.insert(pick.id)
        guard !line.isEmpty else { return }
        lastSpeech = .now
        withAnimation(reduced ? nil : .spring(duration: 0.3, bounce: 0.15)) {
            speech = (pick.id + "|" + agent.id, line)
        }
        try await Task.sleep(for: .seconds(3.2))
        withAnimation(reduced ? nil : .easeOut(duration: 0.18)) { speech = nil }
    }

    func dismiss() { speech = nil }
}

struct HomeMatchSequence: ViewModifier {
    let arrivals: HomeMatchArrivals
    let picks: [HomePick]
    let owner: String?
    let active: Bool
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced

    private struct Plan: Equatable {
        let owner: String?
        let day: String
        let reduced: Bool
        let scrolling: Bool
        let rows: [[String]]
    }

    func body(content: Content) -> some View {
        let running = active && scene == .active && arrivals.presenting == nil
        let rows = running ? picks.filter { !$0.agents.isEmpty && arrivals.visible.contains($0.id) } : []
        let plan = Plan(owner: owner, day: HomeFeedFormat.dateKey(Date()), reduced: reduced,
                        scrolling: arrivals.scrolling, rows: rows.map { [$0.id] + $0.agents.map(\.id) })
        content.task(id: plan) {
            guard !Task.isCancelled else { return }
            arrivals.resetIfNeeded(owner: owner, day: plan.day)
            arrivals.dismiss()
            guard !rows.isEmpty else { return }
            try? await arrivals.run(rows, reduced: reduced)
        }
        .onDisappear { arrivals.dismiss() }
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.rosterMotionEnabled) private var visible

    var body: some View {
        let color = AgentColorPalette.primary(for: agent.color)
        let shown = reduced || arrivals?.revealed.contains(key) != false
        ZStack {
            if shown {
                InlineAgentMascot(id: agent.id, size: 34, color: color, spriteIndex: agent.spriteIndex,
                                  crownRank: rank, pickID: key, hasFire: hasFire)
                    .environment(\.rosterMotionEnabled, visible && arrivals?.scrolling != true)
                    .environment(\.secondaryPickPortrait, position > 0)
                    .transition(.scale(scale: 0.22, anchor: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: 34, height: 34)
    }
}

struct HomeAgentStack: View {
    let pick: HomePick
    let isActive: Bool
    private var agents: [HomePick.AgentRef] { pick.agents }
    @State private var inViewport = false
    @Environment(\.matchArrivals) private var arrivals
    @Environment(\.accessibilityReduceMotion) private var reduced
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
                    .opacity(reduced || arrivals?.revealed.contains(pick.id + "|+more") != false ? 1 : 0)
            }
        }
        // A lazy stack can keep offscreen rows mounted. Stop those clocks too.
        .onScrollVisibilityChange(threshold: 0.65) { visible in
            inViewport = visible
            if visible { arrivals?.visible.insert(pick.id) }
            else { arrivals?.visible.remove(pick.id) }
        }
        .onDisappear { arrivals?.visible.remove(pick.id) }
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
