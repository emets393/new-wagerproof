import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// Every recorded check, published ticket and grade, grouped by local day.
///
/// Owners get the run ledger (`activityRuns`), which includes passes and failed
/// checks. Everyone else gets only what the authorized snapshot and pick history
/// already carry. Settings changes have no stored event, so none appear here.
struct AgentTimeline: View {
    let store: AgentDetailStore
    let agent: Agent
    let owner: Bool
    let generating: Bool
    /// Changes on pull to refresh.
    let refreshCount: Int

    @State private var dayCount = 7
    @State private var retries = 0

    /// The ledger only answers the owner, and only with server-side access.
    private var canLoadRuns: Bool { owner && store.serverCanViewAgentPicks }

    var body: some View {
        let picksReady = store.performanceLoadState == .loaded || !store.performancePicks.isEmpty
        let runsPending = canLoadRuns && store.activityRuns.isEmpty
            && (store.activityLoadState == .idle || store.activityLoadState == .loading)
        Group {
            if !picksReady, case .failed = store.performanceLoadState {
                Text("Couldn’t load activity. Pull down to retry.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
            } else if !picksReady || runsPending {
                ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            } else {
                timeline
            }
        }
        // Restarts when a run begins or ends, so its row is current.
        .task(id: "\(dayCount)-\(retries)-\(refreshCount)-\(generating)-\(canLoadRuns)") { await loadRuns() }
    }

    /// Load pages until they cover the visible days. Days beyond the oldest
    /// loaded run stay hidden, because they would wrongly look quiet.
    private func loadRuns() async {
        guard canLoadRuns else { return }
        await store.loadActivity()
        let start = AgentDay.local.key(daysAgo: dayCount - 1)
        while !Task.isCancelled, store.activityLoadState == .loaded, store.hasMoreActivity,
              let oldest = oldestRunDay, oldest >= start {
            let count = store.activityRuns.count
            await store.loadActivity(older: true)
            if store.activityRuns.count == count { break }
        }
    }

    private var oldestRunDay: String? {
        store.activityRuns.compactMap { AgentDay.instant($0.startedAt) }.min().map(AgentDay.local.key)
    }

    private var timeline: some View {
        let events = Dictionary(grouping: AgentActivityEvent.build(store: store, agent: agent, owner: owner)) {
            AgentDay.local.key($0.date)
        }
        // Nothing happened before the agent existed.
        let first = min(events.keys.min() ?? AgentDay.local.today,
                        AgentDay.instant(agent.createdAt).map(AgentDay.local.key) ?? AgentDay.local.today)
        let partial = canLoadRuns && store.hasMoreActivity ? oldestRunDay : nil
        let days = (0..<dayCount).map { AgentDay.local.key(daysAgo: $0) }
            .filter { day in day >= first && day > (partial ?? "") }
        let runsFailed: Bool = if canLoadRuns, case .failed = store.activityLoadState { true } else { false }
        let loading = canLoadRuns && store.activityLoadState == .loading
        let hasOlder = partial != nil || AgentDay.local.key(daysAgo: dayCount - 1) > first

        return LazyVStack(alignment: .leading, spacing: 0) {
            if runsFailed {
                HStack {
                    Text("Couldn’t load checks").foregroundStyle(Color.appTextSecondary)
                    Spacer()
                    Button("Try again") { retries += 1 }.fontWeight(.semibold).frame(minHeight: 44)
                }
                .font(.subheadline)
                .buttonStyle(.plain)
            }
            ForEach(days, id: \.self) { day in
                daySection(day, events: events[day] ?? [], runsKnown: canLoadRuns && !runsFailed)
            }
            if hasOlder {
                Button { dayCount += 7 } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                        Text(loading ? "Loading activity…" : "Load earlier activity").fontWeight(.medium)
                        Spacer()
                        if loading { ProgressView() }
                    }
                    .font(.subheadline)
                    .frame(minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(loading)
                .overlay(alignment: .top) { Divider() }
                .padding(.top, 14)
            }
        }
    }

    private func daySection(_ day: String, events: [AgentActivityEvent], runsKnown: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(AgentDay.local.label(day)).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if day >= AgentDay.local.key(daysAgo: 1) {
                    Text(AgentDay.local.short(day)).font(.caption).foregroundStyle(Color.appTextSecondary)
                }
            }
            .padding(.top, 18).padding(.bottom, 4)
            if events.isEmpty {
                // Without the ledger, silence is not proof that nothing ran.
                Text(runsKnown ? "No activity" : "No picks or results")
                    .font(.footnote).foregroundStyle(Color.appTextSecondary).padding(.vertical, 8)
            } else {
                ForEach(events) { event in
                    AgentActivityRow(event: event, last: event.id == events.last?.id)
                }
            }
        }
    }
}

/// One timeline row. Built only from stored timestamps.
struct AgentActivityEvent: Identifiable {
    enum Tone { case positive, active, neutral, problem }

