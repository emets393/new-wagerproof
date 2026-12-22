import Charts
import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

struct OnboardingAgentPitchIntroPage: View {
    @Environment(OnboardingStore.self) private var store

    private var accent: Color { ResearchAgent.accent }

    private var title: String {
        store.agentPitchSlide == 0 ? "Give each agent a strategy" : "Not another chatbot"
    }

    @Environment(\.onboardingPageIsActive) private var active

    private var expression: AgentAction {
        switch store.agentPitchSlide {
        case 0: .working
        case 1: .reading
        default: .notifying
        }
    }

    /// Slide index lives on the store so the shared chrome's Continue can
    /// step through all three reasons before advancing the page.
    private var slideBinding: Binding<Int> {
        Binding(
            get: { store.agentPitchSlide },
            set: { store.setAgentPitchSlide($0) }
        )
    }

    var body: some View {
        OnboardingPageScaffold(
            title: title,
            showFace: false
        ) {
            // The face stays mounted while the carousel moves underneath it.
            ResearchAgent(shape: store.agentPitchSlide == 2 ? 3 : store.agentPitchSlide,
                          action: expression, size: 96)
                .pageEntrance(index: 1)

            TabView(selection: slideBinding) {
                StrategyExamples()
                    .environment(\.onboardingPageIsActive, active && store.agentPitchSlide == 0)
                    .tag(0)
                HistoricalWinRates().tag(1)
                PickAlertPreview(active: active && store.agentPitchSlide == 2).tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: store.agentPitchSlide == 2 ? 426 : 388)
            .pageEntrance(index: 2)
            .sensoryFeedback(.selection, trigger: store.agentPitchSlide)

            // Custom dots — accent-tinted active, tappable.
            HStack(spacing: 0) {
                ForEach(0..<OnboardingStore.agentPitchSlideCount, id: \.self) { i in
                    Button {
                        withAnimation(.appCarousel) { store.setAgentPitchSlide(i) }
                    } label: {
                        Capsule()
                            .fill(store.agentPitchSlide == i ? accent : Color.white.opacity(0.25))
                            .frame(width: store.agentPitchSlide == i ? 18 : 6, height: 6)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Reason \(i + 1) of \(OnboardingStore.agentPitchSlideCount)")
                    .accessibilityAddTraits(store.agentPitchSlide == i ? .isSelected : [])
                }
            }
            .animation(.appQuick, value: store.agentPitchSlide)
            .pageEntrance(index: 3)
        }
    }
}

private struct StrategyExamples: View {
    @Environment(\.onboardingPageIsActive) private var active

