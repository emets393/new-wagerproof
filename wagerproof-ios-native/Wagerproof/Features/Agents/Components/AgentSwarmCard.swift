import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// How the last review on this page ended.
enum AgentReviewOutcome: Equatable {
    /// `note` carries a follow-up problem, such as a weekly parlay check that failed.
    case picks(Int, note: String? = nil)
    /// The review finished without a pick. The reason comes from the server.
    case pass(String?)
    case failed(String?)
    /// Still running on the server after the app stopped waiting.
    case delayed

    var title: String {
        switch self {
        case .picks(let count, _): count == 1 ? "1 pick fits your strategy" : "\(count) picks fit your strategy"
        case .pass: "Nothing made the cut"
        case .failed: "Review interrupted"
        case .delayed: "Taking longer than usual"
        }
    }

    fileprivate var isProblem: Bool {
        switch self {
        case .failed, .delayed: true
        case .picks, .pass: false
        }
    }
}

/// What started a review. Automatic runs never claim to come from the owner.
enum AgentReviewOrigin {
    case owner
    case automatic
    /// The daily check that runs when the owner opens the app.
    case appOpen
}

/// The owner's daily run allowance, as shown under the swipe.
struct AgentReviewBudget: Equatable {
    let canReview: Bool
    let lockedTitle: String
    let runsLeft: Int?
    let includesWeekly: Bool

    var text: String {
        var parts: [String] = []
        if let runsLeft { parts.append("\(runsLeft) manual \(runsLeft == 1 ? "run" : "runs") left today") }
        if includesWeekly && canReview { parts.append("Includes a weekly parlay check") }
        return parts.joined(separator: " · ")
    }
}

/// Agent Swarm research, the swipe that starts a review, the live review and
/// how it ended. One card changes in place, so picks stay on screen below it.
///
/// Every count comes from `AgentSwarmReport` and every step from the worker's
/// own phases. The rotating lines describe a step and never claim a finding.
struct AgentSwarmCard: View {
    enum Mode: Equatable {
        /// One line above picks that are already live.
        case loading, unavailable, reviewed
        case compact
        case ready
        case reviewing
        case finished(AgentReviewOutcome)
    }

    let agent: Agent
    let accent: Color
    let mode: Mode
    let report: AgentSwarmReport?
    let isLoading: Bool
    let progress: AgentReviewProgress
    let origin: AgentReviewOrigin
    let budget: AgentReviewBudget
    let hasPicks: Bool
    let isRepeat: Bool
    let onReview: () -> Void
    /// Opens the ready card. It never starts a run.
    let onOpen: () -> Void
    let onReload: () -> Void

    @State private var collapsed = false
    @State private var sheet: AgentSwarmSheet.Page?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let green = Color(hex: 0x52E89A)
    static let copy = Color(hex: 0xBFCEC9)

