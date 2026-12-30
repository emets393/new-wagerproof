import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// Keep one completion per batch of picks, even when cells are recycled
/// or moved between the featured group and the list.
@MainActor
final class AgentArrivals {
    private var nextCue = ContinuousClock.now
    private var latest: [String: String] = [:]

    func claim(id: String, timestamp: String) -> Bool {
        // The seen ledger uses the same ordered PostgREST timestamps.
        // A stale fetch must not replay a batch, even across layouts.
        let key = id.lowercased()
        guard timestamp > (latest[key] ?? "") else { return false }
        latest[key] = timestamp
        // A batch can contain multiple agents. Keep the other dots, but
        // don't queue a series of gestures that would interrupt reading.
        let now = ContinuousClock.now
        guard now >= nextCue else { return false }
        nextCue = now + .seconds(5)
        return true
    }
}

extension EnvironmentValues {
    @Entry var agentArrivals: AgentArrivals? = nil
}

/// The final orbit resolves into a smile and then eases back to idle.
/// Keep the same mascot mounted, including while its expression changes.
struct AgentReaction: ViewModifier {
    @Binding var playing: Bool
    var duration: Duration = .milliseconds(6_200)
    @Environment(\.rosterMotionEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene

    private var canPlay: Bool { enabled && !reduceMotion && scene == .active }

    func body(content: Content) -> some View {
        content
            .task(id: playing) {
                guard playing else { return }
                if canPlay {
                    try? await Task.sleep(for: duration)
                }
                guard !Task.isCancelled else { return }
                playing = false
            }
            .onChange(of: canPlay) { _, active in
                if !active && playing { playing = false }
            }
            .onDisappear { if playing { playing = false } }
    }
}

struct AgentRosterItem: View {
    enum Layout { case featured, row, following }

    let entry: AgentWithPerformance
    let layout: Layout
    var sort: AgentSortOption = .winRate
    var pinned = false
    var compactPins = false
    var followed = false
    var unread = false
    var latestPick: String?
    let onTap: () -> Void

    @State private var celebrate = false
    @State private var visibleSince = Date()
    @Environment(\.agentArrivals) private var arrivals
    @Environment(\.scenePhase) private var scene
    @Environment(\.rosterMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rosterTrends) private var trends
    @Environment(LeaderboardStore.self) private var rankings: LeaderboardStore?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var agent: Agent { entry.agent }
    private var summary: String {
        guard agent.isActive else { return "Paused" }
        guard let p = entry.performance else {
            return latestPick != nil ? "Picks available" : "No record yet"
        }
        guard p.wins + p.losses > 0 else {
            if p.pushes > 0 { return p.recordLabel }
            return p.totalPicks > 0 ? "No decisions yet" : "No record yet"
        }
        let metric: String
        switch sort {
        case .units: metric = p.netUnitsLabel
        case .streak where layout != .row: metric = p.currentStreak == 0 ? "—" : p.currentStreakLabel
        default: return p.recordLabel
        }
        return "\(p.recordLabel) · \(metric)"
    }

    private var rosterName: some View {
        HStack(spacing: 4) {
            if followed {
                Canvas { context, size in
                    let unit = size.width / 20
                    context.scaleBy(x: unit, y: unit)
                    context.fill(Path(ellipseIn: CGRect(x: 0, y: 1, width: 11, height: 11)), with: .color(.appPrimary.opacity(0.5)))
                    let face = Path(roundedRect: CGRect(x: 6, y: 3, width: 14, height: 12), cornerRadius: 5)
                    context.stroke(face, with: .color(.appSurface), lineWidth: 2.5)
                    context.fill(face, with: .color(.appPrimary))
                    for x in [10, 14] {
                        context.fill(Path(roundedRect: CGRect(x: x, y: 6, width: 2, height: 5), cornerRadius: 1), with: .color(.appSurface))
                    }
                }.frame(width: 18, height: 15).accessibilityLabel("Following")
            }
            Text(agent.name)
        }
    }

