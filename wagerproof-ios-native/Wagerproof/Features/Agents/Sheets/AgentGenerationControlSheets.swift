import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofStores

// AgentProfileAction opens these sheets. AgentDetailView owns generation,
// entitlement checks, scheduling, and system notification permissions.

// MARK: - Regenerate

struct RegenSheetBullet: Identifiable {
    let id = UUID()
    let icon: String
    let text: String
}

struct RegenerateBottomSheet: View {
    @Environment(\.dismiss) private var dismiss

    let remaining: Int
    let maxDaily: Int
    var accent: Color
    var navTitle: String = "Regenerate"
    var headerIcon: String = "arrow.clockwise"
    var headerTitle: String = "Regenerate today's picks"
    var headerSubtitle: String = "Check today’s games again with the latest lines."
    var quotaLabel: String = "Runs left today"
    var swipeTitle: String = "Swipe to request picks"
    var lockedTitle: String = "Daily limit reached"
    /// nil = the daily "how it works" bullets.
    var bullets: [RegenSheetBullet]? = nil
    /// false → the swipe pill is a static locked capsule (limit reached / no Pro).
    let canRegenerate: Bool
    /// Fired at the top of the swipe commit; the host dismisses + kicks the run.
    let onRequest: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    quotaCard
                    logicCard
                }
                .padding(20)
            }
            .safeAreaInset(edge: .bottom) {
                SwipeToGeneratePill(
                    title: canRegenerate ? swipeTitle : lockedTitle,
                    accent: accent,
                    isEnabled: canRegenerate,
                    onCommit: onRequest
                )
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .background(Color.appSurface)
            }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.tint(Color.appTextPrimary)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.appSurface)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: headerIcon)
                .font(.title3.weight(.medium))
                .frame(width: 46, height: 46)
                .background(.white.opacity(0.07), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(headerTitle).font(.title3.weight(.semibold))
                Text(headerSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(Color.appTextSecondary)
            }
        }
        .foregroundStyle(Color.appTextPrimary)
    }

    private var quotaCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(quotaLabel)
                    .foregroundStyle(Color.appTextSecondary)
                Spacer()
                Text("\(remaining) of \(maxDaily)")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(Color.appTextPrimary)
            }
            .font(.subheadline)
            HStack(spacing: 7) {
                ForEach(0..<maxDaily, id: \.self) { i in
                    Capsule()
                        .fill(i < remaining ? Color.appTextPrimary : Color.appTextPrimary.opacity(0.12))
                        .frame(height: 6)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(18)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }

    private var defaultBullets: [RegenSheetBullet] {
        [
            RegenSheetBullet(icon: "gauge.with.dots.needle.67percent",
                             text: "Each agent has \(maxDaily) runs per day."),
            RegenSheetBullet(icon: "square.stack",
                             text: "New picks appear alongside earlier tickets. You can delete tickets at any time."),
            RegenSheetBullet(icon: "bolt",
                             text: "Automatic checks don’t use your manual allowance."),
            RegenSheetBullet(icon: "clock",
                             text: "Your allowance resets at midnight Eastern.")
        ]
    }

    private var logicCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("How it works")
                .font(.headline)
                .foregroundStyle(Color.appTextPrimary)
                .accessibilityAddTraits(.isHeader)
            ForEach(bullets ?? defaultBullets) { bullet in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: bullet.icon)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    Text(bullet.text).fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline)
                .foregroundStyle(Color.appTextSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - AutoPilot sheet

/// Autopilot control surface: toggle daily auto-generation, set its preferred
/// time, and review the agent's recent runs. Persists via the two async closures
/// the host wires to `AgentDetailStore`.
struct AutoPilotBottomSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Environment(\.dynamicTypeSize) private var typeSize

    let agentName: String
    var accent: Color
    /// Pro/admin gate — non-entitled users can view but not enable autopilot.
    let canUseAutopilot: Bool
    let remaining: Int?
    let maxDaily: Int
    let recentRuns: [AgentRunSummaryRow]
    /// Pausing is separate from the schedule. A paused agent keeps its time but skips runs.
    let isPaused: Bool
    /// App-level push permission (there's no per-agent flag) — drives the
    /// notifications row so the user can make sure autopilot alerts reach them.
    let notificationsEnabled: Bool
    /// Persist the on/off flag → returns success so we can revert on failure.
    let onSetAuto: (Bool) async -> Bool
    /// Persist the schedule (time, IANA timezone) → returns success.
    let onSaveTime: (String, String) async -> Bool
    /// Request/enable push notifications (host owns the permission flow).
    let onEnableNotifications: () async -> Void

    @State private var autoOn: Bool
    @State private var time: String
    @State private var timezone: String
    @State private var showTimePicker = false
    @State private var busy = false
    @State private var notifBusy = false
    @State private var errorText: String?

    init(
        agentName: String,
        accent: Color,
        canUseAutopilot: Bool,
        remaining: Int?,
        maxDaily: Int,
        initialAutoOn: Bool,
        initialTime: String,
        initialTimezone: String,
        notificationsEnabled: Bool,
        recentRuns: [AgentRunSummaryRow],
        isPaused: Bool = false,
        onSetAuto: @escaping (Bool) async -> Bool,
        onSaveTime: @escaping (String, String) async -> Bool,
        onEnableNotifications: @escaping () async -> Void
    ) {
        self.agentName = agentName
        self.accent = accent
        self.canUseAutopilot = canUseAutopilot
        self.remaining = remaining
        self.maxDaily = maxDaily
        self.notificationsEnabled = notificationsEnabled
        self.recentRuns = recentRuns
        self.isPaused = isPaused
        self.onSetAuto = onSetAuto
        self.onSaveTime = onSaveTime
        self.onEnableNotifications = onEnableNotifications
        _autoOn = State(initialValue: initialAutoOn)
        _time = State(initialValue: initialTime)
        _timezone = State(initialValue: initialTimezone)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    VStack(alignment: .leading, spacing: 0) {
                        toggleCard
                        if autoOn {
                            Divider()
                            scheduleCard
                        }
                        Divider()
                        notificationsCard
                    }
                    .padding(.horizontal, 16)
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 20))
                    runsSection
                }
                .padding(20)
            }
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle("Autopilot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.tint(Color.appTextPrimary)
                }
            }
            .sheet(isPresented: $showTimePicker) {
                TimePickerModal(isPresented: $showTimePicker, time: $time, timezone: $timezone)
            }
            // Persist the schedule whenever the picker commits new values.
            .onChange(of: [time, timezone]) { _, _ in persistTime() }
            .alert("Couldn't update", isPresented: Binding(
                get: { errorText != nil }, set: { if !$0 { errorText = nil } }
            ), presenting: errorText) { _ in
                Button("OK", role: .cancel) { errorText = nil }
            } message: { Text($0) }
        }
        .presentationDetents([.large])
        .presentationBackground(Color.appSurface)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(agentName)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.appTextPrimary)
            Text(isPaused ? "This agent is paused. Resume it to allow automatic checks."
                 : autoOn ? "Your agent checks when you open the app. If you haven’t opened it by the time below, it checks in the background and can notify you when it finds picks."
                 : "Your agent checks when you open the app. Add a backup time for days you open it later.")
                .font(.subheadline)
                .foregroundStyle(Color.appTextSecondary)
        }
    }

    private var toggleCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { autoOn }, set: { setAuto($0) })) {
                Label("Use a backup time", systemImage: "bolt")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.appTextPrimary)
            }
            .tint(Color.appPrimary)
            .disabled(busy || !canUseAutopilot)

            if autoOn && !isPaused {
                Text("Background checks pause after five days away and resume when you open the app.")
                    .font(.footnote).foregroundStyle(Color.appTextSecondary)
            }

            if !canUseAutopilot {
                Label("Upgrade to Pro to enable autopilot.", systemImage: "lock")
                    .font(.subheadline)
                    .foregroundStyle(Color.appTextSecondary)
            }
        }
        .padding(.vertical, 15)
    }

    private var rowLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    private var scheduleCard: some View {
        Button {
            showTimePicker = true
        } label: {
            rowLayout {
                Label("Backup time", systemImage: "clock")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text("\(AgentTimezoneOption.displayTime(time)) \(AgentTimezoneOption.abbr(for: timezone))")
                        .font(.subheadline)
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.medium))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Color.appTextSecondary)
            }
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Your agent checks around this time if it hasn’t already checked today.")
    }

    private var notificationsCard: some View {
        rowLayout {
            Label("Notifications", systemImage: notificationsEnabled ? "bell" : "bell.slash")
                .font(.body.weight(.medium))
                .foregroundStyle(Color.appTextPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if notificationsEnabled {
                Text("On")
                    .font(.subheadline)
                    .foregroundStyle(Color.appTextSecondary)
                    .accessibilityLabel("Notifications on")
            } else {
                Button {
                    notifBusy = true
                    Task {
                        await onEnableNotifications()
                        notifBusy = false
                    }
                } label: {
                    Group {
                        if notifBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Turn on")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.appTextPrimary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(.white.opacity(0.1), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(notifBusy)
                .accessibilityLabel("Turn on notifications")
                .accessibilityHint("Get an alert when new picks are ready.")
            }
        }
        .padding(.vertical, notificationsEnabled ? 16 : 8)
    }

    private var runsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            rowLayout {
                Text("Recent runs")
                    .font(.headline)
                    .foregroundStyle(Color.appTextPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let remaining {
                    Text("\(remaining) of \(maxDaily) manual runs left today")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.appTextSecondary)
                }
            }
            if recentRuns.isEmpty {
                Text("Your first check will appear here.")
                    .font(.subheadline)
                    .foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 8)
            } else {
                ForEach(recentRuns) { run in
                    runRow(run)
                }
            }
        }
    }

    private func runRow(_ run: AgentRunSummaryRow) -> some View {
        HStack(spacing: 14) {
            Image(systemName: run.pickCount > 0 ? "doc.text" : "moon")
                .font(.body)
                .foregroundStyle(Color.appTextSecondary)
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.055), in: Circle())
                .accessibilityHidden(true)
            rowLayout {
                VStack(alignment: .leading, spacing: 3) {
                    Text(run.displayDate + (run.isToday ? " · Today" : ""))
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.appTextPrimary)
                    Text(run.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(run.pickCount > 0 ? "\(run.pickCount) pick\(run.pickCount == 1 ? "" : "s")" : "Passed")
                    .font(.subheadline)
                    .foregroundStyle(run.pickCount > 0 ? Color.appTextPrimary : Color.appTextSecondary)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Actions

    private func setAuto(_ value: Bool) {
        if value && !canUseAutopilot {
            errorText = "Upgrade to Pro to enable autopilot."
            return
        }
        autoOn = value  // optimistic
        busy = true
        Task {
            let ok = await onSetAuto(value)
            busy = false
            if !ok {
                autoOn = !value  // revert
                errorText = "Failed to update autopilot. Try again."
            }
        }
    }

    private func persistTime() {
        Task {
            let ok = await onSaveTime(time, timezone)
            if !ok { errorText = "Failed to save the autopilot time." }
        }
    }
}

// MARK: - Recent run row model

/// One row in the AutoPilot sheet's "Recent runs" list. Derived client-side from
/// the agent's picks (grouped by game date) + today's run summary — there's no
/// dedicated runs endpoint, so a date that produced picks == a run, and a 0-pick
/// today's-run summary surfaces as a "Passed" row.
struct AgentRunSummaryRow: Identifiable {
    let id: String
    /// "yyyy-MM-dd" game/slate date.
    let date: String
    let pickCount: Int
    let wins: Int
    let losses: Int
    let pushes: Int
    let pending: Int
    /// Slate note for a run that produced no picks (else nil).
    let note: String?
    let isToday: Bool

    /// "Jul 1" style date label.
    var displayDate: String {
        let parts = date.split(separator: "-")
        guard parts.count == 3, let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m) else { return date }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return "\(months[m - 1]) \(d)"
    }

    /// Record / status subtitle under the date.
    var subtitle: String {
        if pickCount == 0 { return note ?? "No picks" }
        if pending == pickCount { return "Awaiting results" }
        var parts: [String] = []
        if wins + losses + pushes > 0 {
            parts.append("\(wins)-\(losses)\(pushes > 0 ? "-\(pushes)" : "")")
        }
        if pending > 0 { parts.append("\(pending) pending") }
        return parts.isEmpty ? "Awaiting results" : parts.joined(separator: " · ")
    }

    /// Group picks by slate date into run rows (newest first), appending today's
    /// "passed" run when it produced nothing.
    static func derive(
        picks: [AgentPick],
        todaysRun: AgentGenerationRunSummary?,
        todayStr: String,
        limit: Int = 14
    ) -> [AgentRunSummaryRow] {
        var byDate: [String: [AgentPick]] = [:]
        for p in picks {
            // A football ticket for Sunday can come from Wednesday's check.
            // The schedule sheet shows the day it was published.
            let day = HomeFeedFormat.instant(p.createdAt).map(HomeFeedFormat.dateKey) ?? p.gameDate
            if !day.isEmpty { byDate[day, default: []].append(p) }
        }
        var rows: [AgentRunSummaryRow] = byDate.map { date, ps in
            AgentRunSummaryRow(
                id: date,
                date: date,
                pickCount: ps.count,
                wins: ps.filter { $0.result == .won }.count,
                losses: ps.filter { $0.result == .lost }.count,
                pushes: ps.filter { $0.result == .push }.count,
                pending: ps.filter { $0.result == .pending }.count,
                note: nil,
                isToday: date == todayStr
            )
        }
        // Surface a no-pick today's run (agent ran and passed) so autopilot
        // "nothing today" outcomes are visible, not silently missing.
        if let run = todaysRun, run.picksGenerated == 0,
           !rows.contains(where: { $0.date == todayStr }) {
            let note: String = run.noGames
                ? "No games in preferred sports"
                : (run.weakSlate ? "Slate too weak — passed"
                                 : (run.slateNote ?? "Passed on the slate"))
            rows.append(AgentRunSummaryRow(
                id: todayStr, date: todayStr, pickCount: 0,
                wins: 0, losses: 0, pushes: 0, pending: 0,
                note: note, isToday: true
            ))
        }
        return Array(rows.sorted { $0.date > $1.date }.prefix(limit))
    }

    static func todayString() -> String { HomeFeedFormat.dateKey(Date()) }
}