    let id: String
    let date: Date
    let title: String
    var detail: String? = nil
    let icon: String
    let tone: Tone

    /// A run from the ledger, or the snapshot's latest run when the ledger is not available.
    private struct Check {
        let id: String
        let start: Date
        let end: Date?
        let status: String
        let manual: Bool?
        var appOpen = false
        let weekly: Bool
        let picks: Int?
        let note: String?
    }

    /// Newest first.
    @MainActor
    static func build(store: AgentDetailStore, agent: Agent, owner: Bool) -> [AgentActivityEvent] {
        let items = AgentTally.items(in: store)
        var events: [AgentActivityEvent] = []
        var claimed = Set<String>()
        let created = items.compactMap { item in AgentDay.instant(item.createdAt).map { (item: item, date: $0) } }

        for check in checks(store: store, owner: owner).sorted(by: { $0.start < $1.start }) {
            // Tickets are written during the run, so their timestamps name the run.
            let end = check.end ?? check.start
            let published = check.status == "succeeded" ? created.filter { entry in
                let weekly: Bool = if case .parlay(let ticket) = entry.item { ticket.isWeekly } else { false }
                return weekly == check.weekly && !claimed.contains(entry.item.id)
                    && entry.date >= check.start.addingTimeInterval(-5) && entry.date <= end.addingTimeInterval(120)
            }.map(\.item) : []
            claimed.formUnion(published.map(\.id))
            events += rows(for: check, published: published, owner: owner)
        }

        // Tickets with no loaded run still happened. Show when they were posted.
        let unclaimed = created.filter { !claimed.contains($0.item.id) }
        for group in clusters(unclaimed, gap: 10 * 60) {
            guard let last = group.last else { continue }
            let batch = group.map(\.item)
            events.append(.init(id: "posted-\(batch[0].id)", date: last.date, title: "\(count(batch)) published",
                                detail: markets(batch), icon: "checkmark", tone: .positive))
        }

        // Grades arrive in batches, one timestamp per ticket.
        let graded = items.compactMap { item -> (item: AgentBetItem, date: Date)? in
            guard item.result != .pending else { return nil }
            let raw = switch item {
            case .pick(let pick): pick.gradedAt
            case .parlay(let ticket): ticket.gradedAt
            }
            return AgentDay.instant(raw).map { (item, $0) }
        }
        for group in clusters(graded, gap: 60 * 60) {
            guard let last = group.last else { continue }
            let batch = group.map(\.item)
            let tally = AgentTally(batch)
            let results = [plural(tally.wins, "win"), plural(tally.losses, "loss", "losses"),
                           plural(tally.pushes, "push", "pushes")].compactMap { $0 }.joined(separator: ", ")
            events.append(.init(id: "graded-\(batch[0].id)", date: last.date, title: "\(count(batch)) graded",
                                detail: "\(results) · \(AgentTally.units(tally.net))", icon: "checkmark",
                                tone: .positive))
        }

        if let date = AgentDay.instant(agent.createdAt) {
            events.append(.init(id: "created", date: date, title: "Agent created",
                                detail: agent.preferredSports.map(\.label).joined(separator: ", "),
                                icon: "plus", tone: .neutral))
        }
        // Building order breaks ties: a run's result sits above its start.
        return events.enumerated().sorted {
            $0.element.date == $1.element.date ? $0.offset > $1.offset : $0.element.date > $1.element.date
        }.map(\.element)
    }

    @MainActor
    private static func checks(store: AgentDetailStore, owner: Bool) -> [Check] {
        var all = owner ? store.activityRuns.compactMap { run -> Check? in
            guard let start = AgentDay.instant(run.startedAt) else { return nil }
            return Check(id: run.id, start: start, end: AgentDay.instant(run.finishedAt),
                         status: run.status.lowercased(), manual: run.generationType.lowercased() == "manual",
                         appOpen: run.startedOnAppOpen, weekly: run.isWeekly, picks: run.picksGenerated, note: run.note)
        } : []
        if let run = store.todaysGenerationRun, !all.contains(where: { $0.id == run.id }),
           let start = AgentDay.instant(run.createdAt ?? run.completedAt) {
            let note = run.noGames ? "No games to analyze."
                : run.weakSlate ? "The slate was too weak to pick from." : run.slateNote
            all.append(Check(id: run.id, start: start, end: AgentDay.instant(run.completedAt), status: "succeeded",
                             manual: run.generationType.map { $0.lowercased() == "manual" },
                             weekly: run.runScope == "weekly", picks: run.picksGenerated, note: note))
        }
        return all
    }

