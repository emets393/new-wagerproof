import SwiftUI
import WagerproofDesign
import WagerproofModels

/// Wins, losses, pushes, net units and new medals since the last visit. Each
/// result opens to show the final score, price and stake.
struct AgentResultsRecapSheet: View {
    let recap: AgentResultsRecap
    /// Keyed by lowercase agent ID.
    let agents: [String: Agent]
    /// Called as each agent's medals come on screen.
    var onMedalsSeen: ([AgentMedalUnlock]) -> Void = { _ in }
    let onOpenAgent: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.xl) {
                    if !recap.settled.isEmpty { summary }
                    ForEach(recap.groups) { group in
                        AgentResultsGroup(group: group, agent: agents[group.agentID], medals: recap.medals(for: group.agentID),
                                          onMedalsSeen: onMedalsSeen) {
                            onOpenAgent(agents[group.agentID]?.id ?? group.agentID)
                        }
                    }
                    if !recap.corrections.isEmpty { corrections }
                    if recap.hasEstimatedPrice {
                        Text("A win with no recorded price uses the app’s standard payout, so its units are an estimate.")
                            .font(.footnote)
                            .foregroundStyle(Color.appTextSecondary)
                    }
                }
                .padding(Spacing.lg)
            }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle(recap.hasResults ? "While you were away" : "New achievements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip") { dismiss() }.accessibilityIdentifier("agentResults.skip")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("agentResults.recap")
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(AgentResultsFormat.units(recap.tally.netUnits))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .foregroundStyle(AgentResultsFormat.tint(recap.tally.netUnits))
                Text("\(AgentResultsFormat.count(recap.tally.settled, "result")) since \(recap.since.formatted(.dateTime.month(.abbreviated).day()))")
                    .font(.subheadline)
                    .foregroundStyle(Color.appTextSecondary)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: Spacing.sm) {
                tile(recap.tally.wins, "Won", .appWin)
                tile(recap.tally.losses, "Lost", .appLoss)
                tile(recap.tally.pushes, "Pushed", .appPush)
            }
        }
    }

    private func tile(_ value: Int, _ label: String, _ tint: Color) -> some View {
        VStack(spacing: Spacing.xxs) {
            Text("\(value)").font(.title2.bold().monospacedDigit()).foregroundStyle(value > 0 ? tint : .appTextSecondary)
            Text(label).font(.caption).foregroundStyle(Color.appTextSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.md)
        .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: CornerRadius.lg, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label.lowercased())")
    }

    /// Kept out of the totals above, because the user already saw these once.
    private var corrections: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Corrected results").font(.headline).accessibilityAddTraits(.isHeader)
            Text(recap.settled.isEmpty
                ? "These changed after you last saw them."
                : "These changed after you last saw them. They aren’t in the totals above.")
                .font(.footnote)
                .foregroundStyle(Color.appTextSecondary)
            ForEach(recap.corrections) { item in
                AgentResultRow(
                    ticket: item.ticket,
                    note: AgentResultsFormat.correction(item, agent: agents[item.ticket.agentID]?.name)
                )
            }
        }
    }
}

private struct AgentResultsGroup: View {
    let group: AgentResultsRecap.AgentGroup
    let agent: Agent?
    let medals: [AgentMedalUnlock]
    let onMedalsSeen: ([AgentMedalUnlock]) -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button(action: onOpen) {
                HStack(spacing: Spacing.md) {
                    if let agent {
                        AgentPortrait(index: agent.spriteIndex, color: AgentColorPalette.primary(for: agent.avatarColor), size: 32)
                    }
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(agent?.name ?? "Your agent").font(.headline).foregroundStyle(Color.appTextPrimary)
                        if !group.tickets.isEmpty {
                            Text(group.tally.record).font(.caption.monospacedDigit()).foregroundStyle(Color.appTextSecondary)
                        }
                    }
                    Spacer(minLength: Spacing.sm)
                    if !group.tickets.isEmpty {
                        Text(AgentResultsFormat.units(group.tally.netUnits))
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(AgentResultsFormat.tint(group.tally.netUnits))
                    }
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.appTextMuted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this agent")
            if !medals.isEmpty {
                AgentUnlockedMedals(dates: AgentMedalAward.best(medals)).onAppear { onMedalsSeen(medals) }
            }
            ForEach(group.tickets) { AgentResultRow(ticket: $0) }
        }
    }
}

