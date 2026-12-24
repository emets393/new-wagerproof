import SwiftUI
import WagerproofDesign
import WagerproofModels
#if canImport(UIKit)
import UIKit
#endif

// The reasons an agent saved with a ticket: the list on the ticket, and the
// page each reason opens inside the ticket drawer. `PickReasoning` decides what
// a saved number means. These views only draw it.

/// Everything the reasons need to know about the agent who made the pick.
struct TicketAgent: Equatable {
    let name: String
    let spriteIndex: Int
    let color: Color
}

extension PickFactor {
    /// Color repeats the written role. It never carries the role alone.
    var tone: Color {
        switch role {
        case .supports: .appPrimary
        case .caution: Color(hex: 0xFFBE69)
        case .context: Color(hex: 0xB7C5D7)
        }
    }
}

// MARK: - Ticket header pieces

/// Five stars, filled to the saved confidence.
struct ConfidenceStars: View {
    let confidence: Int
    private var score: Int { min(5, max(0, confidence)) }

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { star in
                Image(systemName: "star.fill")
                    .foregroundStyle(star < score ? Color(hex: 0xFFCF62) : Color(hex: 0x51585B))
            }
        }
        .font(.footnote)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(score) out of 5")
    }
}

/// A faint ball behind the ticket header, running off its trailing edge.
struct TicketSportMark: View {
    let sport: AgentSport