    private static func rows(for check: Check, published: [AgentBetItem], owner: Bool) -> [AgentActivityEvent] {
        let waiting = ["queued", "leased", "processing", "failed_retryable"].contains(check.status)
        // The server drops a live run after 12 minutes. Older ones are not still going.
        let live = waiting && Date().timeIntervalSince(check.start) < 12 * 60
        var rows: [AgentActivityEvent] = []

        // Followers see outcomes. Who asked, and when, is for the owner.
        if owner {
            let kind = check.appOpen ? "App-open check" : check.weekly ? "Weekly parlay check" : check.manual == nil ? "Check"
                : check.manual == true ? "Manual check" : "Automatic check"
            let detail = live ? (check.status == "queued" ? "Waiting to start" : check.status == "failed_retryable" ? "Trying again" : "In progress")
                : waiting && check.status != "failed_retryable" ? "No result was recorded." : nil
            rows.append(.init(id: "run-\(check.id)-start", date: check.start, title: "\(kind) started", detail: detail,
                              icon: check.manual == true ? "arrow.clockwise" : "bolt.fill", tone: .active))
        }

        let end = check.end ?? check.start
        let id = "run-\(check.id)-end"
        switch check.status {
        case "succeeded":
            let parlays = published.filter { if case .parlay = $0 { true } else { false } }.count
            let straight = published.count - parlays
            // The ledger's count survives a later delete. It may already include
            // the parlays, so do not add those twice.
            let recorded = check.picks ?? straight
            let picks = recorded == straight + parlays ? straight : recorded
            if check.weekly, max(recorded, parlays) > 0 {
                rows.append(.init(id: id, date: end, title: "Weekly parlay published", icon: "checkmark", tone: .positive))
            } else if picks > 0 || parlays > 0 {
                let title = [plural(picks, "pick"), plural(parlays, "parlay")].compactMap { $0 }.joined(separator: ", ")
                // A replaced or removed ticket can leave a partial breakdown.
                // Keep the original run total without implying every market is known.
                let breakdown = picks == straight ? markets(published) : nil
                rows.append(.init(id: id, date: end, title: "\(title) published", detail: breakdown,
                                  icon: "checkmark", tone: .positive))
            } else {
                rows.append(.init(id: id, date: end, title: check.weekly ? "No weekly parlay" : "No new picks",
                                  detail: check.note ?? "The agent passed on these games.", icon: "minus", tone: .neutral))
            }
        case "canceled":
            rows.append(.init(id: id, date: end, title: "Check canceled", icon: "xmark", tone: .neutral))
        case "failed_terminal", "failed_retryable":
            if !live {
                rows.append(.init(id: id, date: end, title: "Check didn’t finish", detail: "The run stopped before it completed.",
                                  icon: "exclamationmark", tone: .problem))
            }
        default: break
        }
        return rows
    }

    /// Consecutive entries on one day, split where the gap is longer than `gap`.
    private static func clusters(_ entries: [(item: AgentBetItem, date: Date)],
                                 gap: TimeInterval) -> [[(item: AgentBetItem, date: Date)]] {
        var groups: [[(item: AgentBetItem, date: Date)]] = []
        for entry in entries.sorted(by: { ($0.date, $0.item.id) < ($1.date, $1.item.id) }) {
            if let last = groups.last?.last, entry.date.timeIntervalSince(last.date) <= gap,
               AgentDay.local.key(last.date) == AgentDay.local.key(entry.date) {
                groups[groups.count - 1].append(entry)
            } else {
                groups.append([entry])
            }
        }
        return groups
    }

    /// "2 picks", "1 parlay", or both.
    private static func count(_ items: [AgentBetItem]) -> String {
        let parlays = items.filter { if case .parlay = $0 { true } else { false } }.count
        return [plural(items.count - parlays, "pick"), plural(parlays, "parlay")]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// "1 spread, 2 totals". Nil when no straight picks are loaded.
    private static func markets(_ items: [AgentBetItem]) -> String? {
        let groups = Dictionary(grouping: items, by: { AgentMarket($0) }).mapValues(\.count)
        let parts = AgentMarket.allCases.compactMap { market -> String? in
            let n = groups[market] ?? 0
            switch market {
            case .spread: return plural(n, "spread")
            case .moneyline: return plural(n, "moneyline")
            case .total: return plural(n, "total")
            case .teamTotal: return plural(n, "team total")
            case .prop: return plural(n, "player prop")
            case .other: return plural(n, "other pick")
            case .parlay: return nil
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String? {
        n <= 0 ? nil : "\(n) \(n == 1 ? one : many ?? one + "s")"
    }
}

private struct AgentActivityRow: View {
    let event: AgentActivityEvent
    let last: Bool

    private var tint: Color {
        switch event.tone {
        case .positive: .appWin
        case .active: .appAccentBlue
        case .neutral: .appTextSecondary
        case .problem: .appLoss
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: event.icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 31, height: 31)
                .background(tint.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(event.title).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text(event.date.formatted(date: .omitted, time: .shortened))
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.appTextSecondary)
                }
                if let detail = event.detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, event.detail == nil ? 7 : 0)
        }
        .padding(.vertical, 10)
        .background(alignment: .topLeading) {
            if !last {
                Rectangle().fill(Color.appBorder).frame(width: 1)
                    .padding(.top, 45).padding(.leading, 15).padding(.bottom, -6)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
