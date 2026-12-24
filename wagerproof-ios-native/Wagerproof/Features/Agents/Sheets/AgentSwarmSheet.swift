import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// Details behind the Agent Swarm card: how Agent Swarm works, what a count is
/// made of, and the steps of the current review.
struct AgentSwarmSheet: View {
    enum Page: Hashable, Identifiable {
        case info
        case metric(AgentSwarmMetric)
        case activity
        var id: Self { self }
    }

    let page: Page
    let report: AgentSwarmReport?
    let agentName: String
    let spriteIndex: Int
    let accent: Color
    let progress: AgentReviewProgress
    let outcome: AgentReviewOutcome?

    @Environment(\.dismiss) private var dismiss

    private static let end = "end"

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch page {
                    case .info: info { scroll.scrollTo(Self.end, anchor: .bottom) }
                    case .metric(let metric): if let report { breakdown(metric, report) }
                    case .activity: activity
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // The illustration runs edge to edge, so that page sets its own margins.
                .padding(.horizontal, page == .info ? 0 : 22).padding(.top, page == .info ? 0 : 30).padding(.bottom, 12)
                .id(Self.end)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) {
            Button { dismiss() } label: {
                Text(page == .info ? "Got it" : "Done").font(.headline)
                    .foregroundStyle(Color(hex: 0x0A2618))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(AgentSwarmCard.green, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 10)
            // Long lists fade out before they reach the button.
            .background {
                LinearGradient(stops: [.init(color: Color(hex: 0x14181D).opacity(0), location: 0),
                                       .init(color: Color(hex: 0x14181D), location: 0.3)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
        }
        .foregroundStyle(.white)
        .presentationDetents(page == .info ? [.fraction(0.85), .large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground {
            if page == .info {
                LinearGradient(stops: [.init(color: Color(hex: 0x1D2229), location: 0), .init(color: Color(hex: 0x14181E), location: 0.7),
                                       .init(color: Color(hex: 0x12161B), location: 1)], startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [Color(hex: 0x1D2626), Color(hex: 0x14181D)], startPoint: .topLeading, endPoint: .center)
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Breakdown

    @ViewBuilder private func breakdown(_ metric: AgentSwarmMetric, _ report: AgentSwarmReport) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(metric.value(in: report)?.formatted() ?? "—")
                .font(.largeTitle.weight(.semibold).monospacedDigit()).foregroundStyle(AgentSwarmCard.green)
            Text(metric.title).font(.title2.weight(.semibold))
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        Text(definition(metric)).modifier(SwarmCopy()).padding(.top, 8).padding(.bottom, 16)
        ForEach(report.sports) { sport in
            if report.sports.count > 1 {
                Text(sport.scope).font(.headline).padding(.top, 14).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
            }
            rows(metric, sport)
        }
        sources(report, metric: metric)
    }

    private func definition(_ metric: AgentSwarmMetric) -> String {
        switch metric {
        case .games: "Upcoming games in \(agentName)’s sports. Each game counts once, regardless of how many props are available."
        case .props: "One entry per game, player and market. The same prop at several sportsbooks counts once."
        case .shortlist: "The shortlist combines qualifying game picks and player props. \(agentName) reviews both against your settings."
        }
    }

    @ViewBuilder private func rows(_ metric: AgentSwarmMetric, _ sport: AgentSwarmSportReport) -> some View {
        switch metric {
        case .games:
            if let games = sport.games {
                if games.isEmpty { note("No upcoming games") }
                ForEach(games) { row($0.label, $0.count) }
            } else { note("The schedule didn’t load") }
        case .props:
            if sport.propBoard.status == .ready { ForEach(sport.propBoard.screened) { row($0.label, $0.count) } }
            else { note(status(sport.propBoard, "player props")) }
        case .shortlist:
            board("Game picks", sport.gameBoard)
            board("Player props", sport.propBoard)
        }
    }

    @ViewBuilder private func board(_ title: String, _ board: AgentSwarmBoard) -> some View {
        if let count = board.shortlistedCount {
            row(title, count, detail: board.shortlisted.map(\.phrase).joined(separator: " · "))
        } else if board.status != .notCovered {
            row(title, nil, detail: status(board, title.lowercased()))
        }
    }

    private func status(_ board: AgentSwarmBoard, _ name: String) -> String {
        switch board.status {
        case .ready: ""
        case .notPosted: "No \(name) posted yet"
        case .unavailable: "These didn’t load. Pull down on the agent page to try again."
        case .notCovered: "WagerProof doesn’t screen \(name) for this league"
        }
    }

    private func row(_ title: String, _ count: Int?, detail: String = "") -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Color(hex: 0xA1B3B2)) }
            }
            Spacer(minLength: 8)
            Text(count?.formatted() ?? "—").font(.body.weight(.semibold).monospacedDigit())
        }
        .padding(.vertical, 13)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Color.appTextSecondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 13)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
    }

    /// Each board's own update time. The card shows only the oldest one.
    @ViewBuilder private func sources(_ report: AgentSwarmReport, metric: AgentSwarmMetric?) -> some View {
        let many = report.sports.count > 1
        let lines = report.sports.flatMap { sport -> [String] in
            let boards: [(String, AgentSwarmBoard)] = [("game picks", sport.gameBoard), ("player props", sport.propBoard)]
                .filter { metric != .games && (metric != .props || $0.0 == "player props") }
            return boards.compactMap { name, board in
                board.updatedAt.map { "\(many ? sport.sport.label + " " : "")\(name) updated \(AgentSwarmFormat.stamp($0))" }
            }
        }
        VStack(alignment: .leading, spacing: 3) {
            if metric == .games { Text("Days are in Eastern time. Games leave the count at kickoff or tip-off.") }
            ForEach(lines, id: \.self) { Text($0.prefix(1).uppercased() + $0.dropFirst()) }
        }
        .font(.footnote).foregroundStyle(Color(hex: 0xA9B9B2)).padding(.top, 14)
    }

    // MARK: - Info

    private func info(onReveal: @escaping () -> Void) -> some View {
        AgentSwarmExplainer(agentName: agentName, spriteIndex: spriteIndex, accent: accent, report: report,
                            onClose: { dismiss() }, onReveal: onReveal) {
            VStack(alignment: .leading, spacing: 0) {
                if let report, !report.isUnavailable {
                    ForEach(AgentSwarmMetric.allCases) { row($0.title, $0.value(in: report)) }
                    if report.isPartial { note("Some research didn’t load, so these counts are incomplete.") }
                    sources(report, metric: nil)
                }
                Text("Agent Swarm is WagerProof’s own scheduled research. It doesn’t use other people’s agents, their picks or the leaderboard.")
                    .font(.footnote).foregroundStyle(Color(hex: 0xA9B9B2)).padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Activity

    @ViewBuilder private var activity: some View {
        Text(progress.isWeekly ? "Weekly parlay review" : "This review").font(.title2.weight(.semibold))
            .padding(.bottom, 14).accessibilityAddTraits(.isHeader)
        if let report, !report.isUnavailable, !progress.isWeekly {
            logRow(.past, "Agent Swarm research", report.asOf.map { "Updated \(AgentSwarmFormat.stamp($0))" } ?? report.headline)
        }
        ForEach(AgentReviewProgress.Step.allCases, id: \.self) { step in
            // A run that stopped early shows how far it got and nothing beyond.
            let state: SwarmRailState = succeeded || step < progress.step ? .past : step == progress.step && outcome == nil ? .now : .future
            if state != .future {
                logRow(state, state == .past ? Self.doneTitle(step) : progress.stepTitle(step), detail(step, state))
            }
        }
        if let outcome {
            let message = outcome == .delayed ? "Still waiting for confirmation. Pull down on Picks to check again." : "The run ended before it was complete."
            logRow(succeeded ? .past : .future, outcome.title, succeeded ? nil : message)
        }
        Text("Earlier checks are in the Activity tab.")
            .font(.footnote).foregroundStyle(Color(hex: 0xA9B9B2)).padding(.top, 14)
    }

    private var succeeded: Bool {
        switch outcome {
        case .picks, .pass: true
        case .failed, .delayed, nil: false
        }
    }

    private static func doneTitle(_ step: AgentReviewProgress.Step) -> String {
        switch step {
        case .odds: "Odds reviewed"
        case .strategy: "Strategy applied"
        case .finalizing: "Review complete"
        }
    }

    private func detail(_ step: AgentReviewProgress.Step, _ state: SwarmRailState) -> String? {
        if step == .strategy, progress.checks > 0 { return "\(progress.checks) research \(progress.checks == 1 ? "check" : "checks") so far" }
        return state == .now ? "In progress" : nil
    }

    private func logRow(_ state: SwarmRailState, _ title: String, _ detail: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if state == .now { SwarmBars().frame(width: 15, height: 15) } else { SwarmDot(state: state) }
            }
            .frame(width: 21, height: 21)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                if let detail { Text(detail).modifier(SwarmCopy()) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 13)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}
