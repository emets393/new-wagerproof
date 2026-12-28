import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// A pin lives in its own hosting controller. Read its actual window frame at
/// tap time so the animation also works after scrolling or dragging a pin.
@MainActor
final class AgentAvatarSources {
    enum Surface: String { case roster, board, picks }
    private let views = NSMapTable<NSString, UIView>.strongToWeakObjects()

    func register(_ view: UIView, id: String, surface: Surface) {
        views.setObject(view, forKey: "\(surface.rawValue)-\(id)" as NSString)
    }

    func frame(id: String, surface: Surface) -> CGRect? {
        guard let view = views.object(forKey: "\(surface.rawValue)-\(id)" as NSString),
              let window = view.window else { return nil }
        let frame = view.convert(view.bounds, to: window)
        return frame.intersects(window.bounds) && frame.width > 0 ? frame : nil
    }
}

struct AgentDeparture {
    let id: String
    let frame: CGRect
    let crown: Int?
}

extension EnvironmentValues {
    @Entry var avatarSources: AgentAvatarSources? = nil
    @Entry var agentDeparture: AgentDeparture? = nil
}

struct AgentAvatarAnchor: UIViewRepresentable {
    let id: String
    let surface: AgentAvatarSources.Surface
    @Environment(\.avatarSources) private var sources

    func makeUIView(context: Context) -> UIView {
        let marker = UIView()
        marker.isUserInteractionEnabled = false
        return marker
    }

    func updateUIView(_ view: UIView, context: Context) {
        sources?.register(view, id: id, surface: surface)
    }
}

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

/// Scroll progress lives outside the page's own state. Only the hero and the
/// toolbar title read it, so scrolling never regroups picks or rebuilds charts.
@MainActor
@Observable
final class AgentProfileScroll {
    var collapse: CGFloat = 0
    /// The tabs have reached the toolbar. Read by tab taps, never by layout.
    @ObservationIgnored var tabsPinned = false
    var compact: Bool { collapse >= 0.95 }
    var handoff: CGFloat { min(1, max(0, (collapse - 0.68) / 0.32)) }
}

/// The "Check again" control beside Today's picks. Owners only.
struct AgentCheckAgain {
    let runsLeft: Int?
    /// The research card is open, so the control closes it.
    var isOpen = false
    let action: () -> Void
}

/// The heading above today's picks, and a short live status beside it.
struct AgentSlateHeading {
    var title = "Today’s picks"
    var status: String? = nil
}

/// Shared profile shell. The owner and public routes own their actions, modals and access checks.
struct AgentProfilePage<Status: View, Controls: View, Today: View, Feedback: View, Footer: View>: View {
    let store: AgentDetailStore
    let agent: Agent
    let performance: AgentPerformance?
    let canSeePicks: Bool
    let generating: Bool
    /// Today’s confirmed tickets stay visible while the next check runs.
    let todayItems: [AgentBetItem]
    /// Everything live, used to notice newly arrived tickets.
    let displayedPicks: [AgentBetItem]
    var owner = false
    /// Changes when the owner pulls to refresh, so a visible Activity tab reloads.
    var refreshCount = 0
    var checkAgain: AgentCheckAgain? = nil
    var heading = AgentSlateHeading()
    var message: AgentVoice.Message? = nil
    let onHistory: () -> Void
    /// Opens one day's tickets at the tapped position.
    let onSelect: ([AgentBetItem], Int) -> Void
    // Store builders, not five fully materialized view trees. SwiftUI captures
    // this page for the pinned tabs, including while the hero is animating.
    /// Sits beside the sports, on the same line.
    @ViewBuilder let status: () -> Status
    /// Sits under the four metrics.
    @ViewBuilder let controls: () -> Controls
    /// Run progress, the first-use swipe, or the empty state.
    @ViewBuilder let today: () -> Today
    @ViewBuilder let feedback: () -> Feedback
    /// Shown under every tab.
    @ViewBuilder let footer: () -> Footer