    private var symbol: String {
        switch sport {
        case .nfl, .cfb: "football.fill"
        case .nba, .ncaab: "basketball.fill"
        case .mlb: "baseball.fill"
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(245, max(175, proxy.size.width * 0.58))
            Image(systemName: symbol)
                .resizable().scaledToFit()
                .frame(width: side, height: side)
                .foregroundStyle(Color(hex: 0xD0F9E0))
                .opacity(0.088)
                .position(x: proxy.size.width * 1.13 - side / 2, y: 78)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

// MARK: - Mascot heading

/// The agent's own face, then "Why Frank picked it". A shared image is a single
/// frame, so it uses a resting portrait in place of the animated mascot.
struct WhyPickedHeading: View {
    let agent: TicketAgent
    var still = false
    var size: CGFloat = 28

    var body: some View {
        HStack(spacing: 9) {
            Group {
                if still {
                    AgentStillPortrait(agent: agent)
                } else {
                    AgentMascot(index: agent.spriteIndex, color: agent.color, size: size)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            Text("Why \(agent.name) picked it")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

private struct AgentStillPortrait: View {
    let agent: TicketAgent

    var body: some View {
        Canvas { context, canvas in
            context.translateBy(x: canvas.width / 2, y: canvas.height / 2)
            context.scaleBy(x: canvas.width / 100, y: canvas.height / 100)
            context.fill(AgentProjection.body(index: agent.spriteIndex, frame: AgentFrame()),
                         with: .color(AgentSilhouette.contrasting(agent.color)))
            context.fill(AgentProjection.eyes(index: agent.spriteIndex, frame: AgentFrame()), with: .color(.white))
        }
    }
}

// MARK: - Reasons on the ticket

struct TicketReasons: View {
    let reasoning: PickReasoning
    let agent: TicketAgent
    /// Nil in a shared image, which must not show controls that do nothing.
    var onFactor: ((PickFactor) -> Void)?
    var forSharing = false

    @State private var showsFullText = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var factors: [PickFactor] {
        forSharing ? Array(reasoning.factors.prefix(5)) : reasoning.factors
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WhyPickedHeading(agent: agent, still: forSharing)
            if !reasoning.summary.isEmpty {
                // A word joiner on each side keeps "5–2" on one line.
                Text((showsFullText ? reasoning.fullText ?? reasoning.summary : reasoning.summary)
                    .replacing("–", with: "\u{2060}–\u{2060}"))
                    .font(.subheadline).lineSpacing(3)
                    .foregroundStyle(.white.opacity(0.84))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 9)
                    .accessibilityIdentifier("ticket.summary")
            } else if reasoning.factors.isEmpty {
                Text("No reasons were saved with this pick.")
                    .font(.subheadline).foregroundStyle(Color.appTextSecondary)
                    .padding(.top, 9)
            }
            if reasoning.fullText != nil, !forSharing {
                Button(showsFullText ? "Show less" : "Read full explanation") {
                    withAnimation(reduceMotion ? nil : .snappy) { showsFullText.toggle() }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.appPrimary)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            if !factors.isEmpty {
                VStack(spacing: 0) {
                    ForEach(factors) { factor in
                        Divider().overlay(.white.opacity(0.05))
                        if let onFactor, factor.hasDetail {
                            Button { onFactor(factor) } label: { TicketFactorRow(factor: factor, opens: true) }
                                .buttonStyle(FactorRowStyle())
                                .accessibilityLabel(factor.spoken)
                                .accessibilityHint("Shows the details")
                                .accessibilityIdentifier("ticket.factor.\(factor.id)")
                        } else {
                            TicketFactorRow(factor: factor, opens: false)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(factor.spoken)
                                .accessibilityIdentifier("ticket.factor.\(factor.id)")
                        }
                    }
                }
                .padding(.top, reasoning.fullText != nil && !forSharing ? 2 : 14)
            }
        }
    }
}

private struct FactorRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct TicketFactorRow: View {
    let factor: PickFactor
    let opens: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var tile = 32.0

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: factor.symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(factor.tone)
                .frame(width: min(tile, 48), height: min(tile, 48))
                .background(factor.tone.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(factor.title).font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.appTextPrimary)
                    if let note {
                        note.font(.caption).foregroundStyle(Color.appTextSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let value = factor.value {
                    Text(value).font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(factor.tone)
                        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                }
            }
            if opens {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.38))
            }
        }
        .padding(.vertical, 11)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }

    /// The role is written out. Amber and green alone would exclude some readers.
    private var note: Text? {
        let role: Text? = switch factor.role {
        case .supports: Text("Supports").foregroundStyle(factor.tone)
        case .caution: Text("Caution").foregroundStyle(factor.tone)
        case .context: nil
        }
        guard let context = factor.context else { return role }
        guard let role else { return Text(context) }
        return Text("\(role) · \(context)")
    }
}

// MARK: - Factor page

/// One factor at a time, with the rest a tap away in the navigation bar.
struct TicketFactorDetail: View {
    let factors: [PickFactor]
    let agent: TicketAgent
    /// What was bet, so the page still makes sense away from the ticket.
    let selection: String
    let onAudit: (() -> Void)?

    @State private var index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(factors: [PickFactor], start: Int, agent: TicketAgent, selection: String, onAudit: (() -> Void)?) {
        self.factors = factors
        self.agent = agent
        self.selection = selection
        self.onAudit = onAudit
        _index = State(initialValue: max(0, min(start, factors.count - 1)))
    }

    var body: some View {
        ScrollView {
            if factors.indices.contains(index) {
                VStack(alignment: .leading, spacing: 0) {
                    WhyPickedHeading(agent: agent, size: 32)
                    Text(selection)
                        .font(.footnote).foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 5)
                    progress.padding(.vertical, 16)
                    page(factors[index])
                        .id(index)
                        .transition(.opacity)
                }
                .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 28)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(Color.appTextPrimary)
        .navigationTitle("Factor \(index + 1) of \(factors.count)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if factors.count > 1 {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { move(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Previous factor")
                        .accessibilityIdentifier("factor.previous")
                    Button { move(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Next factor")
                        .accessibilityIdentifier("factor.next")
                }
            }
        }
        .sensoryFeedback(.selection, trigger: index)
    }

    /// Wraps, so either button works from every page.
    private func move(_ step: Int) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            index = (index + step + factors.count) % factors.count
        }
        let factor = factors[index]
        AccessibilityNotification.Announcement("Factor \(index + 1) of \(factors.count). \(factor.title). \(factor.headline)").post()
    }

    @ViewBuilder private var progress: some View {
        if factors.count > 1 {
            HStack(spacing: 5) {
                ForEach(factors.indices, id: \.self) { i in
                    Capsule().fill(i == index ? factors[index].tone : .white.opacity(0.1)).frame(height: 4)
                }
            }
            .accessibilityHidden(true)
        } else {
            Color.clear.frame(height: 1).accessibilityHidden(true)
        }
    }

    private func page(_ factor: PickFactor) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(factor.roleLabel, systemImage: factor.symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(factor.tone)
                .accessibilityIdentifier("factor.role")
            Text(factor.headline)
                .font(.title2.bold()).tracking(-0.4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("factor.headline")
            if let detail = factor.detail {
                Text(detail).font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            }
            FactorCard(factor: factor, agentName: agent.name)
                .padding(.vertical, 18)
            if let explanation = factor.explanation {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Why it mattered").font(.headline).accessibilityAddTraits(.isHeader)
                    Text(explanation).font(.subheadline).lineSpacing(3)
                        .foregroundStyle(.white.opacity(0.84))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("factor.explanation")
                }
                .padding(.bottom, 18)
            }
            source(factor)
        }
    }

