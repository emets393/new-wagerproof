import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// Freeze the drawer's pages while the feed is refreshing in the background.
struct RosterTicket: Identifiable {
    let id = UUID()
    let agent: Agent
    let items: [AgentBetItem]
    let index: Int
}

struct RosterTicketDrawer: View {
    let selection: RosterTicket
    @Environment(AuthStore.self) private var auth
    private var relationship: String {
        guard case .authenticated(let uid) = auth.phase else { return "unknown" }
        return selection.agent.userId.lowercased() == uid.uuidString.lowercased() ? "own" : "followed"
    }
    @State private var audit = AgentPickAuditStore()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AgentPickFocusView(
            items: selection.items, agentName: selection.agent.name,
            accent: AgentColorPalette.primary(for: selection.agent.avatarColor),
            spriteIndex: selection.agent.spriteIndex, startIndex: selection.index, relationship: relationship,
            onAudit: { audit.present(pick: $0) }, onClose: { dismiss() }
        )
        .sheet(isPresented: $audit.isPresented) {
            if let pick = audit.selectedPick {
                AgentPickPayloadAuditSheet(pick: pick, payload: audit.payload)
            }
        }
    }
}

/// Separate from the agent's List row so paging picks never triggers its swipe actions.
struct RosterPicks: View {
    let agent: Agent
    let items: [AgentBetItem]
    let pinned: Bool
    @Binding var ticket: RosterTicket?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let accent = AgentColorPalette.primary(for: agent.avatarColor)
        let peek: CGFloat = typeSize >= .xxLarge ? 24 : 48
        VStack(alignment: .leading, spacing: 8) {
            if pinned {
                Text(agent.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
            }
            ScrollView(.horizontal) {
                // Size the row to its tallest ticket up front. A lazy stack would
                // clip a longer selection when scrolling from a shorter one.
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        AgentTicketTarget(item: item, onSelect: {
                            ticket = RosterTicket(agent: agent, items: items, index: index)
                        }) {
                            RosterPickPreview(item: item, accent: accent)
                        }
                        .containerRelativeFrame(.horizontal) { width, _ in
                            min(390, max(width - peek, width * 0.86))
                        }
                        .accessibilityIdentifier("roster.ticket." + item.id)
                        .accessibilityValue("\(index + 1) of \(items.count)")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollIndicators(.hidden)
        }
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(agent.name)’s picks")
    }
}

private struct RosterPickPreview: View {
    let item: AgentBetItem
    let accent: Color
    @State private var visible = false
    @Environment(\.rosterMotionEnabled) private var animateReasons
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var reasonSize: CGFloat = 13
    @ScaledMetric(relativeTo: .callout) private var minimumHeight: CGFloat = 104

    var body: some View {
        if case .pick(let pick) = item {
            VStack(alignment: .leading, spacing: 6) {
                AgentSlateCard(pick: pick, accent: accent)
                let reasons = item.rowReasons
                if !reasons.isEmpty {
                    HomeReasonLine(reasons: reasons, seed: item.id, size: reasonSize,
                                   isActive: animateReasons && visible, maxLines: typeSize.isAccessibilitySize ? 4 : 2)
                        .padding(.horizontal, 8)
                        .accessibilityLabel(reasons.map(\.spoken).joined(separator: ". "))
                }
            }
            .onScrollVisibilityChange(threshold: 0.1) { visible = $0 }
        } else {
            AgentTicketSummary(item: item, accent: accent, day: AgentDay.slate.today, isActive: visible)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: minimumHeight, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 16))
                .contentShape(Rectangle())
                // Off-screen cards must not keep running reason animations.
                .onScrollVisibilityChange(threshold: 0.1) { visible = $0 }
        }
    }
}