    private enum Panel: String, CaseIterable { case picks = "Picks", performance = "Performance", activity = "Activity" }
    @State private var panel: Panel = {
        #if DEBUG
        if AgentProfilePreview.enabled,
           let name = UserDefaults.standard.string(forKey: "agentPreviewPanel"),
           let panel = Panel(rawValue: name) { return panel }
        #endif
        return .picks
    }()
    @Environment(\.agentDeparture) private var departure
    @State private var arrived = false
    @State private var scroll = AgentProfileScroll()
    @State private var viewport: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    private var origin: CGRect? {
        guard !reduceMotion, !arrived, departure?.id == agent.id else { return nil }
        return departure?.frame
    }
    private var crown: Int? { departure?.id == agent.id ? departure?.crown : nil }
    private var avatarHeight: CGFloat { showResearch ? 158 : 134 }
    private var avatarSize: CGFloat { showResearch ? 118 : 104 }
    @State private var celebrate = false
    @Environment(\.rosterMotionEnabled) private var motionEnabled
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    private var accent: Color { AgentColorPalette.primary(for: agent.avatarColor) }
    private var mascotStatus: AgentMascot.Activity {
        if generating {
            // The bubble already shows progress. Keep the face visible while
            // the server queues the check or before its first snapshot arrives.
            guard let run = store.liveRunState else { return .waiting }
            if run.isTerminal { return run.isSuccessful ? .refresh : .failed }
            // A tool label can persist across phases. Use the actual
            // run phase from generateV3Picks for the agent's expression.
            switch run.metadata.phase {
            case "queued", "starting": return .waiting
            case "loading_slate": return .searching
            case "analyzing": return (run.metadata.toolCalls ?? 0) > 0 ? .reading : .working
            case "finalizing", "submitting": return .streaming
            case "done": return .refresh
            default: return .working
            }
        }
        if case .failed = store.snapshotLoadState { return .failed }
        if store.lastGenerationError != nil { return .failed }
        if !agent.isActive { return .sleeping }
        return .idle
    }

    /// The first swipe and a run with nothing to show yet get the larger avatar.
    private var showResearch: Bool { owner && canSeePicks && todayItems.isEmpty }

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

