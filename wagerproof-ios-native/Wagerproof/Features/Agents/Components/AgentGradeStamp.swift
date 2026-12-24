import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// A letter grade that looks stamped by hand. It has no action, so it's safe
/// inside a row button. Use `AgentGradeButton` where a tap should explain it.
///
/// Reads the shared `AgentGradeStore`, so every screen shows the same grade.
struct AgentGradeStamp: View {
    let performance: AgentPerformance?
    var size: CGFloat = 26

    var body: some View {
        AgentGradeMark(status: Self.status(performance), size: size)
            .task(id: performance) {
                #if DEBUG
                if Self.usesSamples { return }
                #endif
                AgentGradeStore.shared.request(performance)
            }
    }

    @MainActor
    static func status(_ performance: AgentPerformance?) -> AgentGradeStatus {
        #if DEBUG
        if usesSamples { return .init(performance: performance, ledger: performance.map(sample)) }
        #endif
        return AgentGradeStore.shared.status(for: performance)
    }

    #if DEBUG
    /// Seeded captures have a record but no tickets and must stay offline.
    private static var usesSamples: Bool { ScreenshotHarness.isActive && !ScreenshotHarness.liveAgentRoster }

    /// Equal one-unit stakes that reproduce the seeded record and net units.
    private static func sample(_ record: AgentPerformance) -> AgentGradeLedger {
        let payout = record.wins > 0 ? max(0.1, (record.netUnits + Double(record.losses)) / Double(record.wins)) : 1
        let odds = payout >= 1 ? "+\(Int((payout * 100).rounded()))" : "-\(Int((100 / payout).rounded()))"
        func tickets(_ result: AgentPick.PickResultStatus, _ count: Int) -> [AgentGradeTicket] {
            Array(repeating: .init(result: result, stake: 1, odds: odds, day: ""), count: count)
        }
        return .init(tickets(.won, record.wins) + tickets(.lost, record.losses) + tickets(.push, record.pushes))
    }
    #endif
}

/// The stamp drawing on its own, for a status that is already known.
struct AgentGradeMark: View {
    let status: AgentGradeStatus
    let size: CGFloat
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    init(status: AgentGradeStatus, size: CGFloat = 26) {
        self.status = status
        self.size = size
    }

    private var ink: Color {
        guard case .graded(let grade) = status else { return .appTextSecondary }
        return grade.letter.ink
    }

    private var text: String {
        switch status {
        case .loading: ""
        // A real minus sign is easier to see at this size than a hyphen.
        case .graded(let grade): grade.letter.rawValue.replacingOccurrences(of: "-", with: "−")
        case .unrated: "NR"
        }
    }

    /// Dashed when there is no grade or the results behind it are old.
    private var dashed: Bool {
        if case .graded(let grade) = status { return grade.isStale }
        return true
    }

    var body: some View {
        let height = size * min(scale, 1.6)
        let shape = RoundedRectangle(cornerRadius: height * 0.24, style: .continuous)
        let graded = if case .graded = status { true } else { false }
        Text(text)
            .font(.system(size: height * (graded ? 0.6 : 0.42), weight: .black, design: .rounded))
            .foregroundStyle(ink)
            .fixedSize()
            .frame(width: height * 1.24, height: height)
            .background {
                shape.fill(Color.appSurface)
                shape.fill(ink.opacity(graded ? 0.12 : 0.05))
            }
            .overlay {
                shape.strokeBorder(ink.opacity(graded ? 1 : 0.55), style: StrokeStyle(
                    lineWidth: height * (graded ? 0.075 : 0.05), dash: dashed ? [height * 0.12, height * 0.09] : []
                ))
                if graded {
                    shape.inset(by: height * 0.125).strokeBorder(ink.opacity(0.4), lineWidth: height * 0.03)
                }
            }
            .rotationEffect(.degrees(graded ? -8 : 0))
            // Keep the space while loading so names don't move.
            .opacity(status == .loading ? 0 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(status.spoken)
            .accessibilityHidden(status == .loading)
    }
}

/// The same stamp with a tap that explains the score. For the detail screen.
struct AgentGradeButton: View {
    let performance: AgentPerformance?
    var size: CGFloat = 32

    @State private var showsDetails = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let status = AgentGradeStamp.status(performance)
        Button { showsDetails = true } label: {
            AgentGradeStamp(performance: performance, size: size)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(status == .loading)
        .accessibilityLabel(status.spoken)
        .accessibilityHint("Explains the score")
        .popover(isPresented: $showsDetails) {
            AgentGradeDetails(status: status)
                // Large text needs the height of a sheet.
                .presentationCompactAdaptation(typeSize.isAccessibilitySize ? .sheet : .popover)
        }
    }
}

struct AgentGradeDetails: View {
    let status: AgentGradeStatus
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            ScrollView { content }.presentationDetents([.medium, .large])
        } else {
            content.frame(width: 300)
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case .graded(let grade) = status {
                HStack(spacing: 12) {
                    AgentGradeMark(status: status, size: 34).accessibilityHidden(true)
                    Text("\(grade.score) out of 100").font(.headline).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(status.spoken)
                .accessibilityAddTraits(.isHeader)
                VStack(spacing: 8) {
                    line("Return on units risked", AgentGrade.signed(grade.ledger.roi ?? 0))
                    line("Net units", AgentGrade.units(grade.ledger.net))
                    line("Win rate", AgentGrade.percent(grade.ledger.winRate ?? 0))
                    line("Needed at its odds", AgentGrade.percent(grade.ledger.breakEven ?? 0))
                    line("Wins and losses", "\(grade.ledger.decided)")
                }
                if let note = grade.note { Text(note).font(.footnote) }
                Text("Winning 55% of 100 equal picks at −110 scores about 90. Pushes and pending picks don’t count. Past results don’t predict future ones.")
                    .font(.footnote).foregroundStyle(Color.appTextSecondary)
            } else {
                Text("Not rated").font(.headline).accessibilityAddTraits(.isHeader)
                Text(status.explanation).font(.subheadline).foregroundStyle(Color.appTextSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Color.appTextPrimary)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ title: String, _ value: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout())
        return layout {
            Text(title).foregroundStyle(Color.appTextSecondary)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 12) }
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private extension AgentGrade.Letter {
    /// Darker on light surfaces so the letter stays readable. The letter carries
    /// the meaning, and the color only supports it.
    var ink: Color {
        switch self {
        case .aPlus, .a, .aMinus: Color(light: 0x15803D, dark: 0x4ADE80)
        case .bPlus, .b, .bMinus: Color(light: 0x1D4ED8, dark: 0x60A5FA)
        case .cPlus, .c, .cMinus: Color(light: 0x92400E, dark: 0xFBBF24)
        case .dPlus, .d, .dMinus: Color(light: 0xC2410C, dark: 0xFB923C)
        case .f: Color(light: 0xB91C1C, dark: 0xF87171)
        }
    }
}
