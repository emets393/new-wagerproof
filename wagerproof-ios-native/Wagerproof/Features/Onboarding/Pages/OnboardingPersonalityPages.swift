import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

// The same controls also appear in Settings. Only the builder opts into
// the neutral palette, leaving Settings' independent styling intact.
extension EnvironmentValues {
    @Entry var agentSetupControls = false
}

private struct KnobList: View {
    let rows: [AnyView]

    init(_ rows: [AnyView]) { self.rows = rows }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                rows[i]
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 14)
                if i < rows.count - 1 { Divider() }
            }
        }
    }
}

private struct KnobSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
    }
}

// MARK: - Page 13: Mindset (core temperament)

struct OnboardingBuilderMindsetPage: View {
    @Bindable var creation: AgentCreationStore

    private let riskLabels = ["Very Safe", "Conservative", "Balanced", "Aggressive", "High Risk"]
    private let underdogLabels = ["Chalk Only", "Prefer Favs", "Balanced", "Prefer Dogs", "Dogs Only"]
    private let overUnderLabels = ["Unders Only", "Prefer Under", "Balanced", "Prefer Over", "Overs Only"]
    private let confidenceLabels = ["Any Edge", "Low Bar", "Moderate", "High Bar", "Very Picky"]

    var body: some View {
        AgentSetupPage(creation: creation, title: "Set its instincts",
                       subtitle: "Balance risk, underdogs, and confidence.") {
            VStack(alignment: .leading, spacing: 0) {
                if let preset = creation.draft.archetype {
                    Text("Based on \(preset.displayName)")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                KnobList([
                    AnyView(SliderInput(value: $creation.draft.personalityParams.riskTolerance,
                                        label: "Risk Tolerance", labels: riskLabels)),
                    AnyView(SliderInput(value: $creation.draft.personalityParams.underdogLean,
                                        label: "Underdog Lean", labels: underdogLabels)),
                    AnyView(SliderInput(value: $creation.draft.personalityParams.overUnderLean,
                                        label: "Over/Under Lean", labels: overUnderLabels)),
                    AnyView(SliderInput(value: $creation.draft.personalityParams.confidenceThreshold,
                                        label: "Confidence Threshold", labels: confidenceLabels)),
                ])
            }
        }
    }
}

// MARK: - Page 14: Bet style (playbook)

struct OnboardingBuilderBetStylePage: View {
    @Bindable var creation: AgentCreationStore

    private let maxPicksLabels = ["1 Pick", "2 Picks", "3 Picks", "4 Picks", "5 Picks"]
    private let parlayLabels = ["Straights Only", "Rarely", "Sometimes", "Often", "Loves Parlays"]

    private let betTypes: [(value: String, label: String)] = [
        ("any", "Any"),
        ("spread", "Spread"),
        ("moneyline", "ML"),
        ("total", "Total"),
        ("prop", "Props"),
    ]

    // Flat market allowlist (mirrors agents-v3 ALL_MARKETS). 'prop' is NFL-only.
    private let marketOptions: [(value: String, label: String)] = [
        ("spread", "Spread"), ("moneyline", "Moneyline"), ("total", "Total"),
        ("team_total", "Team Total"), ("prop", "Player Props"),
    ]
    private let propsEmphasisOptions: [(value: String, label: String)] = [
        ("off", "Off"), ("allow", "Allow"), ("emphasize", "Emphasize"),
    ]
    private var hasNFL: Bool { creation.draft.preferredSports.contains(.nfl) }
    private var effectiveMarkets: Set<String> {
        if let m = creation.draft.personalityParams.allowedMarkets, !m.isEmpty { return Set(m) }
        return Set(marketOptions.map { $0.value }.filter { $0 != "prop" || hasNFL })
    }
    private func toggleMarket(_ key: String) {
        var set = effectiveMarkets
        if set.contains(key) {
            if set.count > 1 { set.remove(key) }
        } else {
            set.insert(key)
        }
        creation.draft.personalityParams.allowedMarkets = marketOptions.map { $0.value }.filter { set.contains($0) }
    }
    private var propsEmphasisBind: Binding<String> {
        Binding(get: { creation.draft.personalityParams.propsEmphasis ?? "allow" },
                set: { creation.draft.personalityParams.propsEmphasis = $0 })
    }

