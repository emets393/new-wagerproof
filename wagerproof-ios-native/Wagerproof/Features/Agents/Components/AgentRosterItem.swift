import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// Keep one completion per batch of picks, even when cells are recycled
/// or moved between the featured group and the list.
@MainActor
final class AgentArrivals {
    private var latest: [String: String] = [:]

    func claim(id: String, timestamp: String) -> Bool {
        // The seen ledger uses the same ordered PostgREST timestamps.
        // A stale fetch must not replay a batch, even across layouts.
        let key = id.lowercased()
        guard timestamp > (latest[key] ?? "") else { return false }
        latest[key] = timestamp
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
    var unread = false
    var refreshing = false
    let onTap: () -> Void

    @State private var celebrate = false
    @State private var waking = false
    @Environment(\.agentArrivals) private var arrivals
    @Environment(\.scenePhase) private var scene
    @Environment(\.rosterMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rosterTrends) private var trends
    @Environment(\.dynamicTypeSize) private var typeSize

    private var agent: Agent { entry.agent }
    private var summary: String {
        guard agent.isActive else { return "Paused" }
        guard let p = entry.performance else {
            return agent.lastGeneratedAt?.isEmpty == false ? "Picks available" : "No record yet"
        }
        guard p.wins + p.losses > 0 else {
            if p.pushes > 0 { return p.recordLabel }
            return p.totalPicks > 0 ? "No decisions yet" : "No record yet"
        }
        let metric: String
        switch sort {
        case .units: metric = p.netUnitsLabel
        case .streak: metric = p.currentStreak == 0 ? "—" : p.currentStreakLabel
        default:
            let percent = Int((100 * Double(p.wins) / Double(p.wins + p.losses)).rounded())
            metric = "\(percent)%"
        }
        return "\(p.recordLabel) · \(metric)"
    }

    private var subtitle: String {
        agent.preferredSports.rosterSummary(with: summary)
    }

    private var lastActivity: String? {
        guard let raw = agent.lastGeneratedAt,
              let date = (try? Date(raw, strategy: .iso8601)) ??
                (try? Date(raw, strategy: .iso8601.time(includingFractionalSeconds: true))) else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    var body: some View {
        Button(action: onTap) {
            switch layout {
            case .row:
                HStack(spacing: 14) {
                    mascot(size: 52)
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 10))
                    layout {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(agent.name)
                                .font(.body.weight(.medium))
                                .foregroundStyle(Color.appTextPrimary)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(Color.appTextSecondary)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        }
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 5) {
                            if let lastActivity {
                                Text(lastActivity)
                                    .font(.footnote)
                                    .lineLimit(1)
                                    .foregroundStyle(Color.appTextSecondary)
                                    .accessibilityLabel("Last picks \(lastActivity)")
                            }
                            RosterSparkline(trend: trends[entry.id])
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
                    mascot(size: featured ? 84 : 52)
                    Text(agent.name)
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
        .modifier(AgentReaction(playing: $celebrate))
        .modifier(AgentReaction(playing: $waking, duration: .milliseconds(1_230)))
        .onChange(of: agent.isActive) { _, active in
            waking = active && !unread && motionEnabled && !reduceMotion
        }
        .onChange(of: newPickDate, initial: true) { _, date in
            guard let date else { celebrate = false; return }
            celebrate = arrivals?.claim(id: agent.id, timestamp: date) ?? true
        }
    }

    private var newPickDate: String? {
        guard unread, scene == .active, motionEnabled, !reduceMotion, !refreshing, agent.isActive else { return nil }
        return agent.lastGeneratedAt
    }

    private var activity: AgentMascot.Activity {
        if !agent.isActive { return .waiting }
        if refreshing { return .refresh }
        if celebrate { return .done }
        return waking ? .waking : .idle
    }

    private func mascot(size: CGFloat) -> some View {
        AgentMascot(
            index: agent.spriteIndex,
            color: AgentColorPalette.primary(for: agent.avatarColor),
            size: size,
            mode: layout == .featured ? .featured : .row,
            identity: agent.id,
            activity: activity
        )
        .overlay(alignment: .bottomTrailing) {
            if pinned {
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
            if unread {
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
