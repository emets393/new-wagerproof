import SwiftUI
import WagerproofDesign
import WagerproofServices
import WagerproofStores
import WagerproofModels
import RevenueCat
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Secret/Developer settings — port of `wagerproof-mobile/app/(modals)/secret-settings.tsx`.
///
/// Reached from the Developer row in `SettingsView` after Admin Mode is on,
/// or via the 2-tap shortcut on the App Version row. Surfaces dev-only
/// toggles + diagnostics:
///   - Simulate Freemium (uses the session preview when available)
///   - Admin Mode toggle (only shown when `adminMode.canEnableAdminMode`)
///   - Live NFL / CFB weekly storylines (read-only; generation stays on the cron)
///   - WagerBot Voice (incubating — moved here from the public Settings page)
///   - Push diagnostics / register & test
///   - RevenueCat sync / fetch offerings / present paywall
///   - Reset onboarding
struct SecretSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    @Environment(RevenueCatStore.self) private var revenueCat
    @Environment(AdminModeStore.self) private var adminMode
    @Environment(OnboardingStore.self) private var onboarding
    @Environment(RootRouter.self) private var router
    #if DEBUG
    @Environment(DebugDataModeStore.self) private var debugDataMode
    #endif
    @Environment(ProAccessStore.self) private var proAccess
    @State private var diagnosticsMessage: DiagMessage?
    @State private var isPaywallPresented = false
    @State private var isCustomPaywallPresented = false
    @State private var isTieredPaywallPresented = false
    @State private var isTieredPurchaseTestPresented = false
    @State private var isVoicePresented = false
    @State private var showRelease = false
    @State private var isWeatherPreviewPresented = false
    @State private var isUpdatePromptPreviewPresented = false
    #if DEBUG
    @State private var isGenerationPreviewPresented = false
    @AppStorage("tieredOnboardingPreview") private var tieredOnboardingPreview = false
    #endif

    /// Persisted WagerBot Voice personality — read here only so the voice
    /// row subtitle reflects the user's current mode. Owned/written by
    /// `WagerBotVoiceView` (same `@AppStorage` key).
    @AppStorage("wagerbot.personality") private var voicePersonality: String = "friendly"
    // V3 agentic generation opt-in (new-client only). Local store reads/writes
    // UserDefaults; AgentDetailStore.generatePicks() reads the same keys.
    @State private var v3Settings = AgentV3SettingsStore()
    // Agents "Platform Statistics" screen — win-rate distribution across all
    // agents. Lives here (hidden) rather than a public tab. Store fetches once
    // when the cover opens.
    @State private var isAgentStatsPresented = false
    @State private var platformStatsStore = PlatformStatsStore()
    @State private var nflStorylinePayload: FootballRegressionPayload?
    @State private var cfbStorylinePayload: FootballRegressionPayload?
    @State private var storylinesLoading = false
    @State private var storylinesLoaded = false

    private struct DiagMessage: Identifiable {
        let id = UUID()
        let title: String
        let body: String
        /// When true, tapping OK on the alert also dismisses the SecretSettings
        /// sheet. Used after Reset Onboarding so the user immediately lands
        /// back on the (now-active) onboarding wizard instead of seeing the
        /// SecretSettings sheet still pinned over a defunct MainTabView.
        var dismissOnAck: Bool = false
    }

    var body: some View {
        NavigationStack {
            Form {
                if ProAccessStore.previewAvailable { entitlementPreviewSection }
                Section("Release tour") {
                    Button("Replay What’s New") { showRelease = true }
                        .accessibilityIdentifier("developer.whatsNew")
                }
                if adminMode.isAdmin { storiesSection }
                testingTogglesSection
                storylinesSection
                uiPreviewsSection
                analyticsSection
                agentV3Section
                diagnosticsSection
                if case let .authenticated(userId) = auth.phase {
                    Section("Info") {
                        labelRow("User ID", value: userId.uuidString)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.appSurface.ignoresSafeArea())
            .navigationTitle("Developer")
            .navigationBarTitleDisplayMode(.large)
            .refreshable { await loadStorylines() }
            .task { await loadStorylines() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                    }
                    .tint(Color.appTextPrimary)
                    .accessibilityLabel("Back")
                }
            }
            .alert(item: $diagnosticsMessage) { msg in
                Alert(
                    title: Text(msg.title),
                    message: Text(msg.body),
                    dismissButton: .default(Text("OK")) {
                        if msg.dismissOnAck { dismiss() }
                    }
                )
            }
            .sheet(isPresented: $showRelease) {
                WhatsNewView { showRelease = false }
            }
            .sheet(isPresented: $isPaywallPresented) {
                RevenueCatPaywallView(placementId: RevenueCatService.Placement.genericFeature)
            }
            // Dev shortcut for the custom post-onboarding paywall — no need
            // to reset onboarding + fist-bump through the whole flow.
            // fullScreenCover doesn't propagate @Observable environments
            // automatically (same re-injection RootView does).
            .fullScreenCover(isPresented: $isCustomPaywallPresented) {
                PostOnboardingPaywall(onUserDismissed: {
                    isCustomPaywallPresented = false
                }, isDebugPreview: true)
                .environment(auth)
                .environment(onboarding)
                .environment(revenueCat)
                .environment(proAccess)
            }
            .fullScreenCover(isPresented: $isTieredPaywallPresented) {
                TieredPaywallView(preview: true, onRequestClose: { isTieredPaywallPresented = false })
                    .environment(auth)
                    .environment(revenueCat)
                    .environment(proAccess)
            }
            .fullScreenCover(isPresented: $isTieredPurchaseTestPresented) {
                TieredPurchaseTestView()
                    .environment(auth)
                    .environment(revenueCat)
                    .environment(proAccess)
            }
            .fullScreenCover(isPresented: $isVoicePresented) {
                WagerBotVoiceView()
            }
            .overlay {
                if isUpdatePromptPreviewPresented {
                    // Sample data: the real card reads the App Store's own notes.
                    AppUpdatePromptView(update: AppUpdate(
                        version: "9.9.9",
                        currentVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
                        releaseNotes: "Edge alerts you can open like a present\nFaster game cards\nBug fixes",
                        storeURL: URL(string: "https://apps.apple.com")!
                    )) { isUpdatePromptPreviewPresented = false }
                }
            }
            .fullScreenCover(isPresented: $isWeatherPreviewPresented) {
                WeatherPrecipitationPreviewView()
            }
            #if DEBUG
            .fullScreenCover(isPresented: $isGenerationPreviewPresented) {
                GenerationPreviewView()
            }
            #endif
            .fullScreenCover(isPresented: $isAgentStatsPresented) {
                NavigationStack {
                    AgentStatsView(store: platformStatsStore)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    isAgentStatsPresented = false
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 17, weight: .semibold))
                                }
                                .tint(Color.appTextPrimary)
                                .accessibilityLabel("Back")
                            }
                        }
                }
            }
        }
    }

    /// Platform analytics — hidden win-rate distribution screen for all agents.
    @ViewBuilder
    private var analyticsSection: some View {
        Section {
            Button {
                isAgentStatsPresented = true
            } label: {
                row(
                    icon: "chart.bar.xaxis",
                    iconColor: Color(hex: 0x2A86FF),
                    iconBackground: Color(hex: 0xEDF5FF),
                    title: "Agents Platform Stats",
                    subtitle: "Win-rate distribution across all agents"
                )
            }
            .buttonStyle(.plain)
        } header: {
            Text("Platform Analytics")
        }
    }

    // MARK: - Sections

    /// Standalone UI harnesses so animations can be reviewed without the
    /// live game / network path that will eventually drive them.
    @ViewBuilder
    private var uiPreviewsSection: some View {
        Section {
            Button {
                isUpdatePromptPreviewPresented = true
            } label: {
                row(
                    icon: "arrow.down.circle.fill",
                    iconColor: Color(hex: 0x22C55E),
                    iconBackground: Color(hex: 0xE9F8F0),
                    title: "Update Pop-up Preview",
                    subtitle: "See the new-version card with sample notes"
                )
            }
            .buttonStyle(.plain)
            Button {
                isWeatherPreviewPresented = true
            } label: {
                row(
                    icon: "cloud.rain.fill",
                    iconColor: Color(hex: 0x38BDF8),
                    iconBackground: Color(hex: 0xE0F2FE),
                    title: "Weather Overlay Preview",
                    subtitle: "Toggle full-screen rain and snow on a detail backdrop"
                )
            }
            .buttonStyle(.plain)
            #if DEBUG
            Button {
                isGenerationPreviewPresented = true
            } label: {
                row(
                    icon: "rectangle.stack.badge.play.fill",
                    iconColor: Color(hex: 0x8B5CF6),
                    iconBackground: Color(hex: 0xF3EEFF),
                    title: "Generation Card Preview",
                    subtitle: "Watch the pick-generation animation without a run"
                )
            }
            .buttonStyle(.plain)
            #endif
        } header: {
            Text("UI Previews")
        }
    }

    @ViewBuilder
    private var entitlementPreviewSection: some View {
        Section {
            Toggle("Simulate Freemium", isOn: Binding(
                get: { proAccess.previewMode == .legacyFree || proAccess.previewMode == .newFree || revenueCat.forceFreemiumMode },
                set: { proAccess.previewMode = $0 ? .legacyFree : .actual }
            ))
            .tint(Color.appPrimary)
            .accessibilityIdentifier("developer.simulateFreemium")
            Toggle("Preview subscription access", isOn: Binding(
                get: { proAccess.isPreviewing },
                set: { proAccess.previewMode = $0 ? .standard : .actual }
            )).tint(Color.appPrimary)
                .accessibilityIdentifier("entitlementPreview.enabled")
            if proAccess.isPreviewing {
                ForEach(EntitlementPreview.allCases.filter { $0 != .actual }) { mode in
                    Button {
                        proAccess.previewMode = mode
                    } label: {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(mode.title).font(AppFont.bodyEmphasized).foregroundStyle(Color.appTextPrimary)
                                Text(mode.detail).font(AppFont.caption).foregroundStyle(Color.appTextSecondary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: proAccess.previewMode == mode ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(proAccess.previewMode == mode ? Color.appPrimary : Color.appTextSecondary.opacity(0.4))
                                .font(.system(size: 23))
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier("entitlementPreview.\(mode.rawValue)")
                        .accessibilityAddTraits(proAccess.previewMode == mode ? .isSelected : [])
                }
                Button("Use actual subscription") { proAccess.previewMode = .actual }
                    .tint(Color.appPrimary)
                    .accessibilityIdentifier("entitlementPreview.reset")
            }
        } header: {
            Text("Subscription preview")
        } footer: {
            Text("Changes the app's gates and plan labels for this session. Admin access is ignored during preview. Purchases open a non-purchasing preview; your subscription and server permissions stay real. Resets on restart or sign-out.")
        }
    }

    // Edge Stories owner tools. Admin role only; the tables behind it are
    // RLS-gated to admins as well. See .claude/docs/36_edge_stories.md.
    @ViewBuilder
    private var storiesSection: some View {
        Section("Stories") {
            NavigationLink {
                StoryInboxView()
            } label: {
                rowLabel(
                    icon: "bolt.badge.clock",
                    iconColor: Color(hex: 0x22C55E),
                    iconBackground: Color(hex: 0xE9F8F0),
                    title: "Story triggers",
                    subtitle: "Review today's triggers and pick what ships"
                )
            }
        }
    }

    @ViewBuilder
    private var testingTogglesSection: some View {
        Section("Testing Toggles") {
            if !ProAccessStore.previewAvailable {
                @Bindable var rcBinding = revenueCat
                Toggle(isOn: $rcBinding.forceFreemiumMode) {
                    rowLabel(
                        icon: "person.crop.circle.badge.exclamationmark",
                        iconColor: Color(hex: 0xF59E0B),
                        iconBackground: Color(hex: 0xFFF8E6),
                        title: "Simulate Freemium",
                        subtitle: revenueCat.forceFreemiumMode
                            ? "Viewing as non-subscriber"
                            : "Test the app as a non-subscriber"
                    )
                }
                .tint(Color.appPrimary)
            }

            if adminMode.canEnableAdminMode {
                @Bindable var adminBinding = adminMode
                Toggle(isOn: Binding(
                    get: { adminMode.adminModeEnabled },
                    set: { _ in adminMode.toggleAdminMode() }
                )) {
                    rowLabel(
                        icon: "checkmark.shield.fill",
                        iconColor: Color(hex: 0x22C55E),
                        iconBackground: Color(hex: 0xE9F8F0),
                        title: "Admin Mode",
                        subtitle: adminMode.adminModeEnabled
                            ? "Admin features enabled"
                            : "Enable editor picks management"
                    )
                }
                .tint(Color.appPrimary)
            }

            #if DEBUG
            // Offseason UI development: serve a captured slate of real
            // historical games so cards / details / widgets all populate.
            @Bindable var dummyBinding = debugDataMode
            Toggle(isOn: $dummyBinding.enabled) {
                rowLabel(
                    icon: "wand.and.stars",
                    iconColor: Color(hex: 0x8B5CF6),
                    iconBackground: Color(hex: 0xF3EEFF),
                    title: "Dummy Data Mode",
                    subtitle: debugDataMode.enabled
                        ? "Serving real captured sample games"
                        : "Populate cards & widgets in the offseason"
                )
            }
            .tint(Color.appPrimary)
            #endif

            // WagerBot Voice — incubating; lives here instead of the public
            // Settings page until it's ready for general availability.
            Button {
                isVoicePresented = true
            } label: {
                row(
                    icon: "waveform",
                    iconColor: Color(hex: 0x16A34A),
                    iconBackground: Color(hex: 0xE9F8F2),
                    title: "WagerBot Voice",
                    subtitle: voicePersonality == "spicy"
                        ? "Spicy mode — talk picks out loud"
                        : "Friendly mode — talk picks out loud"
                )
            }
            .buttonStyle(.plain)
        }
    }

    /// Live weekly storylines from the current NFL and CFB regression reports.
    /// Generation stays on the Render cron; this page only loads and refreshes.
    @ViewBuilder
    private var storylinesSection: some View {
        Section {
            Button {
                Task { await loadStorylines() }
            } label: {
                row(
                    icon: "arrow.clockwise",
                    iconColor: Color(hex: 0x2A86FF),
                    iconBackground: Color(hex: 0xEDF5FF),
                    title: "Refresh Storylines",
                    subtitle: storylinesLoading
                        ? "Loading the current NFL and CFB reports"
                        : "Reload the live weekly storylines"
                )
            }
            .buttonStyle(.plain)
            .disabled(storylinesLoading)
            .accessibilityIdentifier("developer.storylines.refresh")

            sportStorylines(
                league: "NFL",
                payload: nflStorylinePayload
            )
            sportStorylines(
                league: "CFB",
                payload: cfbStorylinePayload
            )
        } header: {
            Text("Weekly Storylines")
        } footer: {
            Text("Unresolved storylines from the current NFL and CFB regression reports. Pull to refresh or tap Refresh Storylines. Generation runs on the weekly report job.")
        }
        .accessibilityIdentifier("developer.storylines")
    }

    @ViewBuilder
    private func sportStorylines(
        league: String,
        payload: FootballRegressionPayload?
    ) -> some View {
        if storylinesLoading && payload == nil && !storylinesLoaded {
            HStack(spacing: Spacing.md) {
                ProgressView()
                Text("Loading \(league) storylines")
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextSecondary)
            }
        } else if let report = payload?.report {
            let live = liveStorylines(payload)
            labelRow(
                "\(league) · Week \(report.week) · \(report.season)",
                value: live.isEmpty
                    ? "No live storylines"
                    : "\(live.count) live storyline\(live.count == 1 ? "" : "s")"
            )
            if live.isEmpty {
                Text("No live \(league) storylines for Week \(report.week).")
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextSecondary)
            } else {
                ForEach(live) { story in
                    storylineRow(story, sport: league, week: report.week)
                }
            }
        } else if storylinesLoaded {
            Text("No current \(league) report.")
                .font(AppFont.caption)
                .foregroundStyle(Color.appTextSecondary)
        }
    }

    private func liveStorylines(_ payload: FootballRegressionPayload?) -> [FootballStoryline] {
        (payload?.storylines ?? []).filter { $0.status != "resolved" }
    }

    private func storylineRow(_ story: FootballStoryline, sport: String, week: Int) -> some View {
        let family = FootballRegressionCopy.familyMeta(story.family).label
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(sport) · Week \(week) · \(family)")
                .font(AppFont.captionEmphasized)
                .foregroundStyle(Color.appTextSecondary)
            if let matchup = story.matchup, !matchup.isEmpty {
                Text(matchup)
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextMuted)
            }
            Text(story.title)
                .font(AppFont.headline)
                .foregroundStyle(Color.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !story.body.isEmpty {
                Text(story.body)
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func loadStorylines() async {
        storylinesLoading = true
        defer { storylinesLoading = false }
        async let nfl = FootballRegressionService.shared.load(sport: "nfl")
        async let cfb = FootballRegressionService.shared.load(sport: "cfb")
        nflStorylinePayload = await nfl
        cfbStorylinePayload = await cfb
        storylinesLoaded = true
    }

    @ViewBuilder
    private var agentV3Section: some View {
        Section {
            // This client is V3-only; these are just DEBUG tuning knobs for the
            // agentic engine (no on/off — generation always runs on V3).
            Toggle(isOn: Binding(
                get: { v3Settings.simulateOnly },
                set: { v3Settings.setSimulateOnly($0) }
            )) {
                rowLabel(
                    icon: "eye.fill",
                    iconColor: Color(hex: 0x0EA5E9),
                    iconBackground: Color(hex: 0xE6F6FE),
                    title: "Dry Run",
                    subtitle: v3Settings.simulateOnly
                        ? "Runs the loop + records trace, writes NO picks"
                        : "Writes picks normally"
                )
            }
            .tint(Color.appPrimary)

            Picker("Model", selection: Binding(
                get: { v3Settings.model },
                set: { v3Settings.setModel($0) }
            )) {
                ForEach(AgentV3SettingsStore.models, id: \.self) { Text($0).tag($0) }
            }
        } header: {
            Text("Agent V3 Engine")
        } footer: {
            Text("DEBUG tuning for the agentic pick-generation engine. Affects only generation requests from this device.")
        }
    }

    @ViewBuilder
    private var diagnosticsSection: some View {
        Section("Diagnostics") {
            Button {
                Task { await runPushDiagnostics() }
            } label: {
                row(
                    icon: "stethoscope",
                    iconColor: Color(hex: 0xF59E0B),
                    iconBackground: Color(hex: 0xFFF8E6),
                    title: "Push Diagnostics",
                    subtitle: "Check device, permission, token, and DB status"
                )
            }
            .buttonStyle(.plain)

            Button {
                Task { await registerAndTestPush() }
            } label: {
                row(
                    icon: "bell.badge.fill",
                    iconColor: Color(hex: 0x22C55E),
                    iconBackground: Color(hex: 0xE9F8F0),
                    title: "Register & Test Push",
                    subtitle: "Request permission, register token, send notification"
                )
            }
            .buttonStyle(.plain)

            Button {
                Task { await syncRevenueCat() }
            } label: {
                row(
                    icon: "arrow.triangle.2.circlepath",
                    iconColor: Color(hex: 0x2A86FF),
                    iconBackground: Color(hex: 0xEDF5FF),
                    title: "Sync Offerings",
                    subtitle: "Force refresh from RevenueCat servers"
                )
            }
            .buttonStyle(.plain)

            Button {
                Task { await checkOfferings() }
            } label: {
                row(
                    icon: "shippingbox.fill",
                    iconColor: Color(hex: 0x2A86FF),
                    iconBackground: Color(hex: 0xEDF5FF),
                    title: "Check Offerings",
                    subtitle: "Debug available RevenueCat offerings"
                )
            }
            .buttonStyle(.plain)

            Button {
                isPaywallPresented = true
            } label: {
                row(
                    icon: "creditcard.fill",
                    iconColor: Color(hex: 0x2A86FF),
                    iconBackground: Color(hex: 0xEDF5FF),
                    title: "Test Paywall",
                    subtitle: "Present the dynamic paywall"
                )
            }
            .buttonStyle(.plain)

            Button {
                isCustomPaywallPresented = true
            } label: {
                row(
                    icon: "sparkles.rectangle.stack.fill",
                    iconColor: Color(hex: 0x22C55E),
                    iconBackground: Color(hex: 0xE8F9EF),
                    title: "Test Custom Paywall",
                    subtitle: "Present the post-onboarding custom paywall"
                )
            }
            .buttonStyle(.plain)

            #if DEBUG
            Toggle("New onboarding paywall preview", isOn: $tieredOnboardingPreview)
                .tint(.appPrimary)
            Text("Uses the hard tiered paywall after onboarding. Preview purchases are disabled. Restart the app to leave the hard preview.")
                .font(.caption)
                .foregroundStyle(Color.appTextSecondary)
            #endif

            Button {
                isTieredPaywallPresented = true
            } label: {
                row(icon: "rectangle.stack", iconColor: .appPrimary, iconBackground: .appPrimarySubtle, title: "Preview Tiered Design", subtitle: "Visual preview only. Does not start a purchase.")
            }
            .buttonStyle(.plain)

            if TieredPaywallConfiguration.purchaseTestingAvailable {
                Button {
                    isTieredPurchaseTestPresented = true
                } label: {
                    row(icon: "creditcard.fill", iconColor: .appPrimary, iconBackground: .appPrimarySubtle, title: "Test Tiered Purchases", subtitle: proAccess.isPreviewing ? "Turn off subscription preview to test real entitlements" : "Apple sandbox purchases; browser checkout uses real payments")
                }
                .buttonStyle(.plain)
                .disabled(proAccess.isPreviewing)
            }

            Button {
                Task { await resetOnboarding() }
            } label: {
                row(
                    icon: "arrow.counterclockwise",
                    iconColor: Color(hex: 0xD16A00),
                    iconBackground: Color(hex: 0xFFF0E1),
                    title: "Reset Onboarding",
                    subtitle: "Go through the onboarding flow again"
                )
            }
            .buttonStyle(.plain)

            // FIDELITY-WAIVER #053: Three WagerBot admin rows (Reset Suggestions,
            // Refresh Cache, Resync Threads) deferred to B17 (Chat batch) which
            // owns WagerBotSuggestionStore + WagerBotChatStore.

            // FIDELITY-WAIVER #055: Meta SDK Events row (Subscribe / StartTrial /
            // CompleteRegistration) not surfaced in Secret Settings — Meta SDK
            // integration lands with the post-cutover analytics sweep.
        }
    }

    // MARK: - Actions

    private func runPushDiagnostics() async {
        var lines: [String] = []
        lines.append("Platform: iOS")
        lines.append("Device model: \(deviceModel())")
        let status = await NotificationService.shared.permissionStatus()
        lines.append("Permission: \(status.rawValue)")
        if let token = NotificationService.shared.currentDeviceToken() {
            lines.append("APNs token: \(token)")
        } else {
            lines.append("APNs token: <none>")
        }
        if let failure = NotificationService.shared.lastAPNsRegistrationFailure() {
            lines.append("APNs register failure: \(failure)")
        }
        if case let .authenticated(userId) = auth.phase {
            lines.append("User ID: \(userId.uuidString)")
        } else {
            lines.append("User: not logged in")
        }
        diagnosticsMessage = DiagMessage(title: "Push Diagnostics", body: lines.joined(separator: "\n"))
    }

    private func registerAndTestPush() async {
        guard case let .authenticated(userId) = auth.phase else {
            diagnosticsMessage = DiagMessage(title: "Error", body: "Must be logged in")
            return
        }
        let status = await NotificationService.shared.permissionStatus()
        if status != .granted {
            let next = await NotificationService.shared.requestPermission()
            if next != .granted {
                diagnosticsMessage = DiagMessage(
                    title: "Permission Denied",
                    body: "Status: \(next.rawValue). Cannot send push without permission."
                )
                return
            }
        }
        await NotificationService.shared.initialize()
        await NotificationService.shared.refreshRegistrationIfPermitted(userId: userId)
        await scheduleLocalTestNotification()
        diagnosticsMessage = DiagMessage(
            title: "Test Scheduled",
            body: "A local test notification will fire in ~3 seconds. Token registered with Supabase for delivery testing."
        )
    }

    private func scheduleLocalTestNotification() async {
        #if canImport(UserNotifications)
        let content = UNMutableNotificationContent()
        content.title = "Test Agent Picks Ready!"
        content.body = "3 new picks just dropped. Tap to view."
        content.sound = .default
        content.userInfo = ["type": "auto_pick_ready", "agent_id": "test", "run_id": "test"]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(request)
        #endif
    }

    private func syncRevenueCat() async {
        do {
            try await revenueCat.syncPurchases()
            diagnosticsMessage = DiagMessage(title: "Success", body: "Offerings refreshed from server.")
        } catch {
            diagnosticsMessage = DiagMessage(title: "Error", body: "Failed to sync: \(error.localizedDescription)")
        }
    }

    private func checkOfferings() async {
        await revenueCat.refreshOffering()
        if let offering = revenueCat.offering {
            let packageCount = offering.availablePackages.count
            diagnosticsMessage = DiagMessage(
                title: "Offering Found",
                body: "Identifier: \(offering.identifier)\nPackages: \(packageCount)"
            )
        } else {
            diagnosticsMessage = DiagMessage(title: "No Offerings", body: "Check RevenueCat dashboard config.")
        }
    }

    private func resetOnboarding() async {
        guard case let .authenticated(userId) = auth.phase else {
            diagnosticsMessage = DiagMessage(title: "Error", body: "You must be logged in to reset onboarding")
            return
        }
        struct Update: Encodable { let onboarding_completed: Bool }
        do {
            let client = await MainSupabase.shared.client
            try await client
                .from("profiles")
                .update(Update(onboarding_completed: false))
                .eq("user_id", value: userId)
                .execute()
            // `onboarding.reset()` flips `isComplete=false` AND wipes the
            // per-user AppGroup cache key, resetting the wizard to step 1.
            onboarding.reset()
            // The isComplete observer alone can't re-enter the wizard while
            // `RootRouter.temporarilyDisableOnboarding` is active (resolve()
            // would still land on .ready) — and if isComplete was already
            // false it never fires. Force the phase directly.
            router.forceOnboardingForTestingNow()
            diagnosticsMessage = DiagMessage(
                title: "Onboarding Reset",
                body: "Tap OK to return to the onboarding wizard.",
                dismissOnAck: true
            )
        } catch {
            diagnosticsMessage = DiagMessage(title: "Error", body: error.localizedDescription)
        }
    }

    private func deviceModel() -> String {
        #if canImport(UIKit)
        return UIDevice.current.model
        #else
        return "Unknown"
        #endif
    }

    // MARK: - Row helpers

    private func row(
        icon: String,
        iconColor: Color,
        iconBackground: Color,
        title: String,
        subtitle: String
    ) -> some View {
        HStack(spacing: Spacing.md) {
            rowIcon(icon, color: iconColor, background: iconBackground)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppFont.headline)
                    .foregroundStyle(Color.appTextPrimary)
                Text(subtitle)
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.appTextMuted)
        }
    }

    private func rowLabel(
        icon: String,
        iconColor: Color,
        iconBackground: Color,
        title: String,
        subtitle: String
    ) -> some View {
        HStack(spacing: Spacing.md) {
            rowIcon(icon, color: iconColor, background: iconBackground)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppFont.headline)
                    .foregroundStyle(Color.appTextPrimary)
                Text(subtitle)
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextSecondary)
            }
        }
    }

    private func rowIcon(_ system: String, color: Color, background: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13)
                .fill(background)
                .frame(width: 42, height: 42)
            Image(systemName: system)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(color)
        }
    }

    private func labelRow(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(AppFont.captionEmphasized)
                .foregroundStyle(Color.appTextSecondary)
            Text(value)
                .font(AppFont.body.monospaced())
                .foregroundStyle(Color.appTextPrimary)
        }
    }
}


