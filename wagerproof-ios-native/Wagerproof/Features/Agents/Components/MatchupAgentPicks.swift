import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

extension View {
    func matchupTitle() -> some View {
        font(.system(size: 22, weight: .bold)).tracking(-0.7).foregroundStyle(.primary)
    }
}

struct MatchupInfo: Identifiable {
    let title: String
    let paragraphs: [String]
    var id: String { title }
    init(_ title: String, _ paragraphs: String...) {
        self.title = title
        self.paragraphs = paragraphs
    }
}

struct MatchupInfoButton: View {
    let info: MatchupInfo
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Image(systemName: "info.circle").font(.system(size: 18, weight: .medium))
                .foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, -11)
        .accessibilityLabel("Explain \(info.title)")
        .sheet(isPresented: $presented) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(Array(info.paragraphs.enumerated()), id: \.offset) { index, copy in
                            let pair = copy.split(separator: "\n", maxSplits: 1)
                            VStack(alignment: .leading, spacing: 6) {
                                if pair.count == 2 { Text(pair[0]).font(.headline) }
                                Text(pair.last ?? "").font(.body).foregroundStyle(index == 0 ? Color.primary : .secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(index == 0 ? 16 : 0)
                            .background(.secondary.opacity(index == 0 ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 18))
                        }
                    }.padding(21)
                }
                .navigationTitle(info.title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Close", systemImage: "xmark") { presented = false }
                    }
                }
            }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
    }
}

/// Use the same ranked pick feed and ticket drill-down as Agents. The server
/// search bounds the page, while sport and game ID enforce exact membership.
struct MatchupAgentPicks: View {
    let sport: AgentSport
    let gameID: String
    let away: String
    let home: String
    @Environment(ProAccessStore.self) private var access
    @Environment(AgentPickAuditStore.self) private var audit: AgentPickAuditStore?
    @State private var groups: [[TopAgentPickFeedRow]] = []
    @State private var focused: TopAgentPickFeedRow?
    @Environment(HomeFeedStore.self) private var feed: HomeFeedStore?
    @Environment(GamesStore.self) private var games: GamesStore?

