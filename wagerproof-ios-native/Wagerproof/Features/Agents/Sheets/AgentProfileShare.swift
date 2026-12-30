import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// Only a resolved profile can be shared. The roster preview can lack both
/// visibility and ownership information, so never use it to offer a link.
struct AgentProfileSharing: ViewModifier {
    let store: AgentDetailStore
    let owner: Bool
    let canSeePicks: Bool
    @State private var preview: AgentSharePreview?
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                if let agent = store.snapshot?.agent, owner || agent.isPublic {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            guard store.snapshotLoadState == .loaded else { return }
                            let stats = canSeePicks ? store.snapshot?.performance : nil
                            let history = canSeePicks && store.performanceLoadState == .loaded
                                ? AgentTally.items(in: store) : []
                            preview = AgentSharePreview(agent: agent, performance: stats, history: history)
                            failed = preview == nil
                        } label: {
                            Label("Share agent", systemImage: "square.and.arrow.up")
                        }
                        .tint(.white)
                        .disabled(store.snapshotLoadState != .loaded)
                        .accessibilityIdentifier("agent.share")
                    }
                }
            }
            .sheet(item: $preview) { preview in
                AgentShareSheet(preview: preview)
            }
            .alert("Couldn’t prepare the card", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            }
    }
}

/// Only aggregate values enter a share image. In particular, never pass a
/// ticket, strategy, agent identifier or account to the renderer.
private struct AgentSharePreview: Identifiable {
    struct Page {
        let title: String
        let image: UIImage
        let description: String
    }

    let id = UUID()
    let pages: [Page]
    let profileURL: URL?

    @MainActor init?(agent: Agent, performance: AgentPerformance?, history: [AgentBetItem] = []) {
        var designs: [AgentShareCard.Design] = []
        if let stats = performance, stats.avatarId.caseInsensitiveCompare(agent.id) == .orderedSame,
           stats.wins + stats.losses + stats.pushes > 0, stats.netUnits.isFinite {
            let decisions = stats.wins + stats.losses
            let date = AgentDay.instant(stats.lastCalculatedAt)?.formatted(date: .abbreviated, time: .omitted)
            designs.append(.record(
                record: stats.recordLabel, net: stats.netUnits,
                winRate: decisions > 0 ? Double(stats.wins) / Double(decisions) : nil,
                streak: stats.currentStreak == 0 ? nil : stats.currentStreakLabel,
                date: date, grade: AgentGradeStamp.status(stats)
            ))
        }
        if let week = AgentShareWeek(agentID: agent.id, history: history) {
            designs.append(.week(week))
        }
        designs.append(.portrait)

        // Freeze each export once so the preview and the share payload match,
        // even if the agent gets another result while the sheet is open.
        let rendered = designs.compactMap { design -> Page? in
            let card = AgentShareCard(
                name: agent.name, sprite: agent.spriteIndex,
                accent: AgentColorPalette.primary(for: agent.avatarColor),
                sports: agent.preferredSports, design: design
            )
            let renderer = ImageRenderer(content: card
                .environment(\.colorScheme, .dark)
                .environment(\.dynamicTypeSize, .large)
                .environment(\.rosterMotionEnabled, false))
            renderer.scale = 3
            guard let image = renderer.uiImage else { return nil }
            return Page(title: design.title, image: image, description: card.spoken)
        }
        guard !rendered.isEmpty else { return nil }
        pages = rendered

        // Only the public web split view understands a selected agent.
        if agent.isPublic, let uuid = UUID(uuidString: agent.id) {
            profileURL = URL(string: "https://wagerproof.bet/agents?selected=\(uuid.uuidString.lowercased())")
        } else {
            profileURL = nil
        }
    }
}

/// Match the Performance tab's Eastern game days, including today. Each
/// parlay counts once. Off days hold the previous total on the curve.
private struct AgentShareWeek {
    let period: String
    let tally: AgentTally
    let curve: [Double]

