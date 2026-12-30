import SwiftUI
import Charts
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// Player-props digest for the MLB game-detail sheet: pick a player, see their
/// strongest posted line against recent results. Full team-grouped depth stays
/// in `MatchupPropsDetailSheet`.
struct MLBMatchupPropsWidget: View {
    /// Passed in rather than looked up here — the parent already resolves it
    /// for the expand action, and doing the lookup twice per body pass was
    /// pure waste.
    let matchup: MLBPropMatchup
    /// Shared zoom namespace owned by the carousel; the selected signal is the
    /// `matchedTransitionSource` and the pushed detail is the `.zoom` target.
    let namespace: Namespace.ID
    let onSelect: (PlayerPropSelection) -> Void
    let onExpand: () -> Void

    @Environment(PropsStore.self) private var propsStore
    @State private var selectedPlayerId: Int?

    var body: some View {
        // Both halves of the props pipeline are memoized against the store's
        // slate version; recomputing them inline ran the full analytics walk
        // (every player × every prop × their season log) on every body pass.
        if let summary = propsStore.propsInsightSummary(forGamePk: matchup.gamePk) {
            let itemsById = PlayerPropFeedCache.itemsById(for: matchup,
                                                          storeID: propsStore.feedCacheID,
                                                          version: propsStore.matchupsVersion)
            let signals = summary.signals.filter { itemsById[$0.playerId] != nil }
            let active = signals.first { $0.playerId == selectedPlayerId }
                ?? signals.first { $0.playerId == summary.featuredPlayerId }
                ?? signals.first
            MLBMatchupWidget(title: "Player Props", info: .playerProps) {
                VStack(alignment: .leading, spacing: 24) {
                    if signals.count > 1 {
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(signals) { signal in
                                    if let item = itemsById[signal.playerId] {
                                        playerTab(signal, item: item, selected: signal.playerId == active?.playerId)
                                    }
                                }
                            }
                            .padding(2)
                        }
                        .scrollIndicators(.hidden)
                        .sensoryFeedback(.selection, trigger: selectedPlayerId)
                    }

                    if let active, let item = itemsById[active.playerId] {
                        FeaturedPropSignalCard(signal: active, item: item) {
                            var selection = item.selection
                            selection.preferredMarket = active.headline.row.market
                            onSelect(selection)
                        }
                        .matchedTransitionSource(id: item.selection.transitionID, in: namespace)
                        .id(active.playerId)
                    }

                    Text(summary.headline)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    InsightExpandFooter(label: "All \(summary.totalProps) props", action: onExpand)
                }
            }
        }
    }

    private func playerTab(_ signal: PropSignal, item: PlayerPropFeedItem, selected: Bool) -> some View {
        Button { selectedPlayerId = signal.playerId } label: {
            VStack(spacing: 7) {
                PlayerHeadshot(playerId: signal.playerId, size: 48)
                    .frame(width: 48, height: 48)
                    .overlay(Circle().stroke(
                        selected ? Color.appTextPrimary : Color(hex: Int(item.teamPrimaryHex)).opacity(0.8),
                        lineWidth: selected ? 2.5 : 1.5
                    ))
                Text(signal.playerName.split(separator: " ").dropFirst().joined(separator: " "))
                    .font(.system(size: 12, weight: selected ? .bold : .medium))
                    .foregroundStyle(selected ? Color.appTextPrimary : Color.appTextSecondary)
                    .lineLimit(1)
            }
            .frame(width: 70)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(signal.playerName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Featured signal

private struct FeaturedPropSignalCard: View {
    let signal: PropSignal
    let item: PlayerPropFeedItem
    let onTap: () -> Void

    private var computed: MLBPropComputedAtLine { signal.headline.computed }
    private var market: String { MLBPlayerProps.marketLabel(signal.headline.row.market) }
    private var tint: Color { propRateTint(computed) }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    PlayerHeadshot(playerId: signal.playerId, size: 40)
                        .frame(width: 40, height: 40)
                        .overlay(
                            Circle()
                                .stroke(Color(hex: Int(item.teamPrimaryHex)).opacity(0.85), lineWidth: 1.5)
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(signal.playerName)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.appTextPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(playerContext)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.appTextSecondary)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 0) {
                        Text(computed.l10.pctLabel)
                            .font(.system(size: 24, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tint)
                        Text("\(computed.l10.fractionLabel) over")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.appTextMuted)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.appTextMuted)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Over \(MLBPlayerProps.formatLine(computed.line)) \(market)")
                        .mlbPickText()
                        .multilineTextAlignment(.leading)
                    if let prices {
                        Text(prices)
                            .font(.system(size: 14))
                            .monospacedDigit()
                            .foregroundStyle(Color.appTextSecondary)
                    }
                }

                PropEvidenceChart(
                    bars: Array(computed.chartGames.suffix(10)),
                    line: computed.line
                )

                HStack(spacing: 18) {
                    propStat(label: "RECENT", value: computed.l10.pctLabel, tint: tint)
                    propStat(
                        label: "SEASON",
                        value: computed.season.pctLabel,
                        tint: Color.appTextPrimary
                    )
                    Spacer(minLength: 0)
                    chartLegend
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: item.selection.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(signal.playerName), \(market), over \(MLBPlayerProps.formatLine(computed.line)), \(computed.l10.fractionLabel) recent games over, \(computed.l10.pctLabel) recent over rate, \(computed.season.pctLabel) season over rate"
        )
        .accessibilityHint("Opens this player's prop details")
    }

    private var prices: String? {
        let over = MLBPlayerProps.formatOdds(computed.overOdds)
        let under = MLBPlayerProps.formatOdds(computed.underOdds)
        let parts = [over == "-" ? nil : "Over \(over)", under == "-" ? nil : "Under \(under)"].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var playerContext: String {
        let role = signal.isPitcher ? "Starting pitcher" : signal.battingOrder.map { "Batting #\($0)" }
        return [signal.teamAbbr.isEmpty ? nil : signal.teamAbbr, role]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private func propStat(label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Color.appTextMuted)
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
    }

    private var chartLegend: some View {
        HStack(spacing: 9) {
            legendItem("Above", color: .appWin)
            legendItem("At/below", color: .appAccentBlue)
        }
    }

    private func legendItem(_ text: String, color: Color) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(Color.appTextMuted)
        }
    }
}