    private var enabled: Bool { !access.isLoading && !access.isTierRestricted(.pro) && !gameID.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if enabled, !groups.isEmpty {
                HStack {
                    Text("Agent Picks").matchupTitle()
                    Spacer()
                    MatchupInfoButton(info: MatchupInfo("Agent Picks",
                        "Ranked agents\nThese are published picks for this matchup from agents on the top 10 leaderboard. Agreement above includes the broader public pool.",
                        "Reading a profile\nThe record shows wins, losses and pushes. W or L indicates a streak. Units measure net performance.",
                        "Reading a ticket\nThe gauge shows confidence out of five. Each pick retains the price at publication. Tap a ticket to open the pick."))
                }.matchupSurface(bottom: 0)
                ForEach(groups, id: \.first?.avatarId) { rows in
                    if let agent = rows.first {
                        profile(agent)
                        GeometryReader { geo in
                            let pairWidth = (geo.size.width - 10) / 2
                            let width = pairWidth >= 158 ? min(AgentPickMiniTicket.width, pairWidth) : AgentPickMiniTicket.width
                            ScrollView(.horizontal) {
                                HStack(spacing: 10) {
                                    ForEach(rows) { row in
                                        AgentPickMiniTicket(pick: row.asAgentPick, accent: tint(row),
                                                                matchupSelection: selection(row), matchupWidth: width)
                                            .matchupSave(open: { focused = row }) {
                                                WatchlistPick.from(.pick(row.asAgentPick), feed: feed, games: games).first
                                            }
                                    }
                                }.padding(.vertical, 5)
                            }.scrollIndicators(.hidden)
                        }.frame(height: AgentPickMiniTicket.height + 10).padding(.bottom, 26)
                        Divider()
                    }
                }
            }
        }
        .task(id: enabled ? gameID : "") {
            groups = []
            guard enabled else { return }
            let rows: [TopAgentPickFeedRow]
            #if DEBUG
            if ScreenshotHarness.isActive {
                rows = TopAgentPicksFixtures.matchupSample
            } else {
                rows = await loadPicks()
            }
            #else
            rows = await loadPicks()
            #endif
            guard !Task.isCancelled else { return }
            let matching = rows.filter { $0.sport == sport && $0.gameId == gameID }
            groups = Dictionary(grouping: matching, by: \.avatarId).values.sorted {
                ($0.first?.agentRank ?? .max) < ($1.first?.agentRank ?? .max)
            }
        }
        .sheet(item: $focused) { row in
            let picks = groups.first { $0.first?.avatarId == row.avatarId } ?? [row]
            AgentPickFocusView(items: picks.map { .pick($0.asAgentPick) }, agentName: row.agentName,
                accent: tint(row), spriteIndex: AgentSpriteIndex.forSeed(row.avatarId),
                startIndex: picks.firstIndex(of: row) ?? 0,
                onAudit: { audit?.present(pick: $0) }, onClose: { focused = nil })
        }
    }

    private func loadPicks() async -> [TopAgentPickFeedRow] {
        (try? await AgentPicksService.fetchTopAgentPicksFeed(searchText: home, limit: 200)) ?? []
    }

    private func selection(_ row: TopAgentPickFeedRow) -> String {
        var name = row.pickSelection
        if sport == .nfl {
            for team in [away, home] {
                if let nick = NFLTeamAssets.byAbbr[NFLTeamAssets.abbr(for: team)]?.nick {
                    name = name.replacingOccurrences(of: team, with: nick)
                }
            }
        }
        return name.replacingOccurrences(of: " Moneyline", with: " ML")
    }

    private func tint(_ row: TopAgentPickFeedRow) -> Color {
        AgentColorPalette.primary(for: row.agentAvatarColor)
    }

    private func profile(_ row: TopAgentPickFeedRow) -> some View {
        let streak = row.agentCurrentStreak
        let suffix = streak == 0 ? "" : " · \(abs(streak))\(streak > 0 ? "W" : "L")"
        return HStack(spacing: 12) {
            AgentMascot(index: AgentSpriteIndex.forSeed(row.avatarId), color: tint(row), size: 48,
                         identity: row.avatarId, crownRank: row.agentRank)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if let rank = row.agentRank { Text("#\(rank)").font(.caption).foregroundStyle(.secondary) }
                    Text(row.agentName).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                }
                Text(row.sport.label).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(row.agentWins)–\(row.agentLosses)–\(row.agentPushes)\(suffix)")
                Text(String(format: "%+.2fu", row.agentNetUnits)).foregroundStyle(row.agentNetUnits >= 0 ? Color.appWin : Color.appLoss)
            }.font(.system(size: 13, weight: .medium)).fixedSize()
        }.padding(.top, 24).padding(.bottom, 9)
    }
}

struct MatchupAgentStack: View {
    let avatars: [ConsensusAvatar]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = 0
    @State private var enteredViewport = false
    var body: some View {
        HStack(spacing: -10) {
            ForEach(Array(avatars.enumerated()), id: \.element.id) { index, avatar in
                AgentPortrait(index: avatar.spriteIndex,
                              color: AgentColorPalette.primary(for: avatar.color ?? "#6366f1"), size: 30)
                    .accessibilityHidden(false).accessibilityLabel(avatar.name)
                    .scaleEffect(index < visible || reduceMotion ? 1 : 0.25, anchor: .bottom)
                    .opacity(index < visible || reduceMotion ? 1 : 0)
                    .zIndex(Double(5-index))
            }
        }
        .onScrollVisibilityChange(threshold: 0.5) { if $0 { enteredViewport = true } }
        .task(id: enteredViewport ? avatars.map(\.id) : []) {
            guard enteredViewport else { return }
            guard !reduceMotion else { return }
            visible = 0
            for i in avatars.indices {
                guard !Task.isCancelled else { return }
                withAnimation(.spring(duration: 0.35, bounce: 0.28)) { visible = i+1 }
                try? await Task.sleep(for: .milliseconds(85))
            }
        }
    }
}