    var body: some View {
        Group {
            switch mode {
            case .loading, .unavailable: EmptyView()
            case .reviewed:
                Label("Today’s review is complete. No current tickets.", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(Color.appTextSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
            case .compact:
                if let report, !report.isUnavailable { compact(report) }
            case .ready: ready.modifier(SwarmSurface())
            case .reviewing: reviewing.modifier(SwarmSurface())
            case .finished(let outcome): finished(outcome).modifier(SwarmSurface(problem: outcome.isProblem))
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 10)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: mode)
        .onChange(of: mode) { _, mode in
            if mode == .reviewing { collapsed = false }
            if case .finished(let outcome) = mode { AccessibilityNotification.Announcement(outcome.title).post() }
        }
        .sheet(item: $sheet) { page in
            AgentSwarmSheet(page: page, report: report, agentName: agent.name, spriteIndex: agent.spriteIndex, accent: accent,
                            progress: progress, outcome: { if case .finished(let outcome) = mode { outcome } else { nil } }())
        }
    }

    // MARK: - Ready

    private func compact(_ report: AgentSwarmReport) -> some View {
        Button { sheet = .info } label: {
            swarmLabel(report, chevron: "chevron.right").modifier(SwarmSurface(padding: 13))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Explains how Agent Swarm works")
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let report {
                Button { sheet = .info } label: { swarmLabel(report, chevron: "chevron.right") }
                    .buttonStyle(.plain)
                    .accessibilityHint("Explains how Agent Swarm works")
                Text(report.summary(agentName: agent.name))
                    .modifier(SwarmCopy()).padding(.top, 12)
                if report.isPartial { reloadRow(report).padding(.top, 4) }
                if !report.isUnavailable {
                    Divider().overlay(.white.opacity(0.08)).padding(.vertical, 12)
                    metrics(report, continues: false)
                }
            } else {
                HStack(spacing: 11) {
                    SwarmGlyph().frame(width: 38, height: 38)
                    Text("Loading Agent Swarm research…").font(.headline)
                    Spacer(minLength: 0)
                    if isLoading { ProgressView() }
                }
                .accessibilityElement(children: .combine)
            }
            Divider().overlay(.white.opacity(0.08)).padding(.vertical, 14)
            if budget.canReview {
                HStack(alignment: .top, spacing: 11) {
                    AgentMascot(index: agent.spriteIndex, color: accent, size: 31).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(isRepeat ? "Check again with \(agent.name)" : "One last check from \(agent.name)").font(.subheadline.weight(.semibold))
                        Text(isRepeat
                             ? "This uses one more review. I’ll check for new opportunities at the latest prices."
                             : "Odds can change. I’ll check the latest prices and only share picks that still fit your strategy.")
                            .modifier(SwarmCopy())
                    }
                }
                .accessibilityElement(children: .combine)
                .padding(.bottom, 16)
            }
            SwipeToGeneratePill(title: budget.canReview ? (isRepeat ? "Swipe to check again" : "Swipe to review today’s picks") : budget.lockedTitle,
                                accent: Self.green, isEnabled: budget.canReview, style: .filled, onCommit: onReview)
            if !budget.text.isEmpty {
                Text(budget.text)
                    .font(.footnote).foregroundStyle(Color.appTextSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.top, 10)
            }
            if budget.runsLeft == 0 {
                let reset = AgentDetailStore.nextManualReset(after: Date())
                Text("Resets in \(reset, style: .timer) at midnight ET")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Color.appTextSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.top, 4)
            }
        }
    }