    // lastGeneratedAt can be a pass with no selections. Only use a real
    // pending ticket or the performance cache to describe the agent's record.
    private var weeklyStatus: String {
        if latestPick != nil || (entry.performance?.pending ?? 0) > 0 { return "Pending" }
        if entry.performance?.totalPicks == 0 { return "No picks yet" }
        return trends[entry.id] == nil ? "No trend yet" : "No grades in 7d"
    }

    private var weeklyRate: String? {
        let days = trends[entry.id]?.days ?? []
        let wins = days.reduce(0) { $0 + $1.wins }
        let decisions = wins + days.reduce(0) { $0 + $1.losses }
        guard decisions > 0 else { return nil }
        return "\(Int((100 * Double(wins) / Double(decisions)).rounded()))%"
    }

    var body: some View {
        let grade = AgentGradeStamp.status(entry.performance)
        Button(action: onTap) {
            switch layout {
            case .row:
                HStack(spacing: 14) {
                    mascot(size: 52)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            rosterName
                                .font(.body.weight(.medium))
                                .foregroundStyle(Color.appTextPrimary)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            // Long names truncate before the grade does.
                            AgentGradeMark(status: grade, size: 24).layoutPriority(1)
                        }
                        HStack(spacing: 7) {
                            AgentSportCircles(sports: agent.preferredSports)
                            Text(summary)
                        }
                            .font(.subheadline)
                            .foregroundStyle(Color.appTextSecondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                    // Leave the full width to the identity and record at large sizes.
                    // Stacking the chart below them makes every agent several lines taller.
                    if typeSize < .xxLarge {
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 5) {
                            if let record = entry.performance, record.currentStreak != 0 {
                                Text(record.currentStreakLabel)
                                    .font(.footnote.weight(.semibold)).monospacedDigit()
                                    .foregroundStyle(record.currentStreak > 0 ? Color.appWin : Color.appLoss)
                                    .accessibilityLabel("\(abs(record.currentStreak)) in a row, \(record.currentStreak > 0 ? "winning streak" : "losing streak")")
                            }
                            if let weeklyRate {
                                Text("L7D \(weeklyRate)")
                                    .font(.caption.weight(.medium)).monospacedDigit()
                                    .foregroundStyle(Color.appTextSecondary)
                                    .accessibilityLabel("Last seven days win rate \(weeklyRate)")
                                RosterSparkline(trend: trends[entry.id])
                            } else {
                                Text(weeklyStatus)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Color.appTextSecondary)
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                .contentShape(Rectangle())
            case .featured, .following:
                let featured = layout == .featured
                VStack(spacing: 0) {
                    mascot(size: featured ? (compactPins ? 68 : 84) : 52)
                        .overlay(alignment: .bottomTrailing) {
                            AgentGradeMark(status: grade, size: featured ? 24 : 20)
                                .offset(x: 8, y: 2)
                        }
                    rosterName
                        .font(featured ? .subheadline.weight(.medium) : .footnote)
                        .foregroundStyle(Color.appTextPrimary)
                        .lineLimit(1)
                        .padding(.top, featured ? 12 : 7)
                    if featured {
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(Color.appTextSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.top, 3)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .task(id: entry.performance) { AgentGradeStamp.request(entry.performance) }
        // The label reads the grade. This adds the reason without a second tap target.
        .accessibilityCustomContent(Text("Grade details"), Text(grade.explanation))
        .modifier(AgentReaction(playing: $celebrate, duration: .milliseconds(1_230)))
        .onAppear { visibleSince = Date() }
        .onChange(of: latestPick) { _, date in
            // A first fetch, a recycled cell or a run with no picks is not
            // an arrival. Only react to a ticket created while visible.
            guard let date, scene == .active, motionEnabled, !reduceMotion, agent.isActive,
                  AgentPicksSeenStore.hasUnread(agentId: agent.id, latestActivity: date),
                  let created = try? Date(date, strategy: .iso8601.time(includingFractionalSeconds: date.contains("."))),
                  created > visibleSince else { return }
            celebrate = arrivals?.claim(id: agent.id, timestamp: date) == true
        }
    }

    private var activity: AgentMascot.Activity {
        if !agent.isActive { return .sleeping }
        return celebrate ? .nod : .idle
    }

    private func mascot(size: CGFloat) -> some View {
        let place = rankings?.crownRanks[agent.id.lowercased()]
        return AgentMascot(
            index: agent.spriteIndex,
            color: AgentColorPalette.primary(for: agent.avatarColor),
            size: size,
            mode: layout == .featured ? .featured : .row,
            identity: agent.id,
            activity: activity,
            crownRank: place
        )
        .background(AgentAvatarAnchor(id: agent.id, surface: .roster))
        .overlay {
            // The mascot itself is hidden from VoiceOver.
            if let place {
                Color.clear.accessibilityElement().accessibilityLabel("Leaderboard rank \(place)")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if pinned && layout == .row {
                Image(systemName: "star.fill")
                    .font(.system(size: size * 0.16))
                    .foregroundStyle(.white)
                    .frame(width: size * 0.34, height: size * 0.34)
                    .background(Color.appAccentAmber, in: Circle())
                    .overlay(Circle().stroke(Color.appSurface, lineWidth: 3))
                    .accessibilityLabel("Pinned")
            }
        }
        .overlay(alignment: .leading) {
            if layout == .following, let streak = entry.performance?.currentStreak, abs(streak) >= 5 {
                Text("\(streak > 0 ? "🔥" : "🧊")\(abs(streak))")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.appSurfaceMuted, in: Capsule())
                    .offset(x: -10)
                    .accessibilityLabel(streak > 0 ? "\(streak) wins in a row" : "\(abs(streak)) losses in a row")
            }
        }
        .overlay(alignment: .topTrailing) {
            if unread && !AgentActivityStore.shared.isChecking(agentId: agent.id) {
                Circle()
                    .fill(Color.appPrimary)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color.appSurface, lineWidth: 2))
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("New picks")
            }
        }
    }
}

extension Array where Element == AgentSport {
    func rosterSummary(with record: String) -> String {
        var sports = prefix(2).map(\.label).joined(separator: ", ")
        if count > 2 { sports += " +\(count - 2)" }
        return [sports, record].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct AgentRankLabel: View {
    let rank: Int

    private var color: Color {
        switch rank {
        case 1: return .appAccentAmber
        case 2: return Color(hex: 0xC0C0C0)
        case 3: return Color(hex: 0xCD7F32)
        default: return .appTextSecondary
        }
    }

    var body: some View {
        Text("#\(rank)")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
            .accessibilityLabel("Rank \(rank)")
    }
}

struct AgentSportCircles: View {
    let sports: [AgentSport]
    var size: CGFloat = 22

    private func tint(_ sport: AgentSport) -> Color {
        switch sport {
        case .nfl: Color(hex: 0xB57A54)
        case .cfb: Color(hex: 0xD54F61)
        case .nba: Color(hex: 0xE88832)
        case .ncaab: Color(hex: 0x7774DB)
        case .mlb: Color(hex: 0x508FEC)
        }
    }

    var body: some View {
        HStack(spacing: -5) {
            ForEach(sports, id: \.self) { sport in
                Image(systemName: sport.sfSymbol)
                    .font(.system(size: size * 13 / 22, weight: .medium))
                    .foregroundStyle(tint(sport))
                    .frame(width: size, height: size)
                    .background(Color.appSurfaceMuted, in: Circle())
                    .overlay(Circle().stroke(Color.appSurface, lineWidth: 1.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sports.map(\.label).joined(separator: ", "))
    }
}