    init?(agentID: String, history: [AgentBetItem]) {
        let slate = AgentDay.slate
        let days = (0...6).reversed().map { slate.key(daysAgo: $0) }
        let graded = history.filter { item in
            guard item.result != .pending, days.contains(item.gameDate) else { return false }
            let owner: String
            switch item {
            case .pick(let pick): owner = pick.avatarId
            case .parlay(let parlay): owner = parlay.avatarId
            }
            return owner.caseInsensitiveCompare(agentID) == .orderedSame
        }
        guard !graded.isEmpty, graded.allSatisfy({ $0.netUnitsContribution.isFinite }) else { return nil }
        tally = AgentTally(graded)
        var total = 0.0
        curve = [0] + days.map { day in
            total += graded.filter { $0.gameDate == day }.reduce(0.0) { $0 + $1.netUnitsContribution }
            return total
        }
        period = "\(slate.short(days[0])) – \(slate.short(days[6]))"
    }
}

private struct AgentShareSheet: View {
    let preview: AgentSharePreview
    @State private var selected = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                let page = preview.pages[selected]
                let image = Image(uiImage: page.image)
                VStack(spacing: 18) {
                    if preview.pages.count > 1 {
                        Picker("Card style", selection: $selected) {
                            ForEach(preview.pages.indices, id: \.self) { index in
                                Text(preview.pages[index].title).tag(index)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    Color.clear.aspectRatio(4.0 / 5, contentMode: .fit)
                        .overlay {
                            TabView(selection: $selected) {
                                ForEach(preview.pages.indices, id: \.self) { index in
                                    let card = preview.pages[index]
                                    Image(uiImage: card.image)
                                        .resizable().scaledToFit()
                                        .clipShape(RoundedRectangle(cornerRadius: 24))
                                        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.12)))
                                        .accessibilityLabel(card.description)
                                        .tag(index)
                                }
                            }
                            .tabViewStyle(.page(indexDisplayMode: .never))
                        }
                    ShareLink(item: image, preview: SharePreview("WagerProof agent", image: image)) {
                        Label("Share card", systemImage: "square.and.arrow.up")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .foregroundStyle(.black)
                            .background(Color.appWin, in: Capsule())
                    }
                    .id(selected)
                    if let url = preview.profileURL {
                        VStack(spacing: 0) {
                            ShareLink(item: url) {
                                Label("Share public profile link", systemImage: "link")
                                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                            }
                            Text("Viewing the profile requires WagerProof Pro.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } else {
                        Label("Only this image is shared. Your profile visibility stays the same.", systemImage: "lock")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .buttonStyle(.plain)
                .frame(maxWidth: 380)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Share agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .background(Color.appSurface.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
    }
}

private struct AgentShareCard: View {
    enum Design {
        case record(record: String, net: Double, winRate: Double?, streak: String?, date: String?, grade: AgentGradeStatus)
        case week(AgentShareWeek)
        case portrait

        var title: String {
            switch self {
            case .record: "All time"
            case .week: "Last 7 days"
            case .portrait: "Portrait"
            }
        }
    }

    let name: String
    let sprite: Int
    let accent: Color
    let sports: [AgentSport]
    let design: Design

    private var leagues: String { sports.map(\.label).joined(separator: " · ") }
    private func percent(_ value: Double) -> String { String(format: "%.1f%%", value * 100) }

    var spoken: String {
        var parts = [name, leagues, design.title]
        switch design {
        case let .record(record, net, winRate, streak, date, grade):
            parts += ["Record \(record)", "Net units \(AgentTally.units(net))"]
            if let winRate { parts.append("Win rate \(percent(winRate))") }
            if let streak { parts.append("Streak \(streak)") }
            if let date { parts.append("Through \(date)") }
            if case .graded(let value) = grade, !value.isStale { parts.append(grade.spoken) }
        case .week(let week):
            parts += [week.period, "Record \(week.tally.record)", "Net units \(AgentTally.units(week.tally.net))"]
        case .portrait: break
        }
        return parts.joined(separator: ". ")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                WagerproofTicketFooter()
                Spacer()
                Text(design.title == "Portrait" ? "AGENT" : design.title.uppercased())
                    .font(.system(size: 11, weight: .bold)).tracking(1.3)
                    .foregroundStyle(.white.opacity(0.72))
            }
            Spacer(minLength: 0)
            switch design {
            case let .record(record, net, winRate, streak, date, grade):
                ZStack(alignment: .bottomTrailing) {
                    mascot(116)
                    if case .graded(let value) = grade, !value.isStale {
                        AgentGradeMark(status: grade, size: 36).offset(x: 8)
                    }
                }
                identity
                Spacer(minLength: 0)
                result(net)
                Divider().padding(.vertical, 15)
                HStack(spacing: 0) {
                    metric(record, "Record")
                    if let winRate { metric(percent(winRate), "Win rate") }
                    if let streak { metric(streak, "Streak") }
                }
                if let date {
                    Text("Through \(date)").font(.caption).foregroundStyle(.secondary).padding(.top, 18)
                }
            case .week(let week):
                HStack(spacing: 14) {
                    mascot(66)
                    identity
                }
                Spacer(minLength: 0)
                result(week.tally.net)
                curve(week).padding(.vertical, 20)
                HStack(spacing: 0) {
                    metric(week.tally.record, "Record")
                    if let share = week.tally.winShare { metric(percent(share), "Win rate") }
                    metric(String(week.tally.graded), "Graded")
                }
                Text(week.period).font(.caption).foregroundStyle(.secondary).padding(.top, 18)
            case .portrait:
                mascot(195)
                    .background {
                        ForEach(0..<4) { ring in
                            Circle().stroke(accent.opacity(0.25 - Double(ring) * 0.05), lineWidth: 1)
                                .padding(CGFloat(ring) * -21)
                        }
                    }
                Spacer(minLength: 0)
                identity
            }
        }
        .padding(24)
        .frame(width: 360, height: 450)
        .foregroundStyle(.white)
        .background(RadialGradient(colors: [accent.opacity(0.46), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.28), startRadius: 12, endRadius: 245))
        .background(Color(hex: 0x0B0D12))
        .clipped()
    }

    private func mascot(_ size: CGFloat) -> some View {
        AgentMascot(index: sprite, color: accent, size: size, mode: .featured)
            .frame(width: size, height: size)
    }

    private var identity: some View {
        VStack(spacing: 6) {
            Text(name).font(.system(size: 28, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
            if !sports.isEmpty {
                HStack(spacing: 7) {
                    AgentSportCircles(sports: sports, size: 19)
                    Text(leagues).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
    }

    private func result(_ value: Double) -> some View {
        VStack(spacing: 0) {
            Text(AgentTally.units(value))
                .font(.system(size: 52, weight: .bold, design: .rounded))
                .foregroundStyle(AgentTally.tint(value)).lineLimit(1).minimumScaleFactor(0.5)
            Text("Net units").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func metric(_ value: String, _ title: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.55)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// Draw the curve directly into the share image so it has no interactive
    /// chart overlays. The dotted guide always represents break-even.
    private func curve(_ week: AgentShareWeek) -> some View {
        Canvas { context, size in
            let values = week.curve
            let low = values.min() ?? 0
            let high = values.max() ?? 0
            let tint: Color = week.tally.net == 0 ? .white : AgentTally.tint(week.tally.net)
            func y(_ value: Double) -> CGFloat {
                guard high > low else { return size.height / 2 }
                return 5 + (size.height - 10) * CGFloat((high - value) / (high - low))
            }
            let guide = Path { path in
                path.move(to: CGPoint(x: 0, y: y(0)))
                path.addLine(to: CGPoint(x: size.width, y: y(0)))
            }
            context.stroke(guide, with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
            let trace = Path { path in
                for (i, value) in values.enumerated() {
                    let x = 5 + (size.width - 10) * CGFloat(i) / CGFloat(values.count - 1)
                    let point = CGPoint(x: x, y: y(value))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            context.stroke(trace, with: .color(tint), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            if let last = trace.currentPoint {
                context.fill(Path(ellipseIn: CGRect(x: last.x - 4, y: last.y - 4, width: 8, height: 8)), with: .color(tint))
            }
        }
        .frame(height: 88)
    }
}
