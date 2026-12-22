import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

private struct ProfileGesture: Equatable {
    let action: AgentAction
    let duration: Duration

    static let cycle: [Self] = [
        .init(action: .wink, duration: .milliseconds(1_300)),
        .init(action: .bounce, duration: .milliseconds(950)),
        .init(action: .nod, duration: .milliseconds(850)),
        .init(action: .spin, duration: .milliseconds(1_600)),
        .init(action: .done, duration: .milliseconds(6_200))
    ]
}

/// Shared profile shell. The owner and public routes own their actions, modals and access checks.
struct AgentProfilePage<Controls: View, Picks: View, Feedback: View>: View {
    let store: AgentDetailStore
    let agent: Agent
    let performance: AgentPerformance?
    let canSeePicks: Bool
    let generating: Bool
    let displayedPicks: [AgentBetItem]
    var owner = false
    let onHistory: () -> Void
    @ViewBuilder let controls: Controls
    @ViewBuilder let picks: Picks
    @ViewBuilder let feedback: Feedback

    private enum Panel: String, CaseIterable { case picks = "Picks", performance = "Performance", activity = "Activity" }
    @State private var panel = Panel.picks
    @State private var compact = false
    @State private var celebrate = false
    @State private var gesture: ProfileGesture?
    @State private var nextGesture = 0
    @Environment(\.scenePhase) private var scene
    @Environment(\.rosterMotionEnabled) private var motionEnabled
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    private var accent: Color { AgentColorPalette.primary(for: agent.avatarColor) }
    private var status: AgentMascot.Activity {
        if generating {
            guard let run = store.liveRunState else { return .thinking }
            if run.isTerminal { return run.isSuccessful ? .refresh : .failed }
            // A tool label can persist across phases. Use the actual
            // run phase from generateV3Picks for the agent's expression.
            switch run.metadata.phase {
            case "queued", "starting": return .thinking
            case "loading_slate": return .searching
            case "analyzing": return (run.metadata.toolCalls ?? 0) > 0 ? .reading : .working
            case "finalizing", "submitting": return .streaming
            case "done": return .refresh
            default: return .working
            }
        }
        if case .failed = store.snapshotLoadState { return .failed }
        if store.lastGenerationError != nil { return .failed }
        if !agent.isActive { return .waiting }
        return store.snapshotLoadState == .loading ? .refresh : .idle
    }

    private var canAnimateOnTap: Bool {
        status == .idle && !celebrate && !compact && motionEnabled && !reduceMotion && scene == .active
    }

    private var emotion: AgentMascot.Activity {
        guard status == .idle else { return status }
        if celebrate { return .done }
        return canAnimateOnTap ? (gesture?.action ?? .idle) : .idle
    }

    private func reactToTap() {
        guard canAnimateOnTap else { return }
        gesture = ProfileGesture.cycle[nextGesture]
        nextGesture = (nextGesture + 1) % ProfileGesture.cycle.count
    }

    /// Keep the first swipe and live activity close to the animated profile.
    /// The same metrics and actions follow the research panel on an empty day.
    private var showResearch: Bool {
        owner && canSeePicks && (generating || displayedPicks.isEmpty)
    }