    @ViewBuilder private func source(_ factor: PickFactor) -> some View {
        if factor.source != nil || onAudit != nil {
            VStack(spacing: 0) {
                Divider()
                if let onAudit {
                    Button(action: onAudit) {
                        sourceRow(factor.source ?? "Data audit", opens: true)
                    }
                    .buttonStyle(FactorRowStyle())
                    .accessibilityLabel("Source, \(factor.source ?? "Data audit")")
                    .accessibilityHint("Opens the data audit")
                    .accessibilityIdentifier("factor.source")
                } else {
                    sourceRow(factor.source ?? "", opens: false)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("factor.source")
                }
            }
        }
    }

    private func sourceRow(_ name: String, opens: Bool) -> some View {
        HStack(spacing: 8) {
            Text("Source").foregroundStyle(Color.appTextSecondary)
            Spacer(minLength: 12)
            Text(name).multilineTextAlignment(.trailing).foregroundStyle(.white.opacity(0.86))
            if opens { Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.38)) }
        }
        .font(.footnote)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

// MARK: - Factor visuals

/// A picture of the number when it has a shape, otherwise the number as saved.
private struct FactorCard: View {
    let factor: PickFactor
    let agentName: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [factor.tone.opacity(0.07), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
            .background(Color(hex: 0x1B1C1F))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.06)) }
    }

    @ViewBuilder private var content: some View {
        switch factor.visual {
        case .record(let wins, let losses, let pushes): record(wins, losses, pushes)
        case .backtest(let rate, let roi, let sample):
            figures(("Backtest hit rate", percent(rate)), roi.map { ("Historical ROI", $0) })
            bar(rate)
            note((sample.map { "Across \($0) past cases. " } ?? "")
                 + "This rate describes the history of the signal, not the chance this pick wins.")
        case .comparison(let line, let projection):
            figures(("Line", number(line)), ("Projection", number(projection)))
            ProjectionScale(line: line, projection: projection, tone: factor.tone)
            if let context = factor.context {
                Label(context, systemImage: projection > line ? "arrow.up.right" : projection < line ? "arrow.down.right" : "equal")
                    .font(.footnote.weight(.medium)).foregroundStyle(factor.tone)
            }
        case .share(let value):
            figures((factor.title, percent(value)), nil)
            bar(value)
            note("This was the model’s estimate when \(agentName) made the pick.")
        case .price(let line, let odds):
            if let line { figures(("Line", line), ("Odds", odds)) } else { figures(("Odds", odds), nil) }
            Divider()
            note("Recorded when \(agentName) made the pick. The current price may have changed.")
        case nil:
            VStack(alignment: .leading, spacing: 5) {
                Text(factor.title).font(.caption).foregroundStyle(.white.opacity(0.72))
                Text(factor.savedValue)
                    .font(factor.savedValue.count > 24 ? .body.weight(.medium) : .title2.weight(.semibold).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private func record(_ wins: Int, _ losses: Int, _ pushes: Int) -> some View {
        let decided = wins + losses
        let text = "\(wins)–\(losses)" + (pushes > 0 ? "–\(pushes)" : "")
        figures((factor.kind == .signal ? "This season" : "Record", text),
                decided > 0 ? ("Win rate", percent(Double(wins) / Double(decided) * 100)) : nil)
        if decided > 0 {
            if decided + pushes <= 24 {
                HStack(spacing: 4) {
                    ForEach(0..<(decided + pushes), id: \.self) { i in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(i < wins ? factor.tone : i < decided ? Color(hex: 0x7C858E) : .white.opacity(0.14))
                    }
                }
                .frame(height: 12).accessibilityHidden(true)
            } else {
                bar(Double(wins) / Double(decided) * 100)
            }
            note("\(count(wins, "win")) and \(count(losses, "loss", "losses"))" + (pushes > 0 ? ", with \(count(pushes, "push", "pushes"))." : ".")
                 + (decided < 20 ? " That is still a small sample." : ""))
        }
    }

    private func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : many ?? one + "s")"
    }

    private func figures(_ first: (String, String), _ second: (String, String)?) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            figure(first.0, first.1, trailing: false)
            if let second { figure(second.0, second.1, trailing: true) }
        }
    }

    private func figure(_ label: String, _ value: String, trailing: Bool) -> some View {
        let right = trailing && !typeSize.isAccessibilitySize
        return VStack(alignment: right ? .trailing : .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.72))
            Text(value).font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(trailing ? factor.tone : Color.appTextPrimary)
        }
        .multilineTextAlignment(right ? .trailing : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: right ? .trailing : .leading)
        .accessibilityElement(children: .combine)
    }

    private func bar(_ percent: Double) -> some View {
        GeometryReader { proxy in
            Capsule().fill(.white.opacity(0.12))
            Capsule().fill(factor.tone).frame(width: proxy.size.width * min(1, max(0, percent / 100)))
        }
        .frame(height: 9).accessibilityHidden(true)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).lineSpacing(2)
            .foregroundStyle(.white.opacity(0.76))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func percent(_ value: Double) -> String { number((value * 10).rounded() / 10) + "%" }
    private func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
}