/// Exercises real placement resolution and checkout without resetting onboarding.
/// A TestFlight receipt exposes the entry; RevenueCat still decides eligibility.
private struct TieredPurchaseTestView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(RevenueCatStore.self) private var revenueCat
    @State private var offering: Offering?
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        Group {
            if let offering {
                TieredPaywallView(
                    source: "tiered_sandbox_qa",
                    placementID: RevenueCatService.Placement.onboarding,
                    offering: offering,
                    onPurchaseFinalized: { _, _ in dismiss() },
                    onRequestClose: { dismiss() }
                )
            } else {
                NavigationStack {
                    VStack(spacing: 20) {
                        if loading {
                            ProgressView("Loading your test plans…")
                        } else {
                            Text(error ?? "Test plans are unavailable.")
                                .multilineTextAlignment(.center)
                            Button("Retry") { Task { await loadOffering() } }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.appSurface)
                    .navigationTitle("Test Tiered Purchases")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Close") { dismiss() }
                        }
                    }
                }
            }
        }
        .task { await loadOffering() }
    }

    @MainActor
    private func loadOffering() async {
        guard TieredPaywallConfiguration.purchaseTestingAvailable else {
            loading = false
            error = "Purchase testing is available only in development and TestFlight."
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let resolved = try await revenueCat.fetchOffering(forPlacement: RevenueCatService.Placement.onboarding)
            guard TieredPaywallConfiguration.enabled,
                  let resolved,
                  resolved.identifier == TieredPaywallConfiguration.offeringID,
                  resolved.metadata["tiered_catalog_ready"] as? Bool == true else {
                error = "This WagerProof account and app version are not enrolled in the tiered purchase test. Check the RevenueCat QA audience and try again."
                return
            }
            offering = resolved
        } catch {
            self.error = error.localizedDescription
        }
    }
}