private struct AgentResultRow: View {
    let ticket: AgentSettledTicket
    var note: String?
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if let final = ticket.actualResult, !final.isEmpty { detail("Final", final) }
                ForEach(Array(ticket.legs.enumerated()), id: \.offset) { _, leg in
                    detail(AgentResultsFormat.word(leg.result), [leg.selection, leg.matchup].filter { !$0.isEmpty }.joined(separator: " · "))
                }
                detail("Price", ticket.odds ?? "Not recorded")
                detail("Stake", "\(ticket.stake.formatted(.number.precision(.fractionLength(0...1))))u")
                detail("Settled", ticket.gradedAt.formatted(date: .abbreviated, time: .shortened))
            }
            .padding(.vertical, Spacing.sm)
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: AgentResultsFormat.symbol(ticket.result))
                    .foregroundStyle(AgentResultsFormat.tint(ticket.result))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(ticket.selection.isEmpty ? "Pick" : ticket.selection)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.appTextPrimary)
                    if !ticket.matchup.isEmpty {
                        Text(ticket.matchup).font(.caption).foregroundStyle(Color.appTextSecondary)
                    }
                    if let note { Text(note).font(.caption.weight(.medium)).foregroundStyle(Color.appPending) }
                }
                Spacer(minLength: Spacing.sm)
                Text(AgentResultsFormat.units(ticket.netUnits) + (ticket.isPriceEstimated ? " est." : ""))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(AgentResultsFormat.tint(ticket.result))
            }
            .multilineTextAlignment(.leading)
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(spoken)
        }
        .tint(Color.appTextMuted)
    }

    private var spoken: String {
        [AgentResultsFormat.word(ticket.result), ticket.selection, ticket.matchup,
         AgentResultsFormat.units(ticket.netUnits), note ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Text(title).foregroundStyle(Color.appTextSecondary)
            Spacer(minLength: Spacing.sm)
            Text(value).foregroundStyle(Color.appTextPrimary).multilineTextAlignment(.trailing)
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }
}

private enum AgentResultsFormat {
    static func units(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == 0 { return "0.00u" }
        return (rounded > 0 ? "+" : "−") + String(format: "%.2fu", abs(rounded))
    }
    static func count(_ value: Int, _ noun: String) -> String { "\(value) \(noun)\(value == 1 ? "" : "s")" }
    static func tint(_ value: Double) -> Color { abs(value) < 0.005 ? .appTextPrimary : value > 0 ? .appWin : .appLoss }
    static func tint(_ result: AgentPick.PickResultStatus) -> Color {
        switch result {
        case .won: .appWin
        case .lost: .appLoss
        case .push, .pending: .appTextSecondary
        }
    }
    static func symbol(_ result: AgentPick.PickResultStatus) -> String {
        switch result {
        case .won: "checkmark.circle.fill"
        case .lost: "xmark.circle.fill"
        case .push: "equal.circle.fill"
        case .pending: "clock"
        }
    }
    static func word(_ result: AgentPick.PickResultStatus) -> String {
        switch result {
        case .won: "Won"
        case .lost: "Lost"
        case .push: "Push"
        case .pending: "Pending"
        }
    }
    static func correction(_ item: AgentResultsRecap.Correction, agent: String?) -> String {
        let change = item.previousResult == item.ticket.result
            ? "Units changed from \(units(item.previousNetUnits))"
            : "Changed from \(word(item.previousResult).lowercased()) to \(word(item.ticket.result).lowercased())"
        return [agent, change].compactMap { $0 }.joined(separator: " · ")
    }
}