    var body: some View {
        let status = mascotStatus
        ScrollViewReader { proxy in
            List {
                header(status)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    .id("agent.hero")
                    .pickListRow(inset: 0)
                Section {
                    Color.clear.frame(height: 6).id("agent.panel").pickListRow(inset: 0)
                    Group {
                        if panel == .picks && canSeePicks {
                            // Each ticket must remain a direct row for native swipe actions.
                            content
                        } else {
                            // Short panels still need enough height to keep the tabs pinned.
                            VStack(alignment: .leading, spacing: 0) { content }
                                .frame(maxWidth: .infinity, minHeight: max(0, viewport - 60), alignment: .topLeading)
                        }
                    }
                    .opacity(origin == nil ? 1 : 0)
                    .pickListRow(inset: 20)
                    footer()
                        .padding(.top, 20)
                        .padding(.bottom, 54)
                        .opacity(origin == nil ? 1 : 0)
                        .pickListRow(inset: 20)
                } header: {
                    tabs(proxy)
                        .opacity(origin == nil ? 1 : 0)
                        .textCase(nil)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                .listSectionSeparator(.hidden)
            }
            .pickListStyle()
            #if DEBUG
            .task {
                guard AgentProfilePreview.enabled, UserDefaults.standard.bool(forKey: "agentDetailScrollQA") else { return }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                proxy.scrollTo("agent.panel", anchor: .top)
            }
            #endif
            .modifier(TicketDeleteFailure(store: owner ? store : nil))
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { viewport = $0 }
            .onScrollGeometryChange(for: CGFloat.self) { [avatarHeight] geometry in
                let y = geometry.contentOffset.y + geometry.contentInsets.top
                return min(1, max(0, y / avatarHeight))
            } action: { _, progress in
                // Only transforms change. Resizing the scroll content here would
                // move the scroll offset itself and produce a jump on short pages.
                scroll.collapse = progress
            }
            .onScrollGeometryChange(for: Bool.self) { [headerHeight] geometry in
                headerHeight > 0 && geometry.contentOffset.y + geometry.contentInsets.top >= headerHeight - 1
            } action: { _, pinned in scroll.tabsPinned = pinned }
            .toolbar {
                let title = ToolbarItem(placement: .principal) {
                    AgentProfileToolbarTitle(agent: agent, accent: accent, activity: celebrate ? .happy : status,
                                             crown: crown, scroll: scroll) {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) {
                            proxy.scrollTo("agent.hero", anchor: .top)
                        }
                    }
                }
                // Duo can move the actions to its vertical rail. Keep the avatar
                // and name together over the list, even with a long agent name.
                if #available(iOS 27.1, *) {
                    title.axisBehavior(.horizontalOnly)
                } else {
                    title
                }
            }
        }
        .task(id: agent.id) {
            guard origin != nil else { return }
            // Give SwiftUI one frame to lay out the destination at the tap point.
            try? await Task.sleep(for: .milliseconds(17))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.44, bounce: 0.10)) { arrived = true }
        }
        .background(Color.appSurface.ignoresSafeArea())
        .modifier(AgentReaction(playing: $celebrate))
        .onChange(of: status) { _, newStatus in
            if newStatus != .idle { celebrate = false }
        }
        .onChange(of: displayedPickIDs) { previous, current in
            // Live generation owns a full-screen reveal. Only celebrate
            // newly arrived tickets on an already-loaded, visible profile.
            guard motionEnabled, !reduceMotion, mascotStatus == .idle,
                  let previous, let current, !current.isSubset(of: previous) else { return }
            celebrate = true
        }
    }

    private func header(_ mascot: AgentMascot.Activity) -> some View {
        VStack(spacing: 0) {
            AgentProfileHero(agent: agent, performance: performance, accent: accent, status: mascot, crown: crown, origin: origin,
                             avatarHeight: avatarHeight, avatarSize: avatarSize, scroll: scroll, celebrate: celebrate,
                             message: panel == .picks ? message : nil)
                .zIndex(2)
            Group {
                let layout = textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 11))
                layout {
                    if !agent.preferredSports.isEmpty { sports }
                    self.status()
                }
                .frame(minHeight: 44)
                .padding(.top, 2)
                stats
                controls()
            }
            .opacity(origin == nil ? 1 : 0)
        }
        .padding(.horizontal, 20).padding(.bottom, 10)
    }

    /// Icons only, so a tap names each league.
    private var sports: some View {
        Menu {
            Section("Active sports") {
                ForEach(agent.preferredSports, id: \.self) { sport in
                    Label(sport.label, systemImage: sport.sfSymbol)
                }
            }
        } label: {
            AgentSportCircles(sports: agent.preferredSports, size: 26)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var stats: some View {
        ViewThatFits(in: .horizontal) {
            if !textSize.isAccessibilitySize {
                HStack(spacing: 12) { metrics }
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                metrics
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    @ViewBuilder private var metrics: some View {
        stat("Record", (performance?.recordLabel ?? "0-0").replacingOccurrences(of: "-", with: "–"))
        stat("Net units", canSeePicks ? AgentTally.units(performance?.netUnits ?? 0) : nil,
             color: AgentTally.tint(performance?.netUnits ?? 0))
        stat("Win rate", winRate)
        stat("Streak", (performance?.currentStreak ?? 0) == 0 ? "—" : performance?.currentStreakLabel ?? "—",
             color: AgentTally.tint(Double(performance?.currentStreak ?? 0)))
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
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func tabs(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 0) {
            ForEach(Panel.allCases, id: \.self) { tab in
                Button {
                    guard panel != tab else { return }
                    let pinned = scroll.tabsPinned
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { panel = tab }
                    // Each tab opens at its top with the header still tucked away.
                    if pinned { proxy.scrollTo("agent.panel", anchor: .top) }
                } label: {
                    Text(tab.rawValue).font(.subheadline.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .lineLimit(1).minimumScaleFactor(0.7)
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
                Group {
                    if store.snapshot == nil {
                        if case .failed = store.snapshotLoadState {
                            message("Couldn’t load picks. Pull down to retry.")
                        } else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
                    } else {
                        AgentWeekFeed(store: store, owner: owner, agent: agent, todayItems: todayItems, generating: generating,
                                      accent: accent, checkAgain: checkAgain, heading: heading, onSelect: onSelect) { today() }
                    }
                    history.padding(.top, 14)
                    Divider()
                    feedback()
                }
            case .performance:
                if store.performancePicks.isEmpty && store.performanceParlays.isEmpty
                    && (store.performanceLoadState == .loading || store.performanceLoadState == .idle) {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                } else if case .failed = store.performanceLoadState {
                    message("Couldn’t load performance. Pull down to retry.")
                } else {
                    AgentPerformanceCharts(agentID: agent.id, items: AgentTally.items(in: store), preferredSports: agent.preferredSports)
                }
            case .activity:
                if store.snapshot == nil {
                    if case .failed = store.snapshotLoadState {
                        message("Couldn’t load activity. Pull down to retry.")
                    } else { ProgressView().frame(maxWidth: .infinity, minHeight: 160) }
                } else {
                    AgentTimeline(store: store, agent: agent, owner: owner, generating: generating,
                                  refreshCount: refreshCount)
                }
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
                Text("Show full history").font(.subheadline.weight(.medium))
                Spacer()
                if store.performanceLoadState == .loading { ProgressView() }
                else if case .failed = store.performanceLoadState {
                    Text("Pull to retry").font(.caption).foregroundStyle(.secondary)
                } else { Text("\(AgentTally.items(in: store).count)").font(.subheadline).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Divider() }
    }
}

/// Avatar and name. This view owns tap reactions and the scroll transforms.
private struct AgentProfileHero: View {
    let agent: Agent
    let performance: AgentPerformance?
    let accent: Color
    let status: AgentMascot.Activity
    let crown: Int?
    let origin: CGRect?
    let avatarHeight: CGFloat
    let avatarSize: CGFloat
    let scroll: AgentProfileScroll
    let celebrate: Bool
    let message: AgentVoice.Message?
    @State private var messageTaps = 0
    @State private var gesture: ProfileGesture?
    @State private var nextGesture = 0
    @Environment(\.scenePhase) private var scene
    @Environment(\.rosterMotionEnabled) private var motionEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canAnimateOnTap: Bool {
        status == .idle && !celebrate && !scroll.compact && motionEnabled && !reduceMotion && scene == .active
    }

    private var emotion: AgentMascot.Activity {
        guard status == .idle else { return status }
        if celebrate { return .done }
        return canAnimateOnTap ? (gesture?.action ?? .idle) : .idle
    }

    private var canShowMessage: Bool {
        message != nil && !scroll.compact && scene == .active
    }

    private func reactToTap() {
        if canShowMessage { messageTaps += 1 }
        guard canAnimateOnTap else { return }
        gesture = ProfileGesture.cycle[nextGesture]
        nextGesture = (nextGesture + 1) % ProfileGesture.cycle.count
    }

    var body: some View {
        VStack(spacing: 0) {
            let start = origin
            let progress = reduceMotion ? 0 : scroll.collapse
            Button(action: reactToTap) {
                AgentMascot(index: agent.spriteIndex, color: accent, size: avatarSize,
                            mode: .featured, identity: agent.id, activity: emotion, crownRank: crown)
                    .visualEffect { face, proxy in
                        let target = proxy.frame(in: .global)
                        let scale = start.map { $0.width / max(1, target.width) } ?? (1 - 0.69 * progress)
                        return face.scaleEffect(scale)
                            .offset(x: start.map { $0.midX - target.midX } ?? (-56 * progress),
                                    y: start.map { $0.midY - target.midY } ?? (target.height * 0.45 * progress))
                    }
                    .frame(width: 156, height: avatarHeight).contentShape(Circle())
            }
            .zIndex(2)
            .opacity(1 - scroll.handoff)
            .buttonStyle(.plain)
            // SwiftUI dims a disabled button, including the sleeping and
            // researching artwork. Gate just the optional tap reaction.
            .allowsHitTesting(canAnimateOnTap || canShowMessage)
            .accessibilityHidden(!canAnimateOnTap && !canShowMessage)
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
            .accessibilityLabel(canShowMessage ? "Another message from \(agent.name)" : "Animate \(agent.name)")
            .background {
                RadialGradient(colors: [accent.opacity(0.14), .clear], center: .center,
                               startRadius: 0, endRadius: 155)
                    .frame(width: 310, height: 310).allowsHitTesting(false)
                    .opacity(start == nil ? 1 - scroll.collapse : 0)
            }
            // Use the portrait's footprint even when the message arrives after the hero.
            .frame(maxWidth: .infinity)
            .overlay {
                if let message {
                    GeometryReader { bounds in
                        let space = max(0, bounds.size.width / 2 - avatarSize * 0.45)
                        AgentProfileBubble(message: message, accent: accent, taps: messageTaps)
                            .id(message)
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            .frame(maxWidth: 175)
                            // Borrow a little of the outer gutter when the
                            // side toolbar narrows the available speech area.
                            .padding(.leading, -10)
                            .frame(width: space, height: bounds.size.height, alignment: .trailing)
                            .offset(y: -8)
                    }
                    .opacity(start == nil ? max(0, 1 - 2 * scroll.collapse) : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(scroll.compact)
                }
            }
            HStack(spacing: 4) {
                Text(agent.name).font(.title.bold()).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                let status = AgentGradeStamp.status(performance)
                if case .graded = status {
                    AgentGradeButton(status: status)
                }
            }
                .task(id: performance) { AgentGradeStamp.request(performance) }
                .allowsHitTesting(!scroll.compact)
                .scaleEffect(1 - 0.38 * progress)
                .offset(x: 14 * progress)
                .opacity(start == nil ? 1 - scroll.handoff : 0)
                .accessibilityHidden(scroll.compact)
        }
    }
}

/// The compact avatar and name. A tap returns to the full header.
private struct AgentProfileToolbarTitle: View {
    let agent: Agent
    let accent: Color
    let activity: AgentMascot.Activity
    let crown: Int?
    let scroll: AgentProfileScroll
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                AgentMascot(index: agent.spriteIndex, color: accent, size: 27,
                            identity: agent.id, activity: activity, crownRank: crown)
                Text(agent.name).font(.headline).lineLimit(2)
                    .multilineTextAlignment(.center).minimumScaleFactor(0.8)
                    .allowsTightening(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(scroll.handoff)
        .offset(y: reduceMotion ? 0 : 8 * (1 - scroll.handoff))
        .allowsHitTesting(scroll.compact)
        .accessibilityHidden(!scroll.compact)
        .accessibilityHint("Scrolls to the top")
    }
}

/// Owner control beside the sports. Pausing (`isActive`) and scheduling
/// (`autoGenerate`) are separate settings: the switch only pauses or resumes,
/// and the label opens the schedule. An unscheduled agent can still check on app open.
struct AgentAutopilotControl: View {
    let agent: Agent
    let busy: Bool
    let onSchedule: () -> Void
    let onSetActive: (Bool) -> Void

    var body: some View {
        HStack(spacing: 11) {
            if !agent.preferredSports.isEmpty {
                Capsule().fill(.white.opacity(0.14)).frame(width: 1, height: 15).accessibilityHidden(true)
            }
            Button(action: onSchedule) {
                HStack(spacing: 5) {
                    Image(systemName: agent.isActive ? (agent.autoGenerate ? "bolt.fill" : "play.fill") : "moon.zzz.fill")
                        .foregroundStyle(agent.isActive ? Color.appWin : .appTextSecondary)
                        .contentTransition(.symbolEffect(.replace))
                    Text(agent.isActive ? (agent.autoGenerate ? "Autopilot" : "Active") : "Paused")
                        .contentTransition(.opacity)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the schedule")
            Toggle(isOn: Binding(get: { agent.isActive }, set: { onSetActive($0) })) {
                Text("Agent active")
            }
            .toggleStyle(AgentCompactSwitchStyle())
            .disabled(busy)
        }
        .font(.footnote.weight(.medium))
        .sensoryFeedback(.selection, trigger: agent.isActive)
    }
}

/// Read-only status for someone else's paused agent.
struct AgentPausedLabel: View {
    var body: some View {
        Label("Paused", systemImage: "moon.zzz.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(Color.appTextSecondary)
    }
}

/// UISwitch is too tall for this line. Same behavior, with a 44 pt touch area.
private struct AgentCompactSwitchStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Color.appWin : .white.opacity(0.22))
                .frame(width: 35, height: 21)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).frame(width: 17, height: 17).padding(2)
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: configuration.isOn)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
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

// MARK: - Picks feed

/// Game dates follow the snapshot's Eastern cutoff. Run times and the day
/// headings above those times use the viewer's calendar together.
struct AgentDay {
    static let slate = AgentDay(timeZone: TimeZone(identifier: "America/New_York") ?? .current)
    static var local: AgentDay { AgentDay(timeZone: .current) }

    private let calendar: Calendar

    private init(timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    func key(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    var today: String { key(Date()) }

    func key(daysAgo days: Int) -> String {
        key(calendar.date(byAdding: .day, value: -days, to: Date()) ?? Date())
    }

    func date(_ key: String) -> Date? {
        let parts = key.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// "Today", "Yesterday", "Tomorrow", then "Sun, Dec 20".
    func label(_ key: String) -> String {
        guard let date = date(key) else { return key }
        let local = calendar
        if local.isDateInToday(date) { return "Today" }
        if local.isDateInYesterday(date) { return "Yesterday" }
        if local.isDateInTomorrow(date) { return "Tomorrow" }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return date.formatted(local.isDate(date, equalTo: Date(), toGranularity: .year) ? style : style.year())
    }

    func short(_ key: String) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return date(key)?.formatted(style) ?? key
    }

    /// Postgres sends anywhere from zero to six fractional digits. Drop them.
    static func instant(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let whole = raw.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: " ", with: "T")
        return iso.date(from: whole)
    }

    private static let iso = ISO8601DateFormatter()
}

/// Record and units for any set of tickets. A parlay counts once.
struct AgentTally {
    private(set) var wins = 0
    private(set) var losses = 0
    private(set) var pushes = 0
    private(set) var pending = 0
    private(set) var net = 0.0
    /// Stakes on won and lost tickets. A push returns its stake.
    private(set) var risked = 0.0

    init(_ items: [AgentBetItem]) {
        for item in items {
            switch item.result {
            case .won: wins += 1; risked += item.units
            case .lost: losses += 1; risked += item.units
            case .push: pushes += 1
            case .pending: pending += 1
            }
            net += item.netUnitsContribution
        }
    }

    var graded: Int { wins + losses + pushes }
    var record: String { "\(wins)–\(losses)" + (pushes > 0 ? "–\(pushes)" : "") }
    var winShare: Double? { wins + losses > 0 ? Double(wins) / Double(wins + losses) : nil }

    static func units(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == 0 { return "0.00u" }
        return (rounded > 0 ? "+" : "−") + String(format: "%.2fu", abs(rounded))
    }

    static func tint(_ value: Double) -> Color { value == 0 ? .primary : value > 0 ? .appWin : .appLoss }

    /// Every loaded ticket once. The snapshot's copies go first because it
    /// refreshes more often than the full history.
    @MainActor
    static func items(in store: AgentDetailStore) -> [AgentBetItem] {
        let deleted = store.locallyDeletedItemIds
        var seen = Set<String>()
        let picks = store.todaysPicks + store.performancePicks + store.pickHistory
        let parlays = store.todaysParlays + store.weeklyParlays + store.performanceParlays + store.parlayHistory
        return (picks.map(AgentBetItem.pick) + parlays.map(AgentBetItem.parlay))
            .filter { !deleted.contains($0.id) && seen.insert($0.id).inserted }
    }

    static func chronological(_ lhs: AgentBetItem, _ rhs: AgentBetItem) -> Bool {
        (lhs.gameDate, lhs.createdAt, lhs.id) < (rhs.gameDate, rhs.createdAt, rhs.id)
    }
}

/// Today's tickets, then each of the previous six days, including days without picks.
struct AgentWeekFeed<TodayContent: View>: View {
    let store: AgentDetailStore
    let owner: Bool
    let agent: Agent
    let todayItems: [AgentBetItem]
    let generating: Bool
    let accent: Color
    let checkAgain: AgentCheckAgain?
    let heading: AgentSlateHeading
    let onSelect: ([AgentBetItem], Int) -> Void
    @ViewBuilder let todayContent: TodayContent

    private struct Day: Identifiable {
        let id: String
        let items: [AgentBetItem]
    }

    var body: some View {
        let key = AgentDay.slate.today
        let live = todayItems.sorted(by: AgentTally.chronological)
        Group {
            HStack {
                Text(heading.title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let status = heading.status {
                    HStack(spacing: 6) {
                        Circle().fill(Color.appWin).frame(width: 6, height: 6).accessibilityHidden(true)
                        Text(status)
                    }
                    .font(.footnote.weight(.medium)).foregroundStyle(Color.appTextSecondary)
                } else if let checkAgain {
                    Button(action: checkAgain.action) {
                        Label(checkAgain.isOpen ? "Close" : "Check again", systemImage: checkAgain.isOpen ? "xmark" : "arrow.clockwise")
                            .font(.footnote.weight(.medium)).foregroundStyle(Color.appTextSecondary)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(checkAgain.runsLeft.map { "\($0) manual \($0 == 1 ? "run" : "runs") left today" } ?? "")
                }
            }
            .frame(minHeight: 44)
            .padding(.top, 6)
            // The owner's research card changes form but never leaves the feed.
            if owner || generating || live.isEmpty { todayContent }
            if !live.isEmpty {
                AgentProfilePicks(items: live, accent: accent, day: key, ownerStore: owner ? store : nil) { onSelect(live, $0) }
            }
            past(live: live, today: key)
        }
    }

    @ViewBuilder private func past(live: [AgentBetItem], today: String) -> some View {
        let ready = store.performanceLoadState == .loaded || !store.performancePicks.isEmpty
        if ready {
            let days = pastDays(excluding: Set(live.map(\.id)))
            if !days.isEmpty {
                let week = AgentTally(days.flatMap(\.items) + live.filter { $0.gameDate <= today })
                Group {
                    HStack(spacing: 7) {
                        Text("Last 7 days").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        if week.graded > 0 { result(week) }
                    }
                    .padding(.top, 20)
                    .overlay(alignment: .top) { Divider() }
                    .padding(.top, 14)
                    ForEach(days) { day in
                        if day.id != days.first?.id { Divider().padding(.top, 4) }
                        HStack(spacing: 7) {
                            Text(AgentDay.slate.label(day.id)).font(.subheadline.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            Spacer(minLength: 8)
                            summary(day.items)
                        }
                        .padding(.top, 16).padding(.bottom, day.items.isEmpty ? 12 : 2)
                        if !day.items.isEmpty {
                            AgentProfilePicks(items: day.items, accent: accent, day: day.id, ownerStore: owner ? store : nil) { onSelect(day.items, $0) }
                        }
                    }
                }
            }
        } else if case .failed = store.performanceLoadState {
            Text("Couldn’t load the last 7 days. Pull down to retry.")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 90)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 90)
        }
    }

    private func pastDays(excluding live: Set<String>) -> [Day] {
        let byDay = Dictionary(grouping: AgentTally.items(in: store).filter { !live.contains($0.id) }, by: \.gameDate)
        // An agent has no quiet days before it existed.
        let created = AgentDay.instant(agent.createdAt).map(AgentDay.slate.key)
        return (1...6).compactMap { offset in
            let key = AgentDay.slate.key(daysAgo: offset)
            let items = (byDay[key] ?? []).sorted(by: AgentTally.chronological)
            if items.isEmpty, let created, key < created { return nil }
            return Day(id: key, items: items)
        }
    }

    private func result(_ tally: AgentTally) -> some View {
        HStack(spacing: 7) {
            Text(tally.record).foregroundStyle(Color.appTextSecondary)
            Text(AgentTally.units(tally.net)).foregroundStyle(AgentTally.tint(tally.net))
        }
        .font(.footnote.weight(.medium).monospacedDigit())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func summary(_ items: [AgentBetItem]) -> some View {
        let tally = AgentTally(items)
        if tally.graded > 0 { result(tally) }
        else {
            Text(items.isEmpty ? "No picks" : "\(tally.pending) pending")
                .font(.footnote.weight(.medium)).foregroundStyle(Color.appTextSecondary)
        }
    }
}

struct AgentProfilePicks: View {
    let items: [AgentBetItem]
    let accent: Color
    var showDates = false
    /// The day these rows sit under. Tickets for another day name it.
    var day: String? = nil
    var ownerStore: AgentDetailStore?
    let onSelect: (Int) -> Void
    var body: some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            AgentTicketSwipe(item: item, ownerStore: ownerStore, inHistory: showDates,
                             onSelect: { onSelect(index) }) {
                AgentTicketSummary(item: item, accent: accent, day: day, showDates: showDates, isActive: true)
                    .padding(.vertical, 11).contentShape(Rectangle())
            }
            .overlay(alignment: .bottom) {
                if index < items.count - 1 { Divider().padding(.leading, 55) }
            }
        }
    }
}

/// The profile owns swipe actions, while the roster owns horizontal scrolling.
/// Share only the presentation so those recognizers never compete.
struct AgentTicketSummary: View {
    let item: AgentBetItem
    let accent: Color
    let day: String?
    var showDates = false
    let isActive: Bool

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.rosterMotionEnabled) private var animateReasons
    @ScaledMetric(relativeTo: .caption) private var reasonSize: CGFloat = 13

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                switch item {
                case .pick(let pick):
                    let teams = PickTicketFormat.splitMatchup(pick.matchup)
                    teamPair(teams, sport: pick.sport)
                    summary(pick.pickSelection, mark: Self.mark(pick),
                            detail: [Self.matchup(teams, pick: pick), pick.sport.label],
                            odds: pick.odds, item: item)
                case .parlay(let ticket):
                    Image(systemName: "square.stack.3d.up").font(.title3).foregroundStyle(accent)
                        .frame(width: 43, height: 43).background(accent.opacity(0.11), in: Circle())
                    summary("\(ticket.displayLegsCount)-leg \(ticket.isWeekly ? "weekly " : "")parlay", mark: nil,
                            detail: [ticket.legs.map(\.pickSelection).joined(separator: ", ")],
                            odds: ticket.combinedOdds, item: item)
                }
            }
            let reasons = item.rowReasons
            if !reasons.isEmpty {
                HomeReasonLine(reasons: reasons, seed: item.id, size: reasonSize,
                               isActive: animateReasons && isActive, maxLines: typeSize.isAccessibilitySize ? 4 : 2)
                    .padding(.leading, typeSize.isAccessibilitySize ? 0 : 55)
                    .accessibilityLabel(reasons.map(\.spoken).joined(separator: ". "))
            }
        }
    }

    /// Away above, home below and to the right.
    @ViewBuilder private func teamPair(_ teams: [String], sport: AgentSport) -> some View {
        ZStack(alignment: .topLeading) {
            if teams.count == 2 {
                PickTeamAvatar(visual: PickTicketFormat.teamVisual(teams[0], sport: sport), size: 29)
                PickTeamAvatar(visual: PickTicketFormat.teamVisual(teams[1], sport: sport), size: 29)
                    .background(Circle().fill(Color.appSurface).padding(-1.5))
                    .offset(x: 14, y: 18)
            } else {
                Image(systemName: sport.sfSymbol).foregroundStyle(accent).frame(width: 43, height: 47)
            }
        }
        .frame(width: 43, height: 47, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func dateText(_ item: AgentBetItem) -> String? {
        guard !item.gameDate.isEmpty, showDates || (day != nil && day != item.gameDate) else { return nil }
        let label = AgentDay.slate.label(item.gameDate)
        if !showDates, case .parlay(let ticket) = item, ticket.isWeekly { return "Through \(label)" }
        return label
    }

    @ViewBuilder private func summary(_ title: String, mark: HomeMarketMark?, detail: [String], odds: String?,
                                      item: AgentBetItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let mark { mark }
                // The price or total is often the last word of a long team name.
                Text(title).font(.callout.weight(.semibold)).multilineTextAlignment(.leading)
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            }
            Text((detail + [dateText(item)].compactMap { $0 }).filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(Color.appTextSecondary).lineLimit(2).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        VStack(alignment: .trailing, spacing: 4) {
            Text(odds ?? "—").font(.subheadline.weight(.medium).monospacedDigit())
            switch item.result {
            case .pending:
                Text(item.gameDate < AgentDay.slate.today ? "Pending" : PickTicketFormat.units(item.units))
                    .foregroundStyle(Color.appTextSecondary)
            case .won: Text("Won · \(AgentTally.units(item.netUnitsContribution))").foregroundStyle(Color.appWin)
            case .lost: Text("Lost · \(AgentTally.units(item.netUnitsContribution))").foregroundStyle(Color.appLoss)
            case .push: Text("Push").foregroundStyle(.secondary)
            }
        }
        .font(.caption.monospacedDigit()).fixedSize(horizontal: true, vertical: false)
    }

    private static func matchup(_ teams: [String], pick: AgentPick) -> String {
        guard teams.count == 2 else { return pick.matchup }
        return teams.map { PickTicketFormat.teamCode($0, sport: pick.sport) }.joined(separator: " @ ")
    }

    /// The same marks as the Picks feed. Nil when the bet type is not one it knows.
    private static func mark(_ pick: AgentPick) -> HomeMarketMark? {
        let bet = pick.betType.lowercased()
        // Whole words only, so "Thunder" never reads as an under.
        let words = Set((pick.pickSelection.lowercased() + " " + bet)
            .split(whereSeparator: { !$0.isLetter }).map(String.init))
        let direction = pick.propDirection?.lowercased()
        let side: HomePick.Side = direction == "over" || words.contains("over") ? .over
            : direction == "under" || words.contains("under") ? .under : .undecided
        switch AgentMarket(pick) {
        case .prop:
            return HomeMarketMark(market: .prop, side: side, isTouchdown: pick.propMarket == "player_anytime_td")
        case .moneyline: return HomeMarketMark(market: .moneyline, side: .home)
        case .spread: return HomeMarketMark(market: .spread, side: .home)
        case .total, .teamTotal: return HomeMarketMark(market: .total, side: side)
        case .parlay, .other: return nil
        }
    }
}

/// Market groups for feed marks and the Performance breakdown.
enum AgentMarket: String, CaseIterable, Identifiable {
    case spread = "Spread", moneyline = "Moneyline", total = "Total", teamTotal = "Team total"
    case prop = "Player props", parlay = "Parlays", other = "Other"
    var id: String { rawValue }

    init(_ pick: AgentPick) {
        let bet = pick.betType.lowercased().replacingOccurrences(of: "_", with: " ")
        if pick.propMarket != nil || bet.contains("prop") { self = .prop }
        else if bet.contains("moneyline") || bet == "ml" { self = .moneyline }
        else if bet.contains("spread") || bet.contains("run line") || bet.contains("runline") { self = .spread }
        else if bet.contains("team total") { self = .teamTotal }
        else if bet.contains("total") || bet.contains("over") || bet.contains("under") { self = .total }
        else { self = .other }
    }

    init(_ item: AgentBetItem) {
        switch item {
        case .pick(let pick): self.init(pick)
        case .parlay: self = .parlay
        }
    }
}