    var body: some View {
        AgentSetupPage(creation: creation, title: "Choose its playbook",
                       subtitle: "Pick bet types, markets, and daily limits.") {
            KnobList(betStyleRows)
        }
    }

    private var betStyleRows: [AnyView] {
        [
            AnyView(
                VStack(alignment: .leading, spacing: 10) {
                    rowTitle("Preferred Bet Type")
                    Picker("Bet Type", selection: $creation.draft.personalityParams.preferredBetType) {
                        ForEach(betTypes, id: \.value) { entry in
                            Text(entry.label).tag(entry.value)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            ),
            AnyView(SliderInput(value: $creation.draft.personalityParams.maxPicksPerDay,
                                label: "Max Picks Per Day", labels: maxPicksLabels)),
            AnyView(ToggleInput(value: $creation.draft.personalityParams.skipWeakSlates,
                                label: "Skip Weak Slates")),
            AnyView(ToggleInput(value: $creation.draft.personalityParams.chaseValue,
                                label: "Chase Value", description: "Take positive-EV prices")),
            AnyView(SliderInput(value: $creation.draft.personalityParams.parlayAppetite,
                                label: "Parlay Appetite", labels: parlayLabels)),
            AnyView(ToggleInput(value: $creation.draft.personalityParams.parlaysOnly,
                                label: "Parlays Only")),
            AnyView(marketsRow),
        ]
    }

    private var marketsRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            rowTitle("Markets")
            ForEach(marketOptions.filter { $0.value != "prop" || hasNFL }, id: \.value) { market in
                Button {
                    toggleMarket(market.value)
                } label: {
                    HStack {
                        Text(market.label)
                            .font(.body)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: effectiveMarkets.contains(market.value) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(effectiveMarkets.contains(market.value) ? Color.primary : Color.secondary.opacity(0.45))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(effectiveMarkets.contains(market.value) ? .isSelected : [])
            }
            if hasNFL && effectiveMarkets.contains("prop") {
                Text("Player Props Emphasis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.top, 4)
                Picker("Props Emphasis", selection: propsEmphasisBind) {
                    ForEach(propsEmphasisOptions, id: \.value) { entry in
                        Text(entry.label).tag(entry.value)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private func rowTitle(_ text: String) -> some View {
        Text(text)
            .font(.body.weight(.medium))
            .foregroundStyle(.primary)
    }
}

// MARK: - Page 15: Data trust (signals + price limits)

struct OnboardingBuilderDataTrustPage: View {
    @Bindable var creation: AgentCreationStore

    private let trustLabels = ["Ignore", "Low Trust", "Moderate", "High Trust", "Full Trust"]

    var body: some View {
        AgentSetupPage(creation: creation, title: "Choose its signals",
                       subtitle: "Set how much each source influences a pick.") {
            VStack(alignment: .leading, spacing: 0) {
                KnobList([
                    AnyView(SliderInput(value: $creation.draft.personalityParams.trustModel,
                                        label: "Trust WagerProof Model", labels: trustLabels)),
                    AnyView(SliderInput(value: $creation.draft.personalityParams.trustPolymarket,
                                        label: "Trust Polymarket", labels: trustLabels)),
                    AnyView(ToggleInput(value: $creation.draft.personalityParams.polymarketDivergenceFlag,
                                        label: "Polymarket Divergence Flag",
                                        description: "Flag hard Vegas/Polymarket splits")),
                ])

                KnobSectionHeader(title: "Price limits")
                KnobList([
                    AnyView(OddsInput(value: $creation.draft.personalityParams.maxFavoriteOdds,
                                      label: "Max Favorite Odds", type: .favorite)),
                    AnyView(OddsInput(value: $creation.draft.personalityParams.minUnderdogOdds,
                                      label: "Min Underdog Odds", type: .underdog)),
                ])
            }
        }
    }
}

// MARK: - Page 16: Sport rules (conditional edges)

struct OnboardingBuilderSportRulesPage: View {
    @Bindable var creation: AgentCreationStore

    private let trustLabels = ["Ignore", "Low Trust", "Moderate", "High Trust", "Full Trust"]
    private let sensitivityLabels = ["Minimal", "Low", "Moderate", "High", "Maximum"]
    private let publicThresholdLabels = ["55%", "60%", "65%", "70%", "75%"]
    private let homeBoostLabels = ["Ignore", "Slight", "Moderate", "Strong", "Maximum"]
    private let recentFormLabels = ["Ignore", "Light", "Moderate", "Heavy", "Primary"]

    private var sports: [AgentSport] { creation.draft.preferredSports }
    private var hasFootball: Bool { sports.contains(.nfl) || sports.contains(.cfb) }
    private var hasBasketball: Bool { sports.contains(.nba) || sports.contains(.ncaab) }
    private var hasNBA: Bool { sports.contains(.nba) }
    private var hasNCAAB: Bool { sports.contains(.ncaab) }

    var body: some View {
        AgentSetupPage(creation: creation, title: "Set sport rules",
                       subtitle: "Weigh the factors that matter in each league.") {
            VStack(alignment: .leading, spacing: 0) {
                if hasFootball {
                    KnobSectionHeader(title: "Football")
                    KnobList(footballRows)
                }

                if hasBasketball {
                    KnobSectionHeader(title: "Basketball")
                    KnobList(basketballRows)
                }

                if hasNBA {
                    KnobSectionHeader(title: "NBA trends")
                    KnobList(nbaRows)
                }

                KnobSectionHeader(title: "Situational")
                KnobList(situationalRows)
            }
        }
    }

    private var footballRows: [AnyView] {
        var rows: [AnyView] = [
            AnyView(ToggleInput(value: boolBinding(\.fadePublic),
                                label: "Fade the Public", description: "Bet against the crowd")),
        ]
        if creation.draft.personalityParams.fadePublic == true {
            rows.append(AnyView(SliderInput(value: intBinding(\.publicThreshold, defaultValue: 3),
                                            label: "Public Threshold", labels: publicThresholdLabels)))
        }
        rows.append(AnyView(ToggleInput(value: boolBinding(\.weatherImpactsTotals),
                                        label: "Weather Impacts Totals")))
        if creation.draft.personalityParams.weatherImpactsTotals == true {
            rows.append(AnyView(SliderInput(value: intBinding(\.weatherSensitivity, defaultValue: 3),
                                            label: "Weather Sensitivity", labels: sensitivityLabels)))
        }
        return rows
    }

    private var basketballRows: [AnyView] {
        [
            AnyView(SliderInput(value: intBinding(\.trustTeamRatings, defaultValue: 3),
                                label: "Trust Team Ratings", labels: trustLabels)),
            AnyView(ToggleInput(value: boolBinding(\.paceAffectsTotals),
                                label: "Pace Affects Totals")),
            AnyView(ToggleInput(value: boolBinding(\.fadeBackToBacks),
                                label: "Fade Back-to-Backs", description: "Bet against tired teams")),
        ]
    }

    private var nbaRows: [AnyView] {
        [
            AnyView(SliderInput(value: intBinding(\.weightRecentForm, defaultValue: 3),
                                label: "Weight Recent Form", labels: recentFormLabels)),
            AnyView(ToggleInput(value: boolBinding(\.rideHotStreaks), label: "Ride Hot Streaks")),
            AnyView(ToggleInput(value: boolBinding(\.fadeColdStreaks), label: "Fade Cold Streaks")),
            AnyView(ToggleInput(value: boolBinding(\.trustAtsTrends), label: "Trust ATS Trends")),
            AnyView(ToggleInput(value: boolBinding(\.regressLuck),
                                label: "Regress Luck", description: "Expect runs to snap back")),
        ]
    }

    private var situationalRows: [AnyView] {
        var rows: [AnyView] = [
            AnyView(SliderInput(value: $creation.draft.personalityParams.homeCourtBoost,
                                label: "Home Court/Field Boost", labels: homeBoostLabels)),
        ]
        if hasNCAAB {
            rows.append(AnyView(ToggleInput(value: boolBinding(\.upsetAlert),
                                            label: "Upset Alert", description: "Flag tournament upsets")))
        }
        return rows
    }

    // Bridge optional params to the non-optional bindings the shared inputs
    // expect — same pattern as the standalone wizard's Step 4.
    private func boolBinding(_ keyPath: WritableKeyPath<AgentPersonalityParams, Bool?>) -> Binding<Bool> {
        Binding(
            get: { creation.draft.personalityParams[keyPath: keyPath] ?? false },
            set: { creation.draft.personalityParams[keyPath: keyPath] = $0 }
        )
    }

    private func intBinding(_ keyPath: WritableKeyPath<AgentPersonalityParams, Int?>, defaultValue: Int) -> Binding<Int> {
        Binding(
            get: { creation.draft.personalityParams[keyPath: keyPath] ?? defaultValue },
            set: { creation.draft.personalityParams[keyPath: keyPath] = $0 }
        )
    }
}

// MARK: - Page 17: Custom insights (free-form standing orders)

struct OnboardingBuilderInsightsPage: View {
    @Bindable var creation: AgentCreationStore

    @FocusState private var focusedField: String?

    private struct FieldConfig {
        let title: String
        let icon: String
        let placeholder: String
        let maxLength: Int
        let keyPath: WritableKeyPath<AgentCustomInsights, String?>
    }

    private let fields: [FieldConfig] = [
        .init(
            title: "Betting Philosophy",
            icon: "book.fill",
            placeholder: "e.g., Only take plays with a real edge over the market...",
            maxLength: 500,
            keyPath: \.bettingPhilosophy
        ),
        .init(
            title: "Perceived Edges",
            icon: "chart.line.uptrend.xyaxis",
            placeholder: "e.g., Mispriced totals in divisional games, especially in bad weather...",
            maxLength: 500,
            keyPath: \.perceivedEdges
        ),
        .init(
            title: "Situations to Avoid",
            icon: "xmark.octagon",
            placeholder: "e.g., No primetime games, skip uncertain QB situations...",
            maxLength: 300,
            keyPath: \.avoidSituations
        ),
        .init(
            title: "Target Situations",
            icon: "target",
            placeholder: "e.g., Home dogs off a bye, early-season totals before lines adjust...",
            maxLength: 300,
            keyPath: \.targetSituations
        ),
    ]

    var body: some View {
        AgentSetupPage(creation: creation, title: "Tell it your rules",
                       subtitle: "Add any preferences your agent should follow.", listening: focusedField != nil) {
            VStack(spacing: 0) {
                ForEach(Array(fields.enumerated()), id: \.element.title) { index, field in
                    insightRow(field)
                        .padding(.vertical, 16)
                    if index < fields.count - 1 { Divider() }
                }
            }
        }
    }

    private func insightRow(_ field: FieldConfig) -> some View {
        let binding = Binding<String>(
            get: { creation.draft.customInsights[keyPath: field.keyPath] ?? "" },
            set: { newValue in
                creation.draft.customInsights[keyPath: field.keyPath] =
                    String(newValue.prefix(field.maxLength))
            }
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: field.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(field.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(binding.wrappedValue.count)/\(field.maxLength)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            TextField(
                "",
                text: binding,
                prompt: Text(field.placeholder),
                axis: .vertical
            )
            .accessibilityLabel(field.title)
            .lineLimit(3...6)
            .focused($focusedField, equals: field.title)
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        focusedField == field.title ? Color.primary : .clear,
                        lineWidth: 1
                    )
            )
        }
    }
}