/// The bet line as a pin and the projection as a point on one honest scale.
private struct ProjectionScale: View {
    let line: Double
    let projection: Double
    let tone: Color

    var body: some View {
        let scale = PickFactor.scale(line: line, projection: projection)
        let span = max(scale.upper - scale.lower, 0.001)
        GeometryReader { proxy in
            let width = proxy.size.width
            let x: (Double) -> CGFloat = { CGFloat(($0 - scale.lower) / span) * width }
            let axis: CGFloat = 20
            Capsule().fill(.white.opacity(0.17)).frame(width: width, height: 2).position(x: width / 2, y: axis)
            ForEach(0..<17, id: \.self) { tick in
                Rectangle().fill(.white.opacity(0.3))
                    .frame(width: 1, height: tick.isMultiple(of: 4) ? 11 : 6)
                    .position(x: width * CGFloat(tick) / 16, y: axis)
            }
            Capsule().fill(tone)
                .frame(width: max(2, abs(x(projection) - x(line))), height: 4)
                .position(x: (x(projection) + x(line)) / 2, y: axis)
            Capsule().fill(.white.opacity(0.92)).frame(width: 2.5, height: 28).position(x: x(line), y: axis)
            Circle().fill(Color(hex: 0x1B1C1F))
                .overlay { Circle().strokeBorder(tone, lineWidth: 2.5) }
                .frame(width: 13, height: 13)
                .background { Circle().fill(tone.opacity(0.18)).padding(-4) }
                .position(x: x(projection), y: axis)
            // Middle labels center on their ticks. The outer two stay inside the card.
            ForEach(0..<5, id: \.self) { mark in
                Text((scale.lower + scale.step * Double(mark)).formatted(.number.precision(.fractionLength(0...1)).grouping(.never)))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color.appTextSecondary)
                    .frame(width: 40, alignment: mark == 0 ? .leading : mark == 4 ? .trailing : .center)
                    .position(x: width * CGFloat(mark) / 4 + (mark == 0 ? 20 : mark == 4 ? -20 : 0), y: axis + 25)
            }
        }
        .frame(height: 52)
        .accessibilityHidden(true)
    }
}