private struct PropEvidenceChart: View {
    let bars: [MLBPropChartBar]
    let line: Double

    private var maxValue: Double {
        max(line * 1.5, bars.map(\.value).max() ?? 0, line + 1, 1)
    }

    private var dateLabelIds: [String] {
        guard !bars.isEmpty else { return [] }
        let middle = bars[bars.count / 2]
        return Array(Set([bars[0].id, middle.id, bars[bars.count - 1].id]))
            .sorted()
            .map(String.init)
    }

    var body: some View {
        if bars.isEmpty {
            Text("No recent game results")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.appTextMuted)
                .frame(maxWidth: .infinity, minHeight: 96)
        } else {
            Chart {
                ForEach(bars) { bar in
                    BarMark(
                        x: .value("Game", String(bar.id)),
                        y: .value("Result", bar.value),
                        width: .ratio(0.56)
                    )
                    .cornerRadius(3)
                    .foregroundStyle(bar.cleared ? Color.appWin : Color.appAccentBlue.opacity(0.72))
                    .annotation(position: .top, spacing: 2) {
                        Text(MLBPlayerProps.formatBarValue(bar.value))
                            .font(.system(size: 7, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(bar.cleared ? Color.appWin : Color.appAccentBlue)
                    }
                }

                RuleMark(y: .value("Posted line", line))
                    .lineStyle(StrokeStyle(lineWidth: 1.25, dash: [4, 3]))
                    .foregroundStyle(Color.appAccentAmber)
                    .annotation(position: .top, alignment: .trailing, spacing: 2) {
                        Text("LINE \(MLBPlayerProps.formatLine(line))")
                            .font(.system(size: 7, weight: .heavy, design: .rounded))
                            .tracking(0.35)
                            .foregroundStyle(Color.appAccentAmber)
                    }
            }
            .chartXScale(domain: bars.map { String($0.id) })
            .chartYScale(domain: 0...maxValue)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: dateLabelIds) { value in
                    AxisTick().foregroundStyle(Color.appBorder.opacity(0.4))
                    AxisValueLabel {
                        if let idString = value.as(String.self),
                           let id = Int(idString),
                           let date = bars.first(where: { $0.id == id })?.date,
                           let short = shortDate(date) {
                            Text(short)
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(Color.appTextMuted)
                        }
                    }
                }
            }
            .chartPlotStyle { plot in
                plot
                    .background(Color.appSurface.opacity(0.28))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .frame(height: 112)
            .accessibilityHidden(true)
        }
    }

    private func shortDate(_ iso: String) -> String? {
        let parts = iso.split(separator: "-")
        guard parts.count >= 3,
              let month = Int(parts[1]),
              let day = Int(parts[2].prefix(2)) else { return nil }
        return "\(month)/\(day)"
    }
}

private func propRateTint(_ computed: MLBPropComputedAtLine) -> Color {
    guard !computed.l10.lowConfidence, let pct = computed.l10.pct else {
        return Color.appTextSecondary
    }
    if pct >= 70 { return Color.appWin }
    if pct <= 30 { return Color.appAccentBlue }
    if pct >= 55 { return Color.appAccentAmber }
    return Color.appTextSecondary
}