    var body: some View {
        VStack(spacing: 0) {
            Text("They research games for you 24/7.")
                .font(.system(size: 19, weight: .semibold))
                .multilineTextAlignment(.center)
                .padding(.bottom, 18)
            row("The Contrarian", "Look for value against the crowd.", 1, 0xF261A1)
                .pageEntrance(index: 0)
            Divider().overlay(.white.opacity(0.09))
            row("Chalk Grinder", "Focus on favorites.", 3, 0x15BC79)
                .pageEntrance(index: 1)
            Divider().overlay(.white.opacity(0.09))
            row("Plus Money Hunter", "Find underdogs at plus odds.", 4, 0xFF981F)
                .pageEntrance(index: 2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
    }

    private func row(_ name: String, _ strategy: String, _ shape: Int, _ tint: Int) -> some View {
        HStack(spacing: 16) {
            AgentMascot(index: shape, color: Color(hex: tint), size: 44,
                        identity: name, activity: .idle)
                .environment(\.rosterMotionEnabled, active)
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.system(size: 18, weight: .semibold))
                Text(strategy).font(.system(size: 16)).foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 17)
    }
}

private struct HistoricalWinRates: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("Historical Win Rates")
                .font(.system(size: 19, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            WinRateBellCurves(accent: ResearchAgent.accent)
                .frame(height: 194)
            VStack(alignment: .leading, spacing: 16) {
                benefit("externaldrive.fill", "They access exclusive pro data")
                benefit("trophy.fill", "They LEARN from the winners")
            }
            .padding(.top, 10)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .foregroundStyle(.white)
    }

    private func benefit(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(ResearchAgent.accent)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 17, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct WinRateBellCurves: View {
    let accent: Color

    private struct CurveSample: Identifiable {
        let id = UUID()
        let x: Double
        let y: Double
    }

    private static func gaussian(mean: Double, sigma: Double) -> [CurveSample] {
        stride(from: 15.0, through: 90.0, by: 1.5).map { x in
            let z = (x - mean) / sigma
            return CurveSample(x: x, y: exp(-0.5 * z * z))
        }
    }

    private static let bettors = gaussian(mean: 40, sigma: 9)
    private static let agents = gaussian(mean: 65, sigma: 6.5)

    var body: some View {
        Chart {
            ForEach(Self.bettors) { p in
                AreaMark(
                    x: .value("Win rate", p.x),
                    yStart: .value("Base", 0),
                    yEnd: .value("Density", p.y),
                    series: .value("Who", "Civilian")
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(Color.white.opacity(0.10))
                LineMark(
                    x: .value("Win rate", p.x),
                    y: .value("Density", p.y),
                    series: .value("Who", "Civilian")
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(Color.white.opacity(0.45))
                .lineStyle(StrokeStyle(lineWidth: 2))
            }

            ForEach(Self.agents) { p in
                AreaMark(
                    x: .value("Win rate", p.x),
                    yStart: .value("Base", 0),
                    yEnd: .value("Density", p.y),
                    series: .value("Who", "Sports Agent")
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(accent.opacity(0.18))
                LineMark(
                    x: .value("Win rate", p.x),
                    y: .value("Density", p.y),
                    series: .value("Who", "Sports Agent")
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(accent)
                .lineStyle(StrokeStyle(lineWidth: 2.5))
            }

            RuleMark(x: .value("Win rate", 40))
                .foregroundStyle(Color.white.opacity(0.25))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .annotation(
                    position: .top, alignment: .center, spacing: 4,
                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                ) {
                    Text("Civilian\n~40%")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                }

            RuleMark(x: .value("Win rate", 65))
                .foregroundStyle(accent.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .annotation(
                    position: .top, alignment: .center, spacing: 4,
                    overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                ) {
                    Text("Sports Agent\n~65%")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                        .multilineTextAlignment(.center)
                }
        }
        .chartYAxis(.hidden)
        .chartXScale(domain: 15...90)
        .chartYScale(domain: 0...1.35)   // headroom for the peak labels
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: [40, 65]) { value in
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text("\(Int(v))%")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                }
            }
        }
    }
}

/// A local example. The banner and pick share one expanding surface.
private struct PickAlertPreview: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded = false
    @State private var reply = false

    var body: some View {
        VStack(spacing: 18) {
            Text("Edges served daily")
                .font(.system(size: 19, weight: .semibold))
                .frame(maxWidth: .infinity)

            // Keep the original six-row card intact. Reveal it from the banner's bounds.
            OutliersTrendCard(card: Self.exampleTrendCard, displayMode: .expanded)
                .allowsHitTesting(false)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(expanded || reduced ? 1 : 0)
                .accessibilityHidden(!expanded && !reduced)
                .frame(height: expanded || reduced ? nil : 94, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: expanded || reduced ? 0 : 22))
                .overlay(alignment: .top) {
                    if !expanded && !reduced {
                        HStack(spacing: 12) {
                            Image(uiImage: UIImage(named: "AppIcon60x60") ?? UIImage(named: "WagerproofLogo") ?? UIImage())
                                .resizable()
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text("WagerProof")
                                        .font(.system(size: 16, weight: .semibold))
                                    Spacer(minLength: 4)
                                    Text("now")
                                        .foregroundStyle(.white.opacity(0.62))
                                        .font(.system(size: 13))
                                }
                                Text("New pick from your agent")
                                    .font(.system(size: 15, weight: .medium))
                                Text("Buffalo at Kansas City")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 94)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.12)))
                        .transition(.opacity)
                    }
                }
            if reply || reduced {
                HStack(alignment: .bottom, spacing: 10) {
                    ResearchAgent(shape: 3, action: .nod, size: 28)
                    Text("I like KC −2.5. They’ve covered their last six as favorites.")
                        .font(.system(size: 16))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(15)
                        .background(ResearchAgent.accent.opacity(0.17),
                                    in: UnevenRoundedRectangle(topLeadingRadius: 19, bottomLeadingRadius: 5, bottomTrailingRadius: 19, topTrailingRadius: 19))
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .foregroundStyle(.white)
        .task(id: active && !reduced) {
            expanded = active && reduced
            reply = expanded
            guard active, !reduced else { return }
            do {
                try await Task.sleep(for: .milliseconds(2100))
                withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { expanded = true }
                try await Task.sleep(for: .milliseconds(750))
                withAnimation(.easeOut(duration: 0.34)) { reply = true }
            } catch { return }
        }
    }

    /// Example trend card for the carousel — mirrors the Outliers tab's
    /// Trends rail card exactly ("Won 4 of last 5 …" splits + line chips).
    private static let exampleTrendCard = OutliersTrendsCard(
        id: "onboarding-trend-example",
        gameId: "onboarding-trend-example",
        matchupLabel: "BUF @ KC",
        subjectKind: .team,
        subjectName: "Kansas City Chiefs",
        subjectDetail: "Team trends",
        teamAbbr: "KC",
        playerId: nil,
        marketKey: "spread",
        betTypeLabel: "Spread",
        trendValue: 0.8,
        trendSampleN: 5,
        lineContext: nil,
        bettingLines: [
            .init(id: "onb-line-1", label: "Spread", lineText: "KC -2.5", oddsText: "-108", teamAbbr: "KC")
        ],
        // Six full trends: four perfect splits + two high-80s, so the whole
        // stack reads green (trendColor goes appWin above 75%).
        rows: [
            .init(id: "onb-r1", text: "Won 5 of last 5 vs this opponent", coverageNote: nil, dominantPct: 1.0, sampleN: 5),
            .init(id: "onb-r2", text: "Covered 6 of last 6 as favorite", coverageNote: nil, dominantPct: 1.0, sampleN: 6),
            .init(id: "onb-r3", text: "Won 4 of last 4 road games", coverageNote: nil, dominantPct: 1.0, sampleN: 4),
            .init(id: "onb-r4", text: "Covered 5 of last 5 in division", coverageNote: nil, dominantPct: 1.0, sampleN: 5),
            .init(id: "onb-r5", text: "Covered 7 of last 8 primetime games", coverageNote: nil, dominantPct: 0.88, sampleN: 8),
            .init(id: "onb-r6", text: "Over hit in 6 of last 7 at home", coverageNote: nil, dominantPct: 0.86, sampleN: 7)
        ]
    )
}