    private func swarmLabel(_ report: AgentSwarmReport, chevron: String) -> some View {
        HStack(spacing: 11) {
            SwarmGlyph().frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(report.headline).font(.headline).fixedSize(horizontal: false, vertical: true)
                if let date = report.asOf {
                    Text("As of \(AgentSwarmFormat.stamp(date))")
                        .font(.footnote.monospacedDigit()).foregroundStyle(Color(hex: 0xAABFB7))
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: chevron).font(.footnote.weight(.semibold)).foregroundStyle(Color(hex: 0xACC2BA))
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func reloadRow(_ report: AgentSwarmReport) -> some View {
        HStack(spacing: 10) {
            Text(report.isUnavailable ? "The research didn’t load." : "Some research didn’t load, so these counts are incomplete.")
                .foregroundStyle(Color.appTextSecondary)
            Spacer(minLength: 0)
            Button("Try again", action: onReload).fontWeight(.semibold).buttonStyle(.plain)
                .frame(minHeight: 44).contentShape(Rectangle()).disabled(isLoading)
        }
        .font(.footnote)
    }

    /// The finished research. Each row opens its breakdown.
    private func metrics(_ report: AgentSwarmReport, continues: Bool) -> some View {
        ForEach(AgentSwarmMetric.allCases) { metric in
            SwarmRailRow(state: .past, isLast: !continues && metric == AgentSwarmMetric.allCases.last) {
                Button { sheet = .metric(metric) } label: {
                    HStack(spacing: 6) {
                        Text(metric.title).font(.subheadline)
                        Spacer(minLength: 8)
                        Text(metric.value(in: report)?.formatted() ?? "—")
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .foregroundStyle(metric == .shortlist ? Self.green : .white)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                            .foregroundStyle(Color(hex: 0x82988C))
                    }
                    .foregroundStyle(Color(hex: 0xC6D5CE))
                    .frame(minHeight: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(metric.title), \(metric.value(in: report)?.formatted() ?? "not available")")
                .accessibilityHint("Shows the breakdown")
            }
        }
    }

    // MARK: - Reviewing

    private var reviewing: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { collapsed.toggle() }
            } label: {
                HStack(spacing: 9) {
                    SwarmBars().frame(width: 15, height: 15)
                    Text(origin == .owner ? "\(agent.name) is reviewing" : "Autopilot review")
                        .font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Text("\(progress.step.rawValue + 1) of \(AgentReviewProgress.Step.allCases.count)")
                        .font(.footnote.monospacedDigit()).foregroundStyle(Color.appTextSecondary)
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(Color.appTextSecondary)
                        .rotationEffect(.degrees(collapsed ? 180 : 0))
                }
                .frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(agent.name) is reviewing. Step \(progress.step.rawValue + 1) of 3, \(progress.stepTitle(progress.step))")
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityHint(collapsed ? "Shows all steps" : "Shows only the current step")

            if !collapsed {
                Text(explanation).modifier(SwarmCopy()).padding(.top, 5).padding(.bottom, 10)
                if let report, !report.isUnavailable, !progress.isWeekly {
                    metrics(report, continues: true)
                }
            }
            ForEach(AgentReviewProgress.Step.allCases, id: \.self) { step in
                if !collapsed || step == progress.step {
                    let state: SwarmRailState = step < progress.step ? .past : step == progress.step ? .now : .future
                    SwarmRailRow(state: state, isLast: collapsed || step == .finalizing) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(progress.stepTitle(step))
                                .font(.subheadline.weight(state == .now ? .semibold : .regular))
                                .foregroundStyle(state == .now ? .white : Color(hex: state == .past ? 0xC6D5CE : 0x87949F))
                                .frame(minHeight: 34, alignment: .leading)
                            if state == .now {
                                SwarmThought(lines: progress.lines)
                                    .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(progress.stepTitle(step))
                        .accessibilityValue(state == .past ? "Done" : state == .now ? "In progress" : "Not started")
                    }
                }
            }
            footer("You can leave this screen.", action: "Review details") { sheet = .activity }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: progress.step)
        .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: progress.hasStarted)
    }

    private var explanation: String {
        if progress.isWeekly { return "Today’s review is done. \(agent.name) is now looking for a weekly parlay." }
        // A valid review can run before a board is posted or when none of its rows qualify.
        guard (report?.shortlisted ?? 0) > 0 else {
            return "\(agent.name) is checking the available games and prices against your strategy."
        }
        switch origin {
        case .owner: return "\(agent.name) is checking the shortlisted picks against your strategy."
        case .automatic: return "This review started on its own. \(agent.name) is checking the shortlist."
        case .appOpen: return "Your review started when you opened the app. \(agent.name) is checking the shortlist."
        }
    }

    // MARK: - Finished

    private func finished(_ outcome: AgentReviewOutcome) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: icon(outcome))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(outcome.isProblem ? Color.appAccentAmber : Self.green)
                    .frame(width: 32, height: 32)
                    .background(outcome.isProblem ? Color(hex: 0x453224) : Color(hex: 0x284336), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(outcome.title).font(.headline)
                    if let detail = detail(outcome) { Text(detail).modifier(SwarmCopy()) }
                }
                .frame(minHeight: 32)
            }
            .accessibilityElement(children: .combine)
            switch outcome {
            case .failed: footer(hasPicks ? "Your picks are unchanged" : "No picks added", action: "Try again", perform: onOpen)
            case .delayed: footer("Pull down to refresh", action: "Review details") { sheet = .activity }
            case .pass: footer("No picks added", action: "Review details") { sheet = .activity }
            case .picks:
                footer(origin == .owner ? "Reviewed by \(agent.name)" : "Automatic review", action: "Review details") {
                    sheet = .activity
                }
            }
        }
    }

    private func icon(_ outcome: AgentReviewOutcome) -> String {
        switch outcome {
        case .picks: "checkmark"
        case .pass: "minus"
        case .failed: "exclamationmark"
        case .delayed: "clock"
        }
    }

    private func detail(_ outcome: AgentReviewOutcome) -> String? {
        switch outcome {
        case .picks(_, let note): return note
        case .pass(let reason):
            return reason ?? ((report?.shortlisted ?? 0) > 0
                ? "None of the shortlisted picks fit your strategy at the available odds."
                : "No pick fit your strategy at the available odds.")
        case .failed(let reason):
            let lead = "\(agent.name) couldn’t finish the review." + (hasPicks ? " Your earlier picks are safe." : "")
            return reason.map { "\(lead) \($0)" } ?? lead
        case .delayed:
            return "\(agent.name) may still be working. Any new picks will appear here."
        }
    }

    private func footer(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(text).foregroundStyle(Color(hex: 0xA8B7B1))
            Spacer(minLength: 8)
            Button(action: perform) {
                HStack(spacing: 3) {
                    Text(action).fontWeight(.semibold)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                }
                .foregroundStyle(Self.green)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .font(.footnote)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.07)).frame(height: 1) }
        .padding(.top, 11)
        .padding(.bottom, -8)
    }
}