    private var displayedPickIDs: Set<String>? {
        guard canSeePicks, store.snapshot != nil else { return nil }
        return Set(displayedPicks.map(\.id))
    }
    private var winRate: String {
        guard let performance else { return "—" }
        let graded = performance.wins + performance.losses
        guard graded > 0 else { return "—" }
        let rate = performance.winRate ?? Double(performance.wins) / Double(graded)
        return String(format: "%.1f%%", rate * 100)
    }
    private var subtitle: String {
        var labels = agent.preferredSports.map(\.label)
        if generating {
            if !showResearch { labels.append("Researching") }
        } else if !agent.isActive { labels.append("Paused") }
        else if agent.isPublic { labels.append("Public") }
        return labels.joined(separator: "  ·  ")
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                header
                Section {
                    VStack(alignment: .leading, spacing: 20) {
                        if canSeePicks && panel == .picks && !showResearch {
                            HStack {
                                Text("Today’s picks").font(.headline)
                                Spacer()
                                Button(action: onHistory) {
                                    Label("History", systemImage: "clock.arrow.circlepath")
                                        .font(.subheadline).foregroundStyle(Color.appTextSecondary).frame(minHeight: 44)
                                }.accessibilityLabel("Pick history")
                            }.padding(.bottom, -14)
                        }
                        content
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(panel)
                            .transition(.opacity)
                        if showResearch {
                            VStack(spacing: 4) {
                                controls
                                stats
                            }
                        }
                        if canSeePicks && (panel != .picks || showResearch) { history }
                        feedback
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    .padding(.bottom, 54)
                } header: { tabs }
            }
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 148
        } action: { _, pastHeader in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { compact = pastHeader }
        }
        .background(Color.appSurface.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .principal) {
                if compact {
                    HStack(spacing: 8) {
                        AgentMascot(index: agent.spriteIndex, color: accent, size: 25,
                                    identity: agent.id, activity: celebrate ? .happy : status)
                        Text(agent.name).font(.headline).lineLimit(1)
                    }
                    .transition(.opacity)
                }
            }
        }
        .modifier(AgentReaction(playing: $celebrate))
        .onChange(of: status) { _, newStatus in
            if newStatus != .idle { celebrate = false }
        }
        .onChange(of: displayedPickIDs) { previous, current in
            // Live generation owns a full-screen reveal. Only celebrate
            // newly arrived tickets on an already-loaded, visible profile.
            guard motionEnabled, !reduceMotion, status == .idle,
                  let previous, let current, !current.isSubset(of: previous) else { return }
            celebrate = true
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Button(action: reactToTap) {
                AgentMascot(index: agent.spriteIndex, color: accent, size: showResearch ? 118 : 104,
                            mode: .featured, identity: agent.id, activity: emotion)
                    .frame(width: 156, height: showResearch ? 158 : 134).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canAnimateOnTap)
            .sensoryFeedback(.impact(weight: .light), trigger: gesture) { _, new in new != nil }
            // A new tap replaces this task. Live status, incoming picks,
            // scrolling past the hero or leaving the page end it immediately.
            .task(id: gesture) {
                guard let current = gesture else { return }
                try? await Task.sleep(for: current.duration)
                guard !Task.isCancelled, gesture == current else { return }
                gesture = nil
            }
            .onChange(of: canAnimateOnTap) { _, enabled in
                if !enabled { gesture = nil }
            }
            .onDisappear { gesture = nil }
            .accessibilityLabel("Animate \(agent.name)")
            .background {
                RadialGradient(colors: [accent.opacity(0.14), .clear], center: .center,
                               startRadius: 0, endRadius: 155)
                    .frame(width: 310, height: 310).allowsHitTesting(false)
            }
            Text(agent.name).font(.title.bold()).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty {
                Text(subtitle).font(.subheadline).foregroundStyle(Color.appTextSecondary)
                    .multilineTextAlignment(.center).padding(.top, 5)
            }
            if !showResearch {
                stats
                controls
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 14)
    }

    private var stats: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                 count: textSize.isAccessibilitySize ? 2 : 4), spacing: 14) {
            stat("Record", performance?.recordLabel ?? "0-0")
            stat("Net units", canSeePicks ? performance?.netUnitsLabel ?? "0.00u" : nil,
                 color: (performance?.netUnits ?? 0) == 0 ? .primary : (performance?.netUnits ?? 0) > 0 ? .appWin : .appLoss)
            stat("Win rate", winRate)
            stat("Streak", performance?.currentStreakLabel ?? "—")
        }
        .padding(.vertical, 22)
    }

    private func stat(_ title: String, _ value: String?, color: Color = .primary) -> some View {
        VStack(spacing: 4) {
            Group {
                if let value { Text(value).foregroundStyle(color) }
                else { Image(systemName: "lock.fill").accessibilityLabel("Locked") }
            }
            .font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            Text(title).font(.caption).foregroundStyle(Color.appTextSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Panel.allCases, id: \.self) { tab in
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { panel = tab }
                } label: {
                    Text(tab.rawValue).font(.subheadline.weight(.semibold))
                        .foregroundStyle(panel == tab ? Color.primary : Color.appTextSecondary)
                        .padding(.vertical, 16)
                        .overlay(alignment: .bottom) {
                            if panel == tab {
                                Capsule().fill(Color.primary).frame(height: 2)
                                    .matchedGeometryEffect(id: "profileTab", in: selection)
                            }
                        }
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(panel == tab ? .isSelected : [])
            }
        }
        .background(Color.appSurface)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder private var content: some View {
        if !canSeePicks {
            ContentUnavailableView("Unlock agent \(panel.rawValue.lowercased())", systemImage: "lock",
                                   description: Text("Upgrade to see this agent’s picks and results."))
        } else {
            switch panel {
            case .picks:
                if store.snapshot == nil {
                    if case .failed = store.snapshotLoadState {
                        message("Couldn’t load picks. Pull down to retry.")
                    } else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
                } else { picks }
            case .performance:
                if store.performanceLoadState == .loading || store.performanceLoadState == .idle {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                } else if case .failed = store.performanceLoadState {
                    message("Couldn’t load performance. Pull down to retry.")
                } else {
                    AgentPerformanceCharts(items: store.performancePicks.map(AgentBetItem.pick)
                                            + store.performanceParlays.map(AgentBetItem.parlay),
                                           preferredSports: agent.preferredSports)
                }
            case .activity:
                AgentTimeline(agent: agent, performance: performance, todaysPicks: store.todaysPicks,
                              todaysParlays: store.todaysParlays, todaysRun: store.todaysGenerationRun)
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
    }

    private var history: some View {
        Button(action: onHistory) {
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath")
                Text("Pick history").font(.subheadline.weight(.medium))
                Spacer()
                if store.historyLoadState == .loading { ProgressView() }
                else if case .failed = store.historyLoadState {
                    Text("Pull to retry").font(.caption).foregroundStyle(.secondary)
                } else { Text("\(store.fullBetHistory.count)").font(.subheadline).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct AgentProfileActions<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @ViewBuilder let content: Content

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        layout { content }
    }
}

struct AgentProfileAction: View {
    let title: String
    let icon: String
    var prominent = false
    var busy = false
    var status: Bool? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if busy { ProgressView().controlSize(.small) }
                else { Image(systemName: icon).contentTransition(.symbolEffect(.replace)) }
                Text(title).lineLimit(2).minimumScaleFactor(0.8)
                if let status {
                    Circle().fill(status ? Color.appWin : .secondary).frame(width: 6, height: 6)
                }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(prominent ? Color.black : .white)
            .background(prominent ? Color.white : .white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain).disabled(busy)
    }
}

struct AgentProfilePicks: View {
    let items: [AgentBetItem]
    let accent: Color
    var showDates = false
    let onSelect: (Int) -> Void
    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { onSelect(index) } label: {
                    HStack(spacing: 12) {
                        switch item {
                        case .pick(let pick):
                            let teams = PickTicketFormat.splitMatchup(pick.matchup)
                            HStack(spacing: -10) {
                                ForEach(Array(teams.prefix(2).enumerated()), id: \.offset) { _, team in
                                    PickTeamAvatar(visual: PickTicketFormat.teamVisual(team, sport: pick.sport), size: 27)
                                }
                                if teams.isEmpty { Image(systemName: "sportscourt").foregroundStyle(accent) }
                            }
                            .frame(width: 44)
                            summary(pick.pickSelection, detail: pick.matchup, odds: pick.odds, item: item)
                        case .parlay(let ticket):
                            Image(systemName: "square.stack.3d.up").font(.title3).foregroundStyle(accent)
                                .frame(width: 44, height: 44).background(accent.opacity(0.11), in: Circle())
                            summary("\(ticket.displayLegsCount)-leg \(ticket.isWeekly ? "weekly " : "")parlay",
                                    detail: ticket.legs.map(\.pickSelection).joined(separator: " · "),
                                    odds: ticket.combinedOdds, item: item)
                        }
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 15).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 56)
            }
        }
    }
    @ViewBuilder private func summary(_ title: String, detail: String, odds: String?, item: AgentBetItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.body.weight(.semibold)).lineLimit(2)
            if showDates {
                Text(PickTicketFormat.gameDate(item.gameDate)).font(.caption2).foregroundStyle(.secondary)
            }
            Text(detail).font(.caption).foregroundStyle(Color.appTextSecondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .trailing, spacing: 5) {
            Text(odds ?? "—").font(.subheadline.weight(.semibold).monospacedDigit())
            switch item.result {
            case .pending: Text(PickTicketFormat.units(item.units)).foregroundStyle(Color.appTextSecondary)
            case .won: Text("Won").foregroundStyle(Color.appWin)
            case .lost: Text("Lost").foregroundStyle(Color.appLoss)
            case .push: Text("Push").foregroundStyle(.secondary)
            }
        }
        .font(.caption).fixedSize(horizontal: true, vertical: false)
    }
}
