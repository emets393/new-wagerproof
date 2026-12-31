import SwiftUI
import UIKit
import WagerproofDesign
import WagerproofModels
import WagerproofStores

struct PickHistorySheet: View {
    /// Picks + parlay tickets interleaved, newest first.
    let items: [AgentBetItem]
    var agentName: String = "Agent"
    var agentColor: Color = .appPrimary
    var spriteIndex: Int = 0
    var ownerStore: AgentDetailStore?

    @Environment(AuthStore.self) private var auth: AuthStore?
    @Environment(\.dismiss) private var dismiss
    @State private var statusFilter: AgentPick.PickResultStatus? = nil
    @State private var sportFilter: AgentSport? = nil
    @State private var sortOrder: PickSort = .newest
    @State private var startIndex: Int?
    @State private var auditStore = AgentPickAuditStore()

    private enum PickSort: String, CaseIterable {
        case newest = "Newest"
        case oldest = "Oldest"
        case units = "Most Units"
    }

    private var sportsAvailable: [AgentSport] {
        // A true multi-sport parlay has no single sport (sportForFilter == nil)
        // — it only surfaces under "All Sports", never a specific pill.
        var seen = Set<AgentSport>()
        return items.compactMap { item in
            guard let sport = item.sportForFilter else { return nil }
            return seen.insert(sport).inserted ? sport : nil
        }
    }

    private var filteredItems: [AgentBetItem] {
        let filtered = items
            .filter { statusFilter == nil || $0.result == statusFilter }
            .filter { sportFilter == nil || $0.sportForFilter == sportFilter }
        switch sortOrder {
        case .newest: return filtered.sorted { sortKey($0) > sortKey($1) }
        case .oldest: return filtered.sorted { sortKey($0) < sortKey($1) }
        case .units:  return filtered.sorted { $0.units > $1.units }
        }
    }

    private func sortKey(_ item: AgentBetItem) -> String { "\(item.gameDate)|\(item.createdAt)" }

    var body: some View {
        let results = filteredItems
        NavigationStack {
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { statusMenu; sportMenu; sortMenu }.padding(.horizontal, 20)
                }
                if results.isEmpty {
                    ContentUnavailableView(items.isEmpty ? "No pick history yet" : "No matches", systemImage: "clock")
                } else {
                    List {
                        AgentProfilePicks(items: results, accent: agentColor, showDates: true, ownerStore: ownerStore) { startIndex = $0 }
                            .pickListRow(inset: 20)
                    }
                    .pickListStyle()
                    .id("\(statusFilter?.rawValue ?? "")-\(sportFilter?.label ?? "")-\(sortOrder.rawValue)")
                }
            }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle("\(agentName) · History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .overlay { WatchlistSaveFeedback(user: WatchlistStore.user(auth), inHistory: true) }
        .modifier(TicketDeleteFailure(store: ownerStore))
        .sheet(isPresented: Binding(get: { startIndex != nil }, set: { if !$0 { startIndex = nil } })) {
            AgentPickFocusView(items: results, agentName: agentName, accent: agentColor, spriteIndex: spriteIndex,
                               startIndex: startIndex ?? 0, relationship: ownerStore == nil ? "unknown" : "own",
                               onAudit: { auditStore.present(pick: $0) }, onClose: { startIndex = nil })
                .sheet(isPresented: $auditStore.isPresented) {
                    if let pick = auditStore.selectedPick {
                        AgentPickPayloadAuditSheet(pick: pick, payload: auditStore.payload)
                    }
                }
        }
    }

    private var statusMenu: some View {
        Menu {
            Picker("Result", selection: $statusFilter) {
                Text("All Results").tag(AgentPick.PickResultStatus?.none)
                Text("Wins").tag(AgentPick.PickResultStatus?.some(.won))
                Text("Losses").tag(AgentPick.PickResultStatus?.some(.lost))
                Text("Pending").tag(AgentPick.PickResultStatus?.some(.pending))
                Text("Pushes").tag(AgentPick.PickResultStatus?.some(.push))
            }
        } label: {
            filterPill(text: statusFilter.map(Self.statusName) ?? "Result",
                       isActive: statusFilter != nil,
                       tint: statusFilter.map(Self.statusColor) ?? agentColor)
        }
        .sensoryFeedback(.selection, trigger: statusFilter)
    }

    private var sportMenu: some View {
        Menu {
            Picker("Sport", selection: $sportFilter) {
                Text("All Sports").tag(AgentSport?.none)
                ForEach(sportsAvailable, id: \.self) { sport in
                    Text(sport.label).tag(AgentSport?.some(sport))
                }
            }
        } label: {
            filterPill(text: sportFilter?.label ?? "Sport",
                       isActive: sportFilter != nil,
                       tint: agentColor)
        }
        .sensoryFeedback(.selection, trigger: sportFilter)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $sortOrder) {
                ForEach(PickSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        } label: {
            filterPill(text: sortOrder == .newest ? "Sort By" : sortOrder.rawValue,
                       isActive: sortOrder != .newest,
                       tint: agentColor)
        }
        .sensoryFeedback(.selection, trigger: sortOrder)
    }

    private func filterPill(text: String, isActive: Bool, tint: Color) -> some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isActive ? tint : Color.appTextSecondary)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.appTextSecondary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 38)
        .background(.white.opacity(0.08), in: Capsule())
        .overlay {
            if isActive {
                Capsule().strokeBorder(tint.opacity(0.5), lineWidth: 1)
            }
        }
        .contentShape(Capsule())
    }

    private static func statusName(_ r: AgentPick.PickResultStatus) -> String {
        switch r {
        case .won: return "Wins"
        case .lost: return "Losses"
        case .push: return "Pushes"
        case .pending: return "Pending"
        }
    }

    private static func statusColor(_ r: AgentPick.PickResultStatus) -> Color {
        switch r {
        case .won: return .appWin
        case .lost: return .appLoss
        case .push: return .appPending
        case .pending: return .appTextSecondary
        }
    }
}