// MARK: - Copy

extension AgentReviewProgress {
    func stepTitle(_ step: Step) -> String {
        let done = step < self.step
        switch step {
        case .odds:
            if done { return "Odds reviewed" }
            return hasStarted ? "Reviewing current odds" : "Starting the review"
        case .strategy: return done ? "Strategy applied" : "Applying your strategy"
        case .finalizing: return done ? "Review complete" : "Finalizing recommendations"
        }
    }

    /// Lines shown in turn while a step runs. They say what the step is for.
    var lines: [String] {
        guard hasStarted else { return ["The review starts as soon as your agent is ready."] }
        switch (step, isWeekly) {
        case (.odds, false):
            return ["Comparing the game lines and props with the model’s estimates.",
                    "Checking how much room the current line leaves for an edge.",
                    "Weighing the price against the chance of winning."]
        case (.strategy, false):
            return ["Giving more weight to what your strategy asks for.",
                    "Looking for other signals that support the model’s lean.",
                    "Filtering out plays that fall outside your risk settings."]
        case (.finalizing, false):
            return ["Checking which plays still meet your criteria.",
                    "Weighing the strongest case against each pick.",
                    "Preparing the reasons behind the final decision."]
        case (.odds, true): return ["Checking the lines across this week’s football games."]
        case (.strategy, true): return ["Looking for legs that fit your strategy together."]
        case (.finalizing, true): return ["Weighing the whole ticket before deciding."]
        }
    }
}

enum AgentSwarmMetric: String, CaseIterable, Identifiable {
    case games, props, shortlist
    var id: Self { self }

    var title: String {
        switch self {
        case .games: "Games covered"
        case .props: "Player props screened"
        case .shortlist: "Picks shortlisted"
        }
    }

    func value(in report: AgentSwarmReport) -> Int? {
        switch self {
        case .games: report.gamesCovered
        case .props: report.propsScreened
        case .shortlist: report.shortlisted
        }
    }
}

// MARK: - Pieces

struct SwarmCopy: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.subheadline).foregroundStyle(AgentSwarmCard.copy).lineSpacing(2)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}

private struct SwarmSurface: ViewModifier {
    var problem = false
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(LinearGradient(colors: [Color(hex: 0x14231F), Color(hex: 0x11181A)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        RadialGradient(colors: [Color(hex: problem ? 0x4A3318 : 0x184130).opacity(0.6), .clear],
                                       center: .topTrailing, startRadius: 0, endRadius: 260).clipShape(shape)
                    }
            }
            .overlay { shape.strokeBorder(Color(hex: problem ? 0xFFD08A : 0x83FFC0).opacity(0.1)) }
    }
}

enum SwarmRailState { case past, now, future }

/// One stop on the vertical track, joined to the next by a line.
struct SwarmRailRow<Content: View>: View {
    let state: SwarmRailState
    let isLast: Bool
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            SwarmDot(state: state).frame(width: 21, height: 21).padding(.top, 6.5)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(alignment: .topLeading) {
            if !isLast {
                Rectangle().fill(state == .past ? Color(hex: 0x3DBD7C).opacity(0.55) : .white.opacity(0.1))
                    .frame(width: 1.5).padding(.leading, 9.75).padding(.top, 28).padding(.bottom, -7)
                    .accessibilityHidden(true)
            }
        }
    }
}

