import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// This catalog belongs to the agent. Account medals have a separate ledger.
struct AgentMedalCatalog: Decodable {
    struct Family: Decodable, Identifiable {
        let id: String
        let name: String
        let note: String
    }

    struct Medal: Decodable, Identifiable {
        let id, family, name, short, rule: String
        let grades: Int
        func art(_ award: AgentMedalAward?) -> String {
            let grade = award?.grade ?? 1
            let suffix = grades == 3 && grade < 3 ? "-g\(grade)" : ""
            return "medal-" + id.dropFirst(6).replacingOccurrences(of: ".", with: "-") + suffix
        }
    }

    let families: [Family]
    let medals: [Medal]
    func contains(_ id: String) -> Bool { medals.contains { $0.id == id } }
    static let shared: Self = {
        guard let url = Bundle.main.url(forResource: "AgentMedals", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(Self.self, from: data) else {
            assertionFailure("AgentMedals.json is missing or malformed")
            return Self(families: [], medals: [])
        }
        return catalog
    }()
}

private typealias Medal = AgentMedalCatalog.Medal

private struct MedalIcon: View {
    let medal: Medal
    let award: AgentMedalAward?
    private var earned: Bool { award != nil }
    let size: CGFloat

    var body: some View {
        Image(medal.art(award))
            .resizable().scaledToFit().frame(width: size, height: size)
            .saturation(earned ? 1 : 0.22).opacity(earned ? 1 : 0.48)
            .accessibilityHidden(true)
    }
}

struct AgentMedalShelf: View {
    let agentID: String
    /// Used only while the server's medals can't be read.
    let items: [AgentBetItem]
    private let store = AgentMedalStore.shared
    @State private var collection = false
    @State private var selected: Medal?
    private let catalog = AgentMedalCatalog.shared

    private struct LoadKey: Equatable { let agentID: String; let items: [AgentBetItem] }
    private var shelf: AgentMedalStore.Shelf? { store.shelf(for: agentID) }
    /// Skips any medal this version of the app can't draw.
    private var dates: [String: AgentMedalAward] {
        (shelf?.awards ?? [:]).filter { catalog.contains($0.key) }
    }

    var body: some View {
        let dates = self.dates
        VStack(alignment: .leading, spacing: 10) {
            Button { collection = true } label: {
                HStack {
                    Text("Achievements").font(.title3.weight(.semibold))
                    Spacer()
                    if shelf != nil {
                        Text("\(dates.count) earned").font(.subheadline.monospacedDigit())
                            .foregroundStyle(Color.appTextSecondary)
                    }
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(preview(dates)) { medal in
                        MedalButton(medal: medal, award: dates[medal.id]) { selected = medal }
                            .frame(width: 82)
                    }
                }
            }.scrollIndicators(.hidden)
        }
        .padding(.top, 12)
        .task(id: LoadKey(agentID: agentID, items: items)) {
            await store.load(agentID: agentID, items: items)
        }
        .sheet(item: $selected) { medal in
            MedalDetail(medal: medal, award: dates[medal.id])
        }
        .sheet(isPresented: $collection) { MedalCollection(dates: dates, isComplete: shelf?.isComplete ?? true) }
    }

    private func preview(_ dates: [String: AgentMedalAward]) -> [Medal] {
        let unlocked = catalog.medals.filter { dates[$0.id] != nil }
            .sorted { (dates[$0.id]?.date ?? "") > (dates[$1.id]?.date ?? "") }
        // Show reachable milestones even for a new agent with no decisions yet.
        let next = catalog.families.compactMap { family in
            catalog.medals.first { $0.family == family.id && dates[$0.id] == nil }
        }
        return unlocked + next
    }
}

private struct MedalButton: View {
    let medal: Medal
    let award: AgentMedalAward?
    private var earned: Bool { award != nil }
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                MedalIcon(medal: medal, award: award, size: 68)
                Text(medal.name).font(.caption.weight(.medium))
                    .foregroundStyle(earned ? Color.primary : Color.appTextSecondary)
                    .multilineTextAlignment(.center).lineLimit(2)
            }.frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityValue(earned ? "Earned" : "Locked")
    }
}

private struct MedalCollection: View {
    let dates: [String: AgentMedalAward]
    let isComplete: Bool
    @State private var selected: Medal?
    @Environment(\.dismiss) private var dismiss
    private let catalog = AgentMedalCatalog.shared
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if !isComplete {
                        Text("Couldn’t update from the server. Patience and Standing medals may be missing.")
                            .font(.footnote).foregroundStyle(Color.appTextSecondary)
                    }
                    ForEach(catalog.families) { family in
                        Text(family.name).font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))], spacing: 15) {
                            ForEach(catalog.medals.filter { $0.family == family.id }) { medal in
                                MedalButton(medal: medal, award: dates[medal.id]) { selected = medal }
                            }
                        }
                        Divider()
                    }
                }.padding()
            }
            .navigationTitle("Achievements")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $selected) { MedalDetail(medal: $0, award: dates[$0.id]) }
        }
    }
}

private struct MedalDetail: View {
    let medal: Medal
    let award: AgentMedalAward?
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(medal.art(award))
                    .resizable().scaledToFit().frame(width: 124, height: 124)
                Text(medal.name).font(.title.bold())
                Text(award.map { ($0.grade.map { ["Bronze", "Silver", "Gold"][$0 - 1] } ?? "Earned") + " · " + $0.date } ?? "Locked")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(award == nil ? Color.secondary : Color.appWin)
                Text(medal.rule)
                if let family = AgentMedalCatalog.shared.families.first(where: { $0.id == medal.family }) {
                    Text(family.note).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(24)
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}

/// New medals for one agent in the return recap.
struct AgentUnlockedMedals: View {
    let dates: [String: AgentMedalAward]
    @State private var selected: Medal?
    var body: some View {
        VStack(spacing: 8) {
            ForEach(AgentMedalCatalog.shared.medals.filter { dates[$0.id] != nil }) { medal in
                Button { selected = medal } label: {
                    HStack {
                        MedalIcon(medal: medal, award: dates[medal.id], size: 52)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Unlocked " + medal.name).font(.subheadline.bold())
                            Text(medal.short).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }.padding(8).background(Color.appWin.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                }.buttonStyle(.plain)
            }
        }
        .sheet(item: $selected) { MedalDetail(medal: $0, award: dates[$0.id]) }
    }
}
