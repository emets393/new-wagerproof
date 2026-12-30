import SwiftUI
import WagerproofDesign
import WagerproofModels

struct NflCheatSheetView: View {
    let rows: [NflCheatRow]
    let trenches: [NflTrenchRow]
    @Environment(\.dismiss) private var dismiss
    @State private var family = "rushing"
    @State private var side = "defense"
    @State private var position = "RB"
    @State private var alignment = ""
    @State private var team = ""

    @State private var sortKey = ""
    @State private var ascending = false
    @State private var showGuide = false
    @State private var scroll = ScrollPosition()
    @ScaledMetric(relativeTo: .caption) private var teamWidth: CGFloat = 132
    @ScaledMetric(relativeTo: .caption) private var columnWidth: CGFloat = 108

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                filters
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                Text("Tap a header to sort · Swipe for more stats")
                    .font(.caption)
                    .foregroundStyle(Color.appTextMuted)
                    .padding(12)
                let data = sortedRows
                if data.isEmpty {
                    ContentUnavailableView {
                        Label("No stats this week", systemImage: "tablecells")
                    } description: {
                        Text("Try another team or matchup filter.")
                    } actions: {
                        if !team.isEmpty { Button("Show all teams") { team = "" } }
                    }
                } else {
                    table(data)
                }
            }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle("Cheat sheet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Column guide", systemImage: "info.circle") { showGuide = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showGuide) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(description)
                            Text("Each stat shows its value, difference from league average and rank when available. A dash means no data.")
                            columnGuide
                        }
                        .font(.subheadline)
                        .padding()
                    }
                    .navigationTitle("Column guide")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("Done") { showGuide = false }
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .onChange(of: family) {
                alignment = ""
                if !positions.contains(position) { position = positions[0] }
            }
            .onChange(of: side) { alignment = "" }
            .onChange(of: tableKey) {
                sortKey = ""
                ascending = false
                scroll.scrollTo(point: .zero)
            }
            .onChange(of: team) { scroll.scrollTo(y: 0) }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                menu("Family", familyLabel) {
                    pick("Trenches", "trenches", $family)
                    pick("Passing", "passing", $family)
                    pick("Rushing", "rushing", $family)
                    pick("Receiving", "receiving", $family)
                }
                if family != "trenches" {
                    menu("Side", side == "defense" ? "Defense" : "Offense") {
                        pick("Offense", "offense", $side)
                        pick("Defense", "defense", $side)
                    }
                }
                if showsPosition {
                    menu("Position", position) {
                        ForEach(positions, id: \.self) { value in
                            Button(value) { position = value; alignment = "" }
                        }
                    }
                }
                if family == "receiving" && side == "defense" {
                    menu("Alignment", alignment.isEmpty ? "Any" : alignment.capitalized) {
                        Button("Any") { alignment = "" }
                        Button("Slot") { alignment = "slot" }
                        Button("Wide") { alignment = "wide" }
                    }
                }
                menu("Team", team.isEmpty ? "All teams" : team) {
                    Button("All teams") { team = "" }
                    ForEach(teams, id: \.self) { value in
                        Button(value) { team = value }
                    }
                }
            }
        }
    }

    private var description: String {
        if family == "trenches" {
            return "Offensive line against this week's front. Positive pass or run edge favors the line on the row."
        }
        let who = team.isEmpty ? "Every team" : team
        let cut = alignment.isEmpty ? (showsPosition ? position : "") : alignment
        return "\(who) \(side), \(family)\(cut.isEmpty ? "" : " · \(cut)"). Green helps the side on screen. 1st is best for that side."
    }

    private var tableKey: String {
        if family == "trenches" { return "trenches" }
        if !alignment.isEmpty, family == "receiving", side == "defense" { return alignment == "slot" ? "recv_def_slot" : "recv_def_wide" }
        switch (family, side) {
        case ("passing", "offense"): return "pass_off"
        case ("passing", "defense"): return "pass_def"
        case ("rushing", "offense"): return "rush_off"
        case ("rushing", "defense"): return position == "QB" ? "rush_def_QB" : "rush_def_RB"
        case ("receiving", "offense"): return "recv_off"
        default:
            switch position {
            case "TE": return "recv_def_TE"
            case "RB": return "recv_def_RB"
            default: return "recv_def_WR"
            }
        }
    }

    private var columns: [String] {
        if family == "trenches" {
            return ["Pass edge", "Run edge", "Pressure faced", "Yards before contact", "Front pressure", "Front yards"]
        }
        return NflCheatSheetMath.columns[tableKey] ?? []
    }

    private struct Cell {
        let value: Double?
        let text: String
        var gap: String?
        var rank: String?
        var tone: NflCheatSheetMath.Tone = .nilTone
    }

    private struct Row: Identifiable {
        let team: String
        let opponent: String
        let kickoff: String?
        let cells: [String: Cell]
        var id: String { team }
    }

    private func stat(_ metric: NflCheatMetric?, _ key: String, side: String) -> Cell {
        guard let metric, let actual = metric.actual, actual.isFinite else {
            return Cell(value: nil, text: "—")
        }
        let gap = NflCheatSheetMath.gap(side: side, key: key, metric: metric)
        return Cell(value: actual, text: NflCheatSheetMath.formatActual(key, actual),
                    gap: gap?.text, rank: NflCheatSheetMath.rankLabel(side: side, key: key, metric: metric),
                    tone: gap?.tone ?? .nilTone)
    }

    private func edge(_ value: Double?, pass: Bool) -> Cell {
        guard let formatted = NflCheatSheetMath.formatTrenchEdge(pass: pass, value: value) else {
            return Cell(value: nil, text: "—")
        }
        return Cell(value: value, text: formatted.text, tone: formatted.tone)
    }

    private var activeKey: String { sortKey.isEmpty ? (columns.first ?? "Team") : sortKey }

    private var sortedRows: [Row] {
        let data: [Row]
        if family == "trenches" {
            data = trenches.filter { team.isEmpty || $0.team == team }.map { row in
                Row(team: row.team, opponent: row.opponent, kickoff: row.kickoff, cells: [
                    "Pass edge": edge(row.passEdge, pass: true),
                    "Run edge": edge(row.runEdge, pass: false),
                    "Pressure faced": stat(row.pressure, "sack_rate", side: "offense"),
                    "Yards before contact": stat(row.yardsBeforeContact, "yoe_per_target", side: "offense"),
                    "Front pressure": stat(row.frontPressure, "sack_rate", side: "defense"),
                    "Front yards": stat(row.frontYards, "yoe_per_target", side: "defense")
                ])
            }
        } else {
            let keys = columns
            data = rows.filter { $0.tableKey == tableKey && (team.isEmpty || $0.team == team) }.map { row in
                let cells = Dictionary(uniqueKeysWithValues: keys.map { ($0, stat(row.metrics[$0], $0, side: side)) })
                return Row(team: row.team, opponent: row.opponent, kickoff: row.kickoff, cells: cells)
            }
        }
        let key = activeKey
        let lowFirst = isAscending
        return data.sorted { lhs, rhs in
            if key == "Team" { return lowFirst ? lhs.team < rhs.team : lhs.team > rhs.team }
            switch (lhs.cells[key]?.value, rhs.cells[key]?.value) {
            case let (a?, b?) where a != b: return lowFirst ? a < b : a > b
            case (nil, _?): return false
            case (_?, nil): return true
            default: return lhs.team < rhs.team
            }
        }
    }

    private var isAscending: Bool {
        sortKey.isEmpty ? NflCheatSheetMath.polarity(side: side, key: activeKey) == "low" : ascending
    }

    private var teams: [String] {
        let names = family == "trenches" ? trenches.map(\.team) : rows.map(\.team)
        return Array(Set(names)).sorted()
    }

    private var showsPosition: Bool {
        (family == "rushing" && side == "defense") || (family == "receiving" && side == "defense" && alignment.isEmpty)
    }

    private var positions: [String] {
        family == "rushing" ? ["RB", "QB"] : ["WR", "TE", "RB"]
    }

    private var familyLabel: String {
        switch family {
        case "trenches": return "Trenches"
        case "passing": return "Passing"
        case "receiving": return "Receiving"
        default: return "Rushing"
        }
    }

    private var columnGuide: some View {
        VStack(alignment: .leading, spacing: 8) {
            if family == "trenches" {
                guideLine("Pass edge", "Positive means this offensive line is favored. A gap under 1 percentage point is a wash.")
                guideLine("Run edge", "Positive means this line opens more yards before contact. Under 0.15 yards is a wash.")
            } else {
                ForEach(columns, id: \.self) { key in
                    guideLine(NflCheatSheetMath.label(key), NflCheatSheetMath.helpText(key))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func guideLine(_ title: String, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
            Text(help)
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func table(_ data: [Row]) -> some View {
        let keys = columns
        return ScrollView([.horizontal, .vertical]) {
            // One scroll surface keeps the header and team column aligned during diagonal drags.
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    header("Team")
                        .frozenTeamColumn()
                    ForEach(keys, id: \.self) { key in header(key) }
                }
                .visualEffect { view, proxy in
                    view.offset(y: max(0, -proxy.frame(in: .named("cheatSheet")).minY))
                }
                .zIndex(1)
                ForEach(data) { row in
                    HStack(spacing: 0) {
                        matchup(row)
                            .frozenTeamColumn()
                        ForEach(keys, id: \.self) { key in
                            if let cell = row.cells[key] {
                                number(cell, key: key, team: row.team)
                            }
                        }
                    }
                    .overlay(alignment: .bottom) { Divider() }
                }
            }
        }
        .coordinateSpace(name: "cheatSheet")
        .scrollPosition($scroll)
    }

    private func header(_ key: String) -> some View {
        let selected = activeKey == key
        return Button {
            let next = selected ? !isAscending : key == "Team"
            ascending = next
            sortKey = key
            scroll.scrollTo(y: 0)
        } label: {
            HStack(spacing: 3) {
                Text(NflCheatSheetMath.label(key))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Image(systemName: selected ? (isAscending ? "arrow.up" : "arrow.down") : "arrow.up.arrow.down")
                    .font(.caption2)
                    .foregroundStyle(selected ? Color.accentColor : Color.appTextMuted)
            }
            .font(.caption.bold())
            .padding(.horizontal, 4)
            .frame(width: key == "Team" ? teamWidth : columnWidth, height: columnWidth * 0.46)
            .background(Color.appSurfaceMuted)
            .overlay(alignment: .bottom) {
                if selected { Rectangle().fill(Color.accentColor).frame(height: 2) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(selected ? (isAscending ? "Ascending" : "Descending") : "Unsorted")
    }

    private func matchup(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                GameCardTeamAvatar(teamName: row.team, sport: "nfl", size: 22, colors: NFLTeamColors.colorPair(for: row.team))
                Text(row.team).font(.subheadline.bold())
                Text(row.opponent.isEmpty ? "Bye" : "vs \(row.opponent)")
                    .font(.caption)
            }
            if let kickoff = NflPropBoardCopy.kickoffLabel(row.kickoff) {
                Text(kickoff)
                    .font(.caption2)
                    .foregroundStyle(Color.appTextMuted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 6)
        .frame(width: teamWidth, height: columnWidth * 0.65, alignment: .leading)
        .background(Color.appSurface)
        .accessibilityElement(children: .combine)
    }

    private func number(_ cell: Cell, key: String, team: String) -> some View {
        let ink = tone(cell.tone)
        return VStack(spacing: 1) {
            Text(cell.text).font(.subheadline.bold())
            if let gap = cell.gap {
                Text(gap).font(.caption.bold())
            }
            if let rank = cell.rank {
                Text(rank).font(.caption2).foregroundStyle(Color.appTextMuted)
            }
        }
        .foregroundStyle(cell.tone == .nilTone ? Color.appTextPrimary : ink)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(width: columnWidth, height: columnWidth * 0.65)
        .background(ink.opacity(cell.tone == .nilTone ? 0.04 : 0.09))
        .overlay(alignment: .trailing) { Divider() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(team), \(NflCheatSheetMath.label(key))")
        .accessibilityValue([
            cell.value == nil ? "No data" : cell.text,
            cell.gap.map { "\($0) versus league" },
            cell.rank
        ].compactMap { $0 }.joined(separator: ", "))
    }

    private func tone(_ tone: NflCheatSheetMath.Tone) -> Color {
        switch tone {
        case .pos: return NflCardInk.green
        case .neg: return NflCardInk.red
        case .nilTone: return Color.appTextMuted
        }
    }

    private func menu<Content: View>(_ title: String, _ value: String, @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 6) {
                Text(value)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.appTextMuted)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .liquidGlassBackground(in: Capsule(), interactive: true)
            .overlay(Capsule().stroke(Color.appBorder.opacity(0.35), lineWidth: 1))
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private func pick(_ label: String, _ value: String, _ binding: Binding<String>) -> some View {
        Button(label) { binding.wrappedValue = value }
    }
}

private extension View {
    func frozenTeamColumn() -> some View {
        overlay(alignment: .trailing) { Divider() }
            .visualEffect { view, proxy in
                view.offset(x: max(0, -proxy.frame(in: .named("cheatSheet")).minX))
            }
            .zIndex(1)
    }
}