struct SwarmDot: View {
    let state: SwarmRailState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rosterMotionEnabled) private var motionEnabled

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: state == .past ? 0x1E4D37 : state == .now ? 0x1A3A2D : 0x182620))
            switch state {
            case .past:
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(hex: 0x65F2A8))
            case .now:
                Circle().stroke(AgentSwarmCard.green.opacity(0.25), lineWidth: 1.7)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !motionEnabled)) { tick in
                    let turn = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                    Circle().trim(from: 0, to: 0.45)
                        .stroke(AgentSwarmCard.green, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                        .rotationEffect(.degrees(turn * 360))
                }
                Circle().fill(AgentSwarmCard.green).frame(width: 7, height: 7)
            case .future:
                Circle().fill(Color(hex: 0x586962)).frame(width: 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Four quiet bars beside a live review.
struct SwarmBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rosterMotionEnabled) private var motionEnabled

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !motionEnabled)) { tick in
            Canvas { context, size in
                let time = tick.date.timeIntervalSinceReferenceDate / 1.07
                for (index, bar) in [(0.0, 0.85), (0.6, 0.65), (0.3, 1.0), (0.7, 0.6)].enumerated() {
                    let level = reduceMotion ? 0.7 : 0.66 + 0.34 * sin((time + bar.0) * 2 * .pi)
                    let height = size.height * bar.1 * level
                    let rect = CGRect(x: Double(index) * 4, y: (size.height - height) / 2, width: 2.2, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.1), with: .color(AgentSwarmCard.green))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A line about the current step. It sweeps gently and gives way to the next
/// one. With Reduce Motion the first line simply stays.
private struct SwarmThought: View {
    let lines: [String]
    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rosterMotionEnabled) private var motionEnabled

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Holds the height of the longest line so nothing below moves.
            ForEach(lines, id: \.self) { line(Text($0)).hidden() }
            if reduceMotion {
                line(Text(lines[0]))
            } else {
                SwarmShimmer { line(Text(lines[index % lines.count])) }
                    .id(lines[index % lines.count])
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 9)),
                                            removal: .opacity.combined(with: .offset(y: -10))))
            }
        }
        .padding(.bottom, 10)
        .task(id: Cycle(lines: lines, running: !reduceMotion && motionEnabled)) {
            guard !reduceMotion, motionEnabled, lines.count > 1 else { return }
            while true {
                do { try await Task.sleep(for: .seconds(3.6)) } catch { return }
                withAnimation(.smooth(duration: 0.42)) { index += 1 }
            }
        }
        .onChange(of: lines) { index = 0 }
    }

    private struct Cycle: Equatable {
        let lines: [String]
        let running: Bool
    }

    private func line(_ text: Text) -> some View {
        text.font(.subheadline).foregroundStyle(Color(hex: 0xACBFB8)).lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SwarmShimmer<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var lit = false

    var body: some View {
        content
            .overlay {
                GeometryReader { proxy in
                    let band = proxy.size.width * 0.5
                    LinearGradient(colors: [.clear, Color(hex: 0xE5FFEF), .white, Color(hex: 0xC5F7DC), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: band)
                        .offset(x: lit ? proxy.size.width : -band)
                }
                .mask { content }
                .allowsHitTesting(false)
            }
            .onAppear { withAnimation(.easeInOut(duration: 3).delay(0.3)) { lit = true } }
    }
}

/// The Agent Swarm mark: six research nodes around one core.
struct SwarmGlyph: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 48, y: size.height / 48)
            let nodes = [(24.0, 5.0), (41, 15), (41, 33), (24, 43), (7, 33), (7, 15)].map { CGPoint(x: $0.0, y: $0.1) }
            var ring = Path()
            ring.addLines(nodes)
            ring.closeSubpath()
            context.stroke(ring, with: .color(AgentSwarmCard.green.opacity(0.42)), lineWidth: 1.25)
            var spokes = Path()
            for index in 0..<3 {
                spokes.move(to: nodes[index])
                spokes.addLine(to: nodes[index + 3])
            }
            context.stroke(spokes, with: .color(AgentSwarmCard.green.opacity(0.8)), lineWidth: 1.25)
            func dot(_ center: CGPoint, _ radius: Double, _ color: Color) {
                context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                             with: .color(color))
            }
            for (index, node) in nodes.enumerated() { dot(node, index % 3 == 0 ? 3.5 : 3, AgentSwarmCard.green) }
            dot(CGPoint(x: 24, y: 24), 9, Color(hex: 0x1F684B))
            dot(CGPoint(x: 24, y: 24), 5, Color(hex: 0xA2FFD2))
        }
        .accessibilityHidden(true)
    }
}
