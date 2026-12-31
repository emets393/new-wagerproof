import SwiftUI
import UIKit
import WagerproofDesign
import WagerproofModels
import WagerproofServices
import WagerproofStores

/// Settings screen — the SwiftUI port of `wagerproof-mobile/app/(drawer)/(tabs)/settings.tsx`.
///
/// Layout strategy:
/// - Flat, borderless "profile" list (NOT a `Form`/inset-grouped `List`). The
///   reference design is the minimal Cursor-style profile page: monochrome
///   outline SF Symbols (no tinted icon chips), airy muted section headers,
///   hairline dividers between rows, an `arrow.up.right` accessory for rows
///   that leave the app vs `chevron.right` for in-app navigation, and a red
///   "Danger Zone". A native `Form` fights all of this (it forces grouped
///   card backgrounds + system insets), so we hand-roll it as a `ScrollView`
///   of `ProfileSectionHeader` + `ProfileRow` primitives.
/// - The two `HoneydewOptionCard` hero banners (Pro CTA + Discord) are kept
///   from the prior design — they're the visual hook (gradient + drifting
///   chrome + glass pill) and double as the "Plan" affordance, so they sit
///   below the achievement collection and AI connector, above preferences.
/// - All sheet/modal triggers go through `@State` flags that flip
///   `.sheet(item:)` / `.sheet(isPresented:)` / `.fullScreenCover(isPresented:)`
///   to mount the modal views from the same file. The modals themselves
///   live in `SettingsView` sibling files (DeleteAccountView, DiscordView,
///   IosWidgetView, SecretSettingsView).
/// - Presentation: this view is PUSHED onto the active tab's `NavigationStack`
///   (via `MainTabToolbar.wagerProofSettingsDestination`, triggered by tapping
///   the WagerProof wordmark), so it owns no `NavigationStack` of its own and
///   relies on the system back button to pop. It hides the tab bar while open
///   so it reads as a dedicated page rather than a tab-level surface.
struct SettingsView: View {
    /// Empty string = "best available"; `@AppStorage` can't hold a nil String.
    @AppStorage(SportsbookPreference.defaultsKey) private var preferredBookKey: String = ""

    @Environment(AuthStore.self) private var auth
    @Environment(SettingsStore.self) private var settings
    @Environment(RevenueCatStore.self) private var revenueCat
    @Environment(AdminModeStore.self) private var adminMode
    @Environment(ProAccessStore.self) private var proAccess
    @Environment(\.openURL) private var openURL

    @State private var modal: SettingsModal?
    @State private var isPaywallPresented = false
    @State private var isCustomerCenterPresented = false
    @State private var isLogoutAlertPresented = false
    @State private var isSigningOut = false
    @State private var versionTapCount = 0
    @State private var versionTapTask: Task<Void, Never>?
    @State private var isOpeningCustomerCenter = false
    @State private var notificationDeniedAlert = false
    @State private var didCopyUserId = false
    @State private var copyResetTask: Task<Void, Never>?
    /// A `Menu` dismisses itself on every tap, which makes selecting more than
    /// one book frustrating. This explicit sheet remains open until dismissal.
    @State private var isSportsbookPickerPresented = false
    /// Full-screen Edge Stories owner inbox. Separate from `modal` so it does
    /// not collide with the secret-settings cover or the shared sheet.
    @State private var isStoryInboxPresented = false

    /// Modal targets — `Identifiable` lets us drive `.sheet(item:)` with a
    /// single state variable instead of one bool per modal. Keeps animations
    /// clean (only one sheet ever mounted at a time).
    private enum SettingsModal: String, Identifiable {
        case discord
        case iosWidget
        case deleteAccount
        case secretSettings
        var id: String { rawValue }
    }

    /// Leading inset that lines hairline row dividers up with the row title
    /// (page padding + icon column + icon→title spacing). Kept as one constant
    /// so the icon column width and divider inset never drift apart.
    private static let iconColumnWidth: CGFloat = 26
    private static let dividerInset = Spacing.lg + iconColumnWidth + Spacing.lg
    private static let appStoreReviewURL = URL(
        string: "https://apps.apple.com/app/id6757089957?action=write-review"
    )!

    @State private var showRelease = false
    #if DEBUG
    @State private var localStoryStatus = "Only this iPhone · latest published story or test draft"
    @State private var schedulingStory = false
    #endif
    var body: some View {
        // No `NavigationStack` here — Settings is pushed onto the active tab's
        // stack (see MainTabToolbar.wagerProofSettingsDestination), so wrapping
        // it in its own stack would double the nav bar. The system back button
        // pops it.
        ScrollView {
            VStack(spacing: 0) {
                #if DEBUG
                if !ProcessInfo.processInfo.arguments.contains("-notificationSettingsPreview") {
                    settingsIntro
                }
                #else
                settingsIntro
                #endif
                preferencesSection
                adminSection
                supportSection
                legalSection
                accountSection
                footerSection
            }
            .padding(.bottom, Spacing.xl)
        }
        .background(Color.appSurface.ignoresSafeArea())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
        // Hide the tab bar while Settings is open so it reads as a dedicated
        // page rather than a peer of the tab surfaces — and so the only way out
        // is the system back button, which clears `isSettingsPresented`.
        .toolbar(.hidden, for: .tabBar)
        .task {
            await settings.refreshNotificationPermission(userId: currentUserId)
        }
        .onAppear {
            // System Settings may have changed permissions while the app was
            // backgrounded — re-poll on every appear.
            Task { await settings.refreshNotificationPermission(userId: currentUserId) }
        }
        // Single `.sheet(item:)` powers Discord / iOS Widget / Delete
        // Account modals so SwiftUI only mounts one at a time. The
        // secret settings screen uses `.fullScreenCover` (matches RN's
        // full-screen presentation), so we FILTER `.secretSettings` out
        // of the sheet's binding — otherwise SwiftUI fires both modifiers
        // simultaneously and the (first-declared) sheet wins with an
        // EmptyView, surfacing as a blank white sheet that traps the user.
        .sheet(item: Binding(
            get: { modal != .secretSettings ? modal : nil },
            set: { newValue in modal = newValue }
        )) { which in
            switch which {
            case .discord:
                DiscordView()
            case .iosWidget:
                IosWidgetView()
            case .deleteAccount:
                DeleteAccountView()
            case .secretSettings:
                // Defensive — filtered out by the binding above.
                EmptyView()
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { modal == .secretSettings },
            set: { if !$0 { modal = nil } }
        )) {
            SecretSettingsView()
        }
        .fullScreenCover(isPresented: $isStoryInboxPresented) {
            StoryTriggersDashboard {
                isStoryInboxPresented = false
            }
        }
        .sheet(isPresented: $showRelease) {
            WhatsNewView { showRelease = false }
        }
        .sheet(isPresented: $isPaywallPresented) {
            RevenueCatPaywallView(placementId: RevenueCatService.Placement.tierUpgradePro)
        }
        .sheet(isPresented: $isCustomerCenterPresented) {
            CustomerCenterView()
        }
        .sheet(isPresented: $isSportsbookPickerPresented) {
            SportsbookPreferencePicker()
        }
        .alert("Logout", isPresented: $isLogoutAlertPresented) {
            Button("Cancel", role: .cancel) {}
            Button("Logout", role: .destructive) {
                Task { await performSignOut() }
            }
        } message: {
            Text("Are you sure you want to logout?")
        }
        .alert("Notifications Disabled", isPresented: $notificationDeniedAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
        } message: {
            Text("Push notifications are blocked by your device. Open Settings to enable them.")
        }
        .sensoryFeedback(.selection, trigger: revenueCat.entitlementStatus)
    }

    // MARK: - Hero (Pro banner)
    //
    // Full port of Honeydew's `optionCard` design language: two-stop horizontal
    // gradient, drifting SF Symbol chrome in the card's `primaryColor`, fade-
    // over-icons overlay, white title/subtitle, liquid-glass action pill.
    // Implementation lives in `WagerproofDesign/Components/HoneydewOptionCard.swift`
    // so the Pro + Discord banners share the same animation engine.
    @ViewBuilder
    private var heroCard: some View {
        let isLoading = proAccess.isLoading
        let isPro = proAccess.isPro
        let title = isLoading
            ? "Verifying access"
            : (isPro ? "WagerProof \(proAccess.subscriptionTier?.title ?? "Pro")" : "Upgrade to Pro")
        let subtitle = isLoading
            ? "Checking plan"
            : (proAccess.isPreviewing ? "Previewing \(proAccess.planTitle) access" : (isPro ? "Your membership is active" : "Current plan: \(proAccess.planTitle)"))
        let actionWord = isLoading ? "Hold" : (proAccess.isPreviewing ? "Preview" : (isPro ? "Manage" : "Upgrade"))

        HoneydewOptionCard(
            title: title,
            subtitle: subtitle,
            actionWord: actionWord,
            // Vivid pumpkin → warm gold gradient — Honeydew's `pantry`
            // tile palette repurposed for the Pro CTA so the banner
            // reads as "premium / unlock" without using the brand
            // green (reserved for the WP onboarding CTA).
            primaryColor: Color(red: 1.00, green: 0.50, blue: 0.00),
            secondaryColor: Color(red: 1.00, green: 0.78, blue: 0.30),
            symbols: [
                "crown.fill", "sparkles", "star.fill", "gift.fill",
                "dollarsign.circle.fill", "chart.line.uptrend.xyaxis",
                "bolt.fill", "trophy.fill", "flame.fill", "rosette"
            ],
            seed: 0.13,
            speedFactor: 1.04,
            yJitter: 0.02,
            onTap: handleHeroTap
        )
        .disabled(proAccess.isLoading)
    }

    // MARK: - Discord promo
    @ViewBuilder
    private var discordCard: some View {
        HoneydewOptionCard(
            title: "Join our Discord",
            subtitle: "Picks, updates, and live chat",
            actionWord: "Join",
            // Discord blurple → lighter periwinkle. Same hue family
            // as Honeydew's `askAI` violet tile, retuned to match
            // Discord's brand palette.
            primaryColor: Color(red: 0.36, green: 0.40, blue: 0.95),
            secondaryColor: Color(red: 0.62, green: 0.66, blue: 1.00),
            symbols: [
                "bubble.left.and.bubble.right.fill", "message.fill",
                "person.2.fill", "hand.wave.fill", "headphones",
                "mic.fill", "heart.fill", "star.fill",
                "ellipsis.bubble.fill", "person.3.fill"
            ],
            seed: 0.46,
            speedFactor: 0.95,
            yJitter: -0.04,
            onTap: { modal = .discord }
        )
    }

    @ViewBuilder
    private var settingsIntro: some View {
        AchievementDiscoverySection().padding(.horizontal, Spacing.lg)
        ProfileSectionHeader(title: "Connect to AI")
        AssistantCards()
            .id(currentUserId)
            .padding(.horizontal, Spacing.lg)

        // Hero banners (kept) double as the "Plan" affordance.
        VStack(spacing: 10) {
            heroCard
            if proAccess.hasSubscription && !proAccess.isPro {
                Button("Manage subscription", action: handleManageSubscriptionTap)
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextSecondary)
                    .disabled(proAccess.isLoading)
            }
            discordCard
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.top, Spacing.md)
    }

    // MARK: - Preferences
    @ViewBuilder
    private var preferencesSection: some View {
        ProfileSectionHeader(title: "Preferences")
        VStack(spacing: 0) {
            // Theme changer intentionally hidden — the app ships dark-mode-only.
            // See ThemeStore (default `.dark`).
            pushNotificationsRow
            rowDivider
            #if DEBUG
            ProfileRow(icon: "bell.badge", title: "Trigger Last Article Push",
                       subtitle: localStoryStatus, accessory: .none) {
                guard !schedulingStory else { return }
                schedulingStory = true
                localStoryStatus = "Looking up the latest article…"
                Task { @MainActor in
                    localStoryStatus = await AppDelegate.scheduleLocalStory()
                    schedulingStory = false
                    await settings.refreshNotificationPermission(userId: currentUserId)
                }
            }
            .disabled(schedulingStory)
            .accessibilityIdentifier("notifications.lastArticle")
            rowDivider
            ProfileRow(icon: "newspaper", title: "Open Test Article",
                       subtitle: StoryWebSample.generated?.story.title ?? "Bucks at Thunder") {
                Task { await StoryPresenter.shared.open(id: StoryWebSample.previewID) }
            }
            .accessibilityIdentifier("notifications.openTestArticle")
            rowDivider
            #endif
            // Draws its own divider, and nothing at all until alerts are live.
            AgentWinAlertsRow(
                userId: currentUserId,
                notificationsAllowed: settings.notificationPermission.isEnabled,
                onPermissionDenied: { notificationDeniedAlert = true },
                onSaved: { Task { await settings.refreshNotificationPermission(userId: currentUserId) } }
            )
            ProfileRow(icon: "sparkles", title: "What’s New") { showRelease = true }
            rowDivider
            preferredSportsbookRow
            rowDivider
            ProfileRow(
                icon: "square.grid.2x2",
                title: "iOS Home Screen Widget",
                accessory: .chevron,
                action: { modal = .iosWidget }
            )
        }
    }

    /// Preferred books lead NFL / CFB odds surfaces. A dedicated picker, rather
    /// than a SwiftUI `Menu`, stays open while a user selects their full set.
    @ViewBuilder
    private var preferredSportsbookRow: some View {
        ProfileRow(
            icon: "building.columns",
            title: "My Sportsbooks",
            subtitle: SportsbookPreference.summary(selectedBooks),
            accessory: .chevron,
            action: { isSportsbookPickerPresented = true }
        )
        .task { await SportsbookCatalogService.shared.ensureLoaded() }
    }

    private var selectedBooks: Set<String> { SportsbookPreference.decode(preferredBookKey) }

    /// Push-notification row — bespoke because it carries a `Toggle` (or a
    /// spinner while we re-poll the OS permission) rather than a tap accessory.
    @ViewBuilder
    private var pushNotificationsRow: some View {
        HStack(spacing: Spacing.lg) {
            Image(systemName: "bell")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Color.appTextSecondary)
                .frame(width: Self.iconColumnWidth)
            VStack(alignment: .leading, spacing: 2) {
                Text("Push Notifications")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Color.appTextPrimary)
                Text(notificationSubtitle)
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextMuted)
            }
            Spacer(minLength: Spacing.sm)
            if settings.isCheckingNotificationPermission {
                ProgressView()
            } else {
                Toggle("", isOn: Binding(
                    get: { settings.notificationPermission.isEnabled },
                    set: { newValue in
                        Task {
                            if newValue {
                                let result = await settings.enableNotifications(userId: currentUserId)
                                if result == .denied { notificationDeniedAlert = true }
                            } else {
                                await settings.disableNotifications(userId: currentUserId)
                            }
                        }
                    }
                ))
                .labelsHidden()
                .tint(Color.appPrimary)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, 14)
    }

    private var notificationSubtitle: String {
        if settings.isCheckingNotificationPermission { return "Checking permission…" }
        return settings.notificationPermission.isEnabled ? "On — agent picks & alerts" : "Off"
    }

    // MARK: - Admin

    /// Admins get an Admin Mode toggle in the main Settings list. Turning it on
    /// reveals Story triggers and the Developer row; the hidden version
    /// double-tap still opens Developer. Non-admins never see this section.
    @ViewBuilder
    private var adminSection: some View {
        if adminMode.canEnableAdminMode {
            ProfileSectionHeader(title: "Admin")
            VStack(spacing: 0) {
                adminModeRow
                if adminMode.adminModeEnabled {
                    rowDivider
                    ProfileRow(
                        icon: "bolt.badge.clock",
                        title: "Story triggers",
                        subtitle: "Dashboard for reviewing trigger notifications and sending articles",
                        accessory: .chevron,
                        action: { isStoryInboxPresented = true }
                    )
                    .accessibilityIdentifier("settings.storyTriggers")
                    rowDivider
                    ProfileRow(
                        icon: "hammer",
                        title: "Developer",
                        subtitle: "Diagnostics, toggles, and weekly storylines",
                        accessory: .chevron,
                        action: { modal = .secretSettings }
                    )
                    .accessibilityIdentifier("settings.developer")
                }
            }
        }
    }

    /// Matches the push-notification row: title, subtitle, and a trailing toggle.
    /// Uses the same `toggleAdminMode()` path as the Developer page so the two
    /// switches stay in sync.
    @ViewBuilder
    private var adminModeRow: some View {
        HStack(spacing: Spacing.lg) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Color.appTextSecondary)
                .frame(width: Self.iconColumnWidth)
            VStack(alignment: .leading, spacing: 2) {
                Text("Admin Mode")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Color.appTextPrimary)
                Text(adminMode.adminModeEnabled
                     ? "Admin features enabled"
                     : "Enable editor picks management")
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextMuted)
            }
            Spacer(minLength: Spacing.sm)
            Toggle("", isOn: Binding(
                get: { adminMode.adminModeEnabled },
                set: { _ in adminMode.toggleAdminMode() }
            ))
            .labelsHidden()
            .tint(Color.appPrimary)
            .accessibilityIdentifier("settings.adminMode")
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, 14)
    }

    // MARK: - Support
    @ViewBuilder
    private var supportSection: some View {
        ProfileSectionHeader(title: "Support")
        VStack(spacing: 0) {
            ProfileRow(
                icon: "bubble.left.and.bubble.right",
                title: "Discord Channel",
                accessory: .chevron,
                action: { modal = .discord }
            )
            rowDivider
            ProfileRow(
                icon: "envelope",
                title: "Contact Us",
                accessory: .external,
                action: {
                    openURL(URL(string: "mailto:admin@wagerproof.bet?subject=Contact%20Us%20-%20WagerProof%20Mobile")!)
                }
            )
            rowDivider
            ProfileRow(
                icon: "star.bubble",
                title: "Rate WagerProof",
                subtitle: "Leave a review on the App Store",
                accessory: .external,
                action: {
                    ReviewPromptCoordinator.shared.recordManualReviewLinkOpened()
                    openURL(Self.appStoreReviewURL)
                }
            )
        }
    }

    // MARK: - Legal & policies
    @ViewBuilder
    private var legalSection: some View {
        ProfileSectionHeader(title: "Legal")
        VStack(spacing: 0) {
            ProfileRow(
                icon: "lock.shield",
                title: "Privacy Policy",
                accessory: .external,
                action: { openURL(URL(string: "https://wagerproof.bet/privacy-policy")!) }
            )
            rowDivider
            ProfileRow(
                icon: "doc.text",
                title: "Terms of Use",
                accessory: .external,
                action: { openURL(URL(string: "https://wagerproof.bet/terms-and-conditions")!) }
            )
        }
    }

    // MARK: - Account / More / Danger Zone
    @ViewBuilder
    private var accountSection: some View {
        if case let .authenticated(userId) = auth.phase {
            ProfileSectionHeader(title: "Account")
            VStack(spacing: 0) {
                // Static email row — informational only, no accessory.
                if let email = auth.profile?.email ?? authEmail {
                    ProfileRow(
                        icon: "at",
                        title: "Email",
                        subtitle: email,
                        accessory: .none
                    )
                    rowDivider
                }
                userIdRow(userId: userId)
            }

            ProfileSectionHeader(title: "More")
            logOutRow

            ProfileSectionHeader(title: "Danger Zone")
            ProfileRow(
                icon: "trash",
                title: "Delete Account",
                subtitle: "Permanently delete your account and data",
                accessory: .none,
                destructive: true,
                action: { modal = .deleteAccount }
            )
        }
    }

    /// Sign-out row — bespoke so we can swap the leading glyph context for a
    /// spinner + "Logging out…" label mid-sign-out.
    @ViewBuilder
    private var logOutRow: some View {
        Button {
            isLogoutAlertPresented = true
        } label: {
            HStack(spacing: Spacing.lg) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Color.appTextSecondary)
                    .frame(width: Self.iconColumnWidth)
                Text(isSigningOut ? "Logging out…" : "Sign out")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Color.appTextPrimary)
                Spacer(minLength: Spacing.sm)
                if isSigningOut { ProgressView() }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSigningOut)
    }

    /// User ID row — tap anywhere on it to copy the authenticated user's UUID to
    /// the clipboard (handy for support handoffs + debugging). The full id is
    /// shown monospaced and truncated in the middle; the copy glyph flips to a
    /// checkmark + "Copied" for a beat as confirmation.
    @ViewBuilder
    private func userIdRow(userId: UUID) -> some View {
        let idString = userId.uuidString
        Button {
            UIPasteboard.general.string = idString
            withAnimation(.easeInOut(duration: 0.2)) { didCopyUserId = true }
            // Revert the "Copied" affordance after a short beat.
            copyResetTask?.cancel()
            copyResetTask = Task {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if Task.isCancelled { return }
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.2)) { didCopyUserId = false }
                }
            }
        } label: {
            HStack(spacing: Spacing.lg) {
                Image(systemName: "number")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Color.appTextSecondary)
                    .frame(width: Self.iconColumnWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text("User ID")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(Color.appTextPrimary)
                    Text(idString)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.appTextMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Spacing.sm)
                HStack(spacing: 4) {
                    if didCopyUserId {
                        Text("Copied")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.appPrimary)
                    }
                    Image(systemName: didCopyUserId ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(didCopyUserId ? Color.appPrimary : Color.appTextMuted)
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Haptic only on copy (rising edge), not on the auto-reset back to false.
        .sensoryFeedback(trigger: didCopyUserId) { _, newValue in
            newValue ? .success : nil
        }
    }

    // MARK: - Footer

    @ViewBuilder
    private var footerSection: some View {
        Button {
            handleVersionTap()
        } label: {
            VStack(spacing: 4) {
                Text(appVersionString)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.appTextMuted)
                Text("Developed by nerds from Ohio.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Row primitives (flat "profile" aesthetic)

    /// Muted, airy section header — sentence case, sits flush-left above its
    /// rows with generous top breathing room between sections.
    private struct ProfileSectionHeader: View {
        let title: String
        var body: some View {
            Text(title)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Color.appTextMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.xl)
                .padding(.bottom, Spacing.sm)
        }
    }

    /// Flat settings row: monochrome outline glyph + title (+ optional
    /// subtitle) + trailing accessory. No tinted icon chip, no card background
    /// — the row sits directly on the page surface. `action == nil` renders a
    /// non-interactive display row (e.g. the email row).
    private struct ProfileRow: View {
        enum Accessory { case chevron, external, none }

        let icon: String
        let title: String
        var subtitle: String? = nil
        var accessory: Accessory = .chevron
        var destructive: Bool = false
        var action: (() -> Void)? = nil

        var body: some View {
            if let action {
                Button(action: action) { rowContent }
                    .buttonStyle(.plain)
            } else {
                rowContent
            }
        }

        private var rowContent: some View {
            HStack(spacing: Spacing.lg) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(destructive ? Color.appAccentRed : Color.appTextSecondary)
                    .frame(width: SettingsView.iconColumnWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(destructive ? Color.appAccentRed : Color.appTextPrimary)
                    if let subtitle {
                        Text(subtitle)
                            .font(AppFont.caption)
                            .foregroundStyle(Color.appTextMuted)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: Spacing.sm)
                accessoryView
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }

        @ViewBuilder
        private var accessoryView: some View {
            switch accessory {
            case .chevron:
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.appTextMuted)
            case .external:
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.appTextMuted)
            case .none:
                EmptyView()
            }
        }
    }

    /// Hairline divider between rows in a section, inset to start under the
    /// row title (so it clears the icon column).
    private var rowDivider: some View {
        Rectangle()
            .fill(Color.appBorder)
            .frame(height: 0.5)
            .padding(.leading, Self.dividerInset)
    }

    // MARK: - Helpers

    private var currentUserId: UUID? {
        if case let .authenticated(id) = auth.phase { return id }
        return nil
    }

    private var authEmail: String? {
        // AuthStore.profile.email might be nil during initial sync; nothing
        // to display until the profile row resolves.
        nil
    }

    private var appVersionString: String {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
        let build = (info?["CFBundleVersion"] as? String) ?? ""
        return build.isEmpty ? version : "\(version) (\(build))"
    }

    // MARK: - Handlers

    private func handleHeroTap() {
        if proAccess.isLoading { return }
        if proAccess.isPreviewing { isPaywallPresented = true; return }
        if proAccess.isPro {
            handleManageSubscriptionTap()
        } else {
            isPaywallPresented = true
        }
    }

    private func handleManageSubscriptionTap() {
        if proAccess.isLoading { return }
        if proAccess.isPreviewing { isPaywallPresented = true; return }
        if proAccess.hasSubscription {
            // Mirrors RN: prefer the in-SDK customer center, fall back to
            // App Store subscriptions URL if the SDK didn't enable the UI.
            isOpeningCustomerCenter = true
            Task {
                await revenueCat.refreshCustomerInfo()
                isOpeningCustomerCenter = false
                isCustomerCenterPresented = true
            }
        } else {
            isPaywallPresented = true
        }
    }

    private func performSignOut() async {
        isSigningOut = true
        defer { isSigningOut = false }
        if let userId = currentUserId {
            await NotificationService.shared.deactivatePushTokens(userId: userId)
        }
        await revenueCat.detachUser()
        adminMode.reset()
        await auth.signOut()
    }

    private func handleVersionTap() {
        versionTapCount += 1
        versionTapTask?.cancel()
        if versionTapCount >= 2 {
            versionTapCount = 0
            modal = .secretSettings
            return
        }
        versionTapTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled {
                await MainActor.run { versionTapCount = 0 }
            }
        }
    }
}

/// Edge Stories owner inbox, presented from the Settings Admin section.
/// `StoryInboxView` uses `NavigationLink` and a navigation title, so it needs
/// its own stack when it is not pushed from Developer. Close returns to Settings.
private struct StoryTriggersDashboard: View {
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            StoryInboxView()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: onClose) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                        }
                        .tint(Color.appTextPrimary)
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("storyTriggers.close")
                    }
                }
        }
    }
}

/// Persistent multi-select. Owns `@AppStorage` itself so the sheet does not
/// snapshot an empty set at presentation — each tap writes the CSV and the
/// checkmarks re-read it, including the next time the page opens.
private struct SportsbookPreferencePicker: View {
    @AppStorage(SportsbookPreference.defaultsKey) private var preferredBookKey: String = ""
    @State private var selectedBooks: Set<String> = []
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        apply([])
                    } label: {
                        HStack {
                            Text("All books")
                            Spacer()
                            if selectedBooks.isEmpty {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .black))
                                    .foregroundStyle(Color.appPrimary)
                            }
                        }
                    }
                    .foregroundStyle(Color.appTextPrimary)
                } footer: {
                    Text("With no books selected, WagerProof shows the best number available anywhere.")
                }

                Section("My Sportsbooks") {
                    ForEach(SportsbookCatalog.selectable, id: \.self) { key in
                        Button {
                            var next = selectedBooks
                            if next.contains(key) {
                                next.remove(key)
                            } else {
                                next.insert(key)
                            }
                            apply(next)
                        } label: {
                            HStack(spacing: 12) {
                                SportsbookLogoView(
                                    logoURL: nil,
                                    bookKey: key,
                                    bookName: SportsbookCatalog.name(for: key),
                                    style: .compact
                                )
                                Text(SportsbookCatalog.name(for: key))
                                Spacer()
                                if selectedBooks.contains(key) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .black))
                                        .foregroundStyle(Color.appPrimary)
                                }
                            }
                        }
                        .foregroundStyle(Color.appTextPrimary)
                    }
                }
            }
            .navigationTitle("My Sportsbooks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { selectedBooks = SportsbookPreference.selectedBookKeys }
        }
    }

    private func apply(_ keys: Set<String>) {
        selectedBooks = keys
        preferredBookKey = SportsbookPreference.encode(keys)
        if case .authenticated(let userId) = auth.phase {
            Task { await SportsbookPreferenceService.shared.save(userId: userId, keys: keys) }
        }
    }
}

// MARK: - Shared AI connector banner

/// The multi-provider connector banner used by the custom paywall's final
/// feature page. Settings wraps it in a button while the paywall presents the
/// same banner as a display-only benefit preview.
struct AIConnectorBanner: View {
    let compact: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Provider: Identifiable {
        let id: String
        let assetName: String
        let usesInsetLogo: Bool
    }

    private let providers: [Provider] = [
        .init(id: "Claude", assetName: "AIClaudeIcon", usesInsetLogo: false),
        .init(id: "ChatGPT", assetName: "AIChatGPTIcon", usesInsetLogo: false),
        .init(id: "Gemini", assetName: "AIGeminiIcon", usesInsetLogo: false),
        .init(id: "Grok", assetName: "AIGrokIcon", usesInsetLogo: false),
        .init(id: "Codex", assetName: "AICodexIcon", usesInsetLogo: false),
    ]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
        let primary = Color(hex: 0x30231F)
        let secondary = Color(hex: 0xD97757)

        ZStack {
            LinearGradient(
                colors: [primary, secondary],
                startPoint: .leading,
                endPoint: .trailing
            )

            OptionCardIconChrome(
                primaryColor: primary,
                symbols: [
                    "link", "sparkles", "brain.head.profile",
                    "text.bubble.fill", "magnifyingglass",
                    "chart.bar.fill", "bolt.fill", "network",
                    "terminal.fill", "doc.text.fill",
                ],
                seed: 0.72,
                speedFactor: 0.86,
                yJitter: 0.01,
                motionEnabled: !reduceMotion
            )

            LinearGradient(
                colors: [primary, primary.opacity(0.88), primary.opacity(0.18)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: compact ? 7 : 9) {
                HStack(spacing: compact ? -9 : -11) {
                    ForEach(Array(providers.enumerated()), id: \.element.id) { index, provider in
                        ZStack {
                            Circle()
                                .fill(Color.black)

                            Image(provider.assetName)
                                .resizable()
                                .renderingMode(.original)
                                .aspectRatio(contentMode: provider.usesInsetLogo ? .fit : .fill)
                                .padding(provider.usesInsetLogo ? (compact ? 8 : 10) : 0)
                        }
                        .frame(width: compact ? 38 : 46, height: compact ? 38 : 46)
                        .clipShape(Circle())
                        .overlay(
                            Circle().strokeBorder(
                                Color.white.opacity(0.82),
                                lineWidth: compact ? 1.5 : 2
                            )
                        )
                        .shadow(color: .black.opacity(0.34), radius: 5, y: 3)
                        .zIndex(Double(providers.count - index))
                    }
                }
                .accessibilityHidden(true)

                Text("Connect WagerProof to your AI")
                    .font(.system(size: compact ? 15 : 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("Use any AI to access and automate analysis of our data.")
                    .font(.system(size: compact ? 12.5 : 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(3)
                    .minimumScaleFactor(0.9)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Claude  ·  ChatGPT  ·  Gemini  ·  Grok  ·  Codex")
                    .font(.system(size: compact ? 7.5 : 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .padding(compact ? 10 : 14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: compact ? 152 : 184)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "AI connector setup for Claude, ChatGPT, Gemini, Grok, and Codex. Read-only access included with Pro."
        )
    }
}

// MARK: - WagerProof for Claude guide

/// A focused, user-facing walkthrough for WagerProof's remote MCP connector.
/// Unlike Honeydew's directory listing, WagerProof currently uses Claude's
/// custom-connector path, so the endpoint and the expected "Custom" label are
/// explicit. The richer examples also explain the read-only analytics boundary
/// before a user grants access.
private struct WagerproofClaudeConnectorGuideSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var copiedValue: String?
    @State private var copyResetTask: Task<Void, Never>?

    private let accent = Color(hex: 0xD97757)
    private let accentDark = Color(hex: 0x4D2D27)
    private let endpoint = "https://wagerproof-mcp.habib225.workers.dev/mcp"
    private let claudeConnectorsURL = URL(string: "https://claude.ai/settings/connectors")!
    private let wagerproofGuideURL = URL(string: "https://wagerproof-mcp.habib225.workers.dev/docs")!
    private let examplePrompts = [
        "How have my prediction agents performed over the last 30 days?",
        "Show my contrarian agent's last 10 picks and how they graded.",
        "Compare WagerProof's model for tonight's NBA games with prediction-market odds.",
        "Which agents do I follow, and what is their recent record?",
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                hero

                VStack(alignment: .leading, spacing: 28) {
                    customConnectorCallout
                    setupSection
                    useCasesSection
                    promptSection
                    privacySection

                    Link(destination: wagerproofGuideURL) {
                        HStack(spacing: 7) {
                            Text("Read the full connector guide")
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(Color.appSurface)
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(width: 30, height: 30)
                    .background(.regularMaterial, in: Circle())
            }
            .accessibilityLabel("Close")
            .padding(.top, 14)
            .padding(.trailing, 16)
        }
        .presentationDragIndicator(.hidden)
        .presentationDetents([.large])
        .presentationBackground(Color.appSurface)
        .onDisappear {
            copyResetTask?.cancel()
        }
    }

    // MARK: Branded introduction

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [accentDark, Color(hex: 0xA6533F), accent],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Image("ClaudeSymbol")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(.white)
                .frame(width: 230, height: 230)
                .opacity(0.08)
                .offset(x: 104, y: 44)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    Image("ClaudeSymbol")
                        .resizable()
                        .scaledToFit()
                        .padding(12)
                        .frame(width: 60, height: 60)
                        .background(
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .fill(Color.white.opacity(0.96))
                        )
                        .accessibilityHidden(true)

                    Text("WAGERPROOF CUSTOM CONNECTOR")
                        .font(.system(size: 10, weight: .bold))
                        .kerning(1.1)
                        .foregroundStyle(Color.white.opacity(0.78))
                }

                Text("Put your agents and models in the conversation.")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Claude can review your prediction agents and their history, then compare WagerProof model estimates with market prices — right inside your chats.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 34)
            .padding(.bottom, 28)
        }
        .clipShape(
            UnevenRoundedRectangle(
                bottomLeadingRadius: 28,
                bottomTrailingRadius: 28,
                style: .continuous
            )
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: Custom-connector context

    private var customConnectorCallout: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Add it once, then use it everywhere")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.appTextPrimary)
            }

            Text("WagerProof is waiting for inclusion in Claude's connector directory, so add it manually from Claude on the web or desktop. Once connected, it follows your Claude account onto mobile too.")
                .font(AppFont.caption)
                .foregroundStyle(Color.appTextSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            Label {
                Text("Claude will label it Custom because Anthropic has not reviewed the listing yet. The endpoint below is operated by WagerProof and exposes read-only tools.")
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(accent)
            }
            .foregroundStyle(Color.appTextSecondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(accent.opacity(0.10))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(accent.opacity(0.24), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Setup walkthrough

    private var setupSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle(
                eyebrow: "GET CONNECTED",
                title: "Four steps on Claude web or desktop",
                subtitle: "No API keys or advanced OAuth settings required."
            )

            VStack(spacing: 12) {
                setupStep(
                    number: 1,
                    title: "Open Claude Settings",
                    detail: "In Claude, click your name at the bottom-left and choose Settings.",
                    imageName: "ClaudeSetupSettings",
                    imageMaxHeight: 210,
                    imageBackground: Color(
                        red: 34.0 / 255.0,
                        green: 34.0 / 255.0,
                        blue: 34.0 / 255.0
                    ),
                    imageLabel: "Claude account menu with Settings selected."
                )

                setupStep(
                    number: 2,
                    title: "Choose Connectors",
                    detail: "Under Customize, open Connectors, then click the plus button next to the Connectors heading.",
                    imageName: "ClaudeSetupConnectors",
                    imageMaxHeight: 140,
                    imageBackground: Color(
                        red: 26.0 / 255.0,
                        green: 26.0 / 255.0,
                        blue: 25.0 / 255.0
                    ),
                    imageLabel: "Claude Settings with Connectors selected under Customize."
                )

                setupStep(
                    number: 3,
                    title: "Add WagerProof as a custom connector",
                    detail: "Choose Add custom connector. Name it WagerProof, paste the URL below, leave Advanced settings empty, and click Add."
                ) {
                    endpointCard
                }

                setupStep(
                    number: 4,
                    title: "Connect your WagerProof account",
                    detail: "Click Connect, sign in with the same WagerProof email and password you use in the app, and approve read-only access."
                ) {
                    Label {
                        Text("Claude may show an unverified custom-connector warning. Confirm the URL ends in wagerproof-mcp.habib225.workers.dev/mcp before continuing.")
                            .font(.system(size: 12, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(Color.appPrimary)
                    }
                    .foregroundStyle(Color.appTextSecondary)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.appPrimary.opacity(0.09))
                    )
                }
            }

            Link(destination: claudeConnectorsURL) {
                HStack(spacing: 9) {
                    Image("ClaudeSymbol")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                    Text("Open Claude Connectors")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 14, weight: .bold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(accent)
                )
            }
            .accessibilityHint("Opens Claude's connector settings on the web.")

            Label {
                Text("On Claude Team or Enterprise, an Owner must add the custom web connector for the organization before members can connect their own accounts.")
                    .font(.system(size: 12, weight: .regular))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "person.2.badge.gearshape.fill")
                    .foregroundStyle(accent)
            }
            .foregroundStyle(Color.appTextSecondary)
            .padding(.horizontal, 4)
        }
    }

    private func setupStep(
        number: Int,
        title: String,
        detail: String,
        imageName: String,
        imageMaxHeight: CGFloat,
        imageBackground: Color,
        imageLabel: String
    ) -> some View {
        setupStep(number: number, title: title, detail: detail) {
            framedScreenshot(
                imageName,
                maxHeight: imageMaxHeight,
                background: imageBackground,
                label: imageLabel
            )
        }
    }

    private func setupStep<Supplement: View>(
        number: Int,
        title: String,
        detail: String,
        @ViewBuilder supplement: () -> Supplement
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 13) {
                Text("\(number)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(accent))

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                    Text(detail)
                        .font(AppFont.caption)
                        .foregroundStyle(Color.appTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            supplement()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.appSurfaceElevated)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.appBorder, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(title). \(detail)")
    }

    private func setupStep(number: Int, title: String, detail: String) -> some View {
        setupStep(number: number, title: title, detail: detail) {
            EmptyView()
        }
    }

    private func framedScreenshot(
        _ name: String,
        maxHeight: CGFloat,
        background: Color,
        label: String
    ) -> some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: maxHeight)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
            .accessibilityLabel(label)
    }

    private var endpointCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("NAME")
                        .font(.system(size: 10, weight: .bold))
                        .kerning(0.8)
                        .foregroundStyle(Color.appTextMuted)
                    Text("WagerProof")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                }
                Spacer(minLength: 8)
                Text("CUSTOM")
                    .font(.system(size: 9, weight: .bold))
                    .kerning(0.6)
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(accent.opacity(0.12), in: Capsule())
            }

            Button {
                copy(endpoint)
            } label: {
                HStack(spacing: 10) {
                    Text(endpoint)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.appTextPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 6)

                    Image(systemName: copiedValue == endpoint ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(copiedValue == endpoint ? Color.appPrimary : accent)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.appSurfaceMuted)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(copiedValue == endpoint ? Color.appPrimary.opacity(0.45) : Color.appBorder, lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copiedValue == endpoint ? "WagerProof MCP URL copied" : "Copy WagerProof MCP URL")
        }
    }

    // MARK: Examples

    private var useCasesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                eyebrow: "SEE IT IN ACTION",
                title: "A few things to try",
                subtitle: "Claude can combine your account history with WagerProof's public analytics."
            )

            chatMockup(
                caption: "Review your prediction agents",
                captionIcon: "person.2.wave.2",
                userText: "How have my agents performed over the last 30 days?",
                toolText: "WagerProof · checked your agents"
            ) {
                mockReply("I found three active agents. Here's the 30-day snapshot:")
                mockBullet(name: "Contrarian", meta: "18–12 · 60%")
                mockBullet(name: "NBA Specialist", meta: "14–11 · 56%")
                mockBullet(name: "Market Watcher", meta: "10–10 · 50%")
                mockReply("Want me to break down their most recent picks?")
            }

            chatMockup(
                caption: "Compare models with the market",
                captionIcon: "chart.line.uptrend.xyaxis",
                userText: "Where do WagerProof's NBA estimates differ most from prediction-market prices tonight?",
                toolText: "WagerProof · compared model and market"
            ) {
                mockReply("The largest probability gaps in the current slate are:")
                mockLine("Game A — model 64% · market 55%")
                mockLine("Game B — model 41% · market 49%")
                mockReply("These are model estimates, not guaranteed outcomes or betting advice.")
            }
        }
    }

    private func chatMockup<Reply: View>(
        caption: String,
        captionIcon: String,
        userText: String,
        toolText: String,
        @ViewBuilder reply: () -> Reply
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(caption, systemImage: captionIcon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
                .padding(.leading, 2)

            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Spacer(minLength: 44)
                    Text(userText)
                        .font(.system(size: 14.5))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color(hex: 0x2A2A28))
                        )
                }

                HStack(spacing: 7) {
                    Circle()
                        .fill(Color(hex: 0x9CCB7A))
                        .frame(width: 7, height: 7)
                    Text(toolText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.5))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.35))
                }

                VStack(alignment: .leading, spacing: 8) {
                    reply()
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(hex: 0x0F0F0F))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Example Claude chat. You ask: \(userText)")
        }
    }

    private func mockReply(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14.5, design: .serif))
            .foregroundStyle(Color.white.opacity(0.9))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func mockBullet(name: String, meta: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•")
                .font(.system(size: 15, weight: .bold, design: .serif))
                .foregroundStyle(accent)
            (
                Text(name).font(.system(size: 14.5, weight: .semibold, design: .serif))
                    + Text("   \(meta)")
                    .font(.system(size: 14.5, design: .serif))
                    .foregroundStyle(Color.white.opacity(0.5))
            )
            .foregroundStyle(Color.white.opacity(0.92))
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func mockLine(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•")
                .font(.system(size: 15, weight: .bold, design: .serif))
                .foregroundStyle(accent)
            Text(text)
                .font(.system(size: 14, design: .serif))
                .foregroundStyle(Color.white.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: Copyable prompts and permission boundary

    private var promptSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle(
                eyebrow: "TRY ASKING",
                title: "Start with one of these",
                subtitle: "Tap a prompt to copy it, then paste it into a Claude chat."
            )

            VStack(spacing: 10) {
                ForEach(examplePrompts, id: \.self) { prompt in
                    Button {
                        copy(prompt)
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "quote.opening")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(accent)
                                .padding(.top, 2)

                            Text(prompt)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Color.appTextPrimary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 4)

                            Image(systemName: copiedValue == prompt ? "checkmark.circle.fill" : "doc.on.doc")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(copiedValue == prompt ? Color.appPrimary : Color.appTextMuted)
                        }
                        .padding(15)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.appSurfaceElevated)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(
                                    copiedValue == prompt ? Color.appPrimary.opacity(0.45) : Color.appBorder,
                                    lineWidth: 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Copies this prompt.")
                }
            }
        }
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Read-only analytics", systemImage: "lock.shield.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.appTextPrimary)

            Text("Claude can retrieve your own agents, picks, follows, and community record when you ask. It can also read WagerProof's public model estimates, market prices, and editor analyses. It cannot create, change, or delete your data, and it cannot place a bet.")
                .font(AppFont.caption)
                .foregroundStyle(Color.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Label("Model estimates are informational, not betting advice or guaranteed outcomes.", systemImage: "exclamationmark.shield.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(accent)
                .padding(.top, 2)

            Label("Disconnect at any time in Claude's connector settings.", systemImage: "rectangle.portrait.and.arrow.right")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.appTextSecondary)
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(accent.opacity(0.10))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(accent.opacity(0.24), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func sectionTitle(eyebrow: String, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow)
                .font(.system(size: 10, weight: .bold))
                .kerning(1.1)
                .foregroundStyle(accent)
            Text(title)
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .foregroundStyle(Color.appTextPrimary)
            Text(subtitle)
                .font(AppFont.caption)
                .foregroundStyle(Color.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func copy(_ value: String) {
        UIPasteboard.general.string = value
        UINotificationFeedbackGenerator().notificationOccurred(.success)

        copyResetTask?.cancel()
        withAnimation(.easeInOut(duration: 0.18)) {
            copiedValue = value
        }

        copyResetTask = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled, copiedValue == value else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.18)) {
                    copiedValue = nil
                }
            }
        }
    }
}

// MARK: - Connect to AI

private enum AIAssistant: String, CaseIterable, Identifiable, Codable {
    case claude
    case chatgpt
    case muse

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT"
        case .muse: return "Muse"
        }
    }
    var markAsset: String {
        switch self {
        case .claude: return "ConnectorClaudeSymbol"
        case .chatgpt: return "ConnectorOpenAI"
        case .muse: return "MuseMark"
        }
    }

    var driftSymbols: [String] {
        switch self {
        case .claude:
            return ["sportscourt.fill", "sparkles", "text.bubble.fill", "chart.line.uptrend.xyaxis", "calendar",
                    "baseball.fill", "football.fill", "basketball.fill", "list.bullet", "wand.and.stars"]
        case .chatgpt:
            return ["text.bubble.fill", "sportscourt.fill", "chart.line.uptrend.xyaxis", "sparkles", "calendar",
                    "basketball.fill", "baseball.fill", "list.bullet", "football.fill", "wand.and.stars"]
        case .muse:
            return ["sparkles", "chart.line.uptrend.xyaxis", "sportscourt.fill", "calendar", "text.bubble.fill",
                    "football.fill", "list.bullet", "baseball.fill", "wand.and.stars", "basketball.fill"]
        }
    }

    var driftSeed: Double {
        switch self {
        case .claude: return 0.27
        case .chatgpt: return 0.73
        case .muse: return 0.51
        }
    }

    struct TilePalette {
        let gradient: [Color]
        let fade: Color
        let symbols: Color
        let title: Color
        let status: Color
        let pillFill: Color
        let pillInk: Color
        let stroke: Color
        let shadow: Color
    }

    func palette(for scheme: ColorScheme) -> TilePalette {
        switch (self, scheme) {
        case (.claude, .dark):
            let g = [Color(hex: 0x4D2D27), Color(hex: 0x9D4C3A), Color(hex: 0xD97757)]
            return TilePalette(gradient: g, fade: g[0], symbols: g[0],
                               title: .white, status: .white.opacity(0.9),
                               pillFill: .white.opacity(0.95), pillInk: Color(hex: 0x4D2D27),
                               stroke: .white.opacity(0.14), shadow: g[0].opacity(0.16))
        case (.chatgpt, .dark):
            let g = [Color(hex: 0x0D0F0E), Color(hex: 0x1F2321), Color(hex: 0x3A403D)]
            return TilePalette(gradient: g, fade: g[0], symbols: g[0],
                               title: .white, status: .white.opacity(0.9),
                               pillFill: .white.opacity(0.95), pillInk: Color(hex: 0x101211),
                               stroke: .white.opacity(0.14), shadow: g[0].opacity(0.16))
        case (.muse, .dark):
            let g = [Color(hex: 0x06163A), Color(hex: 0x0A2F86), Color(hex: 0x0064E0)]
            return TilePalette(gradient: g, fade: g[0], symbols: g[0],
                               title: .white, status: .white.opacity(0.9),
                               pillFill: .white.opacity(0.95), pillInk: Color(hex: 0x06163A),
                               stroke: .white.opacity(0.14), shadow: g[0].opacity(0.16))
        case (.claude, _):
            let g = [Color(hex: 0xFBF7F1), Color(hex: 0xF7E6D9), Color(hex: 0xF0C6AE)]
            return TilePalette(gradient: g, fade: g[0], symbols: Color(hex: 0xC4623F),
                               title: Color(hex: 0x3A2621), status: Color(hex: 0x6E5A52),
                               pillFill: Color(hex: 0xD97757), pillInk: .white,
                               stroke: .black.opacity(0.06), shadow: Color(hex: 0xD97757).opacity(0.14))
        case (.chatgpt, _):
            let g = [Color(hex: 0xFFFFFF), Color(hex: 0xF3F4F3), Color(hex: 0xE3E6E4)]
            return TilePalette(gradient: g, fade: g[0], symbols: Color(hex: 0x4A504D),
                               title: Color(hex: 0x0D0F0E), status: Color(hex: 0x5B605D),
                               pillFill: Color(hex: 0x0D0F0E), pillInk: .white,
                               stroke: .black.opacity(0.07), shadow: .black.opacity(0.08))
        case (.muse, _):
            let g = [Color(hex: 0xF7FAFF), Color(hex: 0xE8F1FF), Color(hex: 0xCFE2FF)]
            return TilePalette(gradient: g, fade: g[0], symbols: Color(hex: 0x1F6FE0),
                               title: Color(hex: 0x0A1A3A), status: Color(hex: 0x4A5A78),
                               pillFill: Color(hex: 0x0064E0), pillInk: .white,
                               stroke: .black.opacity(0.06), shadow: Color(hex: 0x0064E0).opacity(0.14))
        }
    }
    private var appScheme: String? {
        switch self {
        case .claude: return "claude://"
        case .chatgpt: return "chatgpt://"
        case .muse: return nil
        }
    }

    @MainActor
    var isAppInstalled: Bool {
        guard let appScheme, let url = URL(string: appScheme) else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    var setupKind: LocalizedStringKey { self == .muse ? "Muse sets it up" : "Custom connector" }

    static let endpoint = "https://wagerproof-mcp.habib225.workers.dev/mcp"
    var setup: String {
        switch self {
        case .claude: "https://claude.ai/settings/connectors"
        case .chatgpt: "https://chatgpt.com/plugins"
        case .muse: "https://muse.ai/chat"
        }
    }
    var instructions: String {
        switch self {
        case .claude: "On the web, open Connectors → + → Add custom connector. Name it WagerProof and paste the URL."
        case .chatgpt: "On the web, enable Developer mode in Settings. Open Plugins, press + and add WagerProof with this URL."
        case .muse: "Add WagerProof as a custom MCP connector using \(Self.endpoint) and show me how to sign in."
        }
    }
    var payload: String { self == .muse ? instructions : Self.endpoint }
    func chat(_ prompt: String) -> URL {
        let base = self == .claude ? "https://claude.ai/new" : self == .chatgpt ? "https://chatgpt.com/" : setup
        return URL(string: base)!.appending(queryItems: [.init(name: self == .muse ? "prompt" : "q", value: prompt)])
    }
}

private struct AssistantCards: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var connected = Set<AIAssistant>()
    @State private var pending: AIAssistant?
    @State private var checking: AIAssistant?
    @State private var unfinished: AIAssistant?
    @State private var removing: AIAssistant?
    @State private var message: String?
    @State private var selected = AIAssistant.claude
    @State private var sheet: Page?
    @State private var copied = false
    private enum Page: String, Identifiable {
        case setup = "Connect to AI", desktop = "Computer Setup", prompts = "What can I ask?", success = "Connected", guide = "Claude guide"
        var id: String { rawValue }
    }
    private let prompts = [
        "Use WagerProof to summarize my agents’ picks for today.",
        "Compare my WagerProof agents’ records over the last 30 days.",
        "Where do WagerProof’s models disagree most with today’s odds?"
    ]
    private var ordered: [AIAssistant] {
        AIAssistant.allCases.sorted { $0.isAppInstalled && !$1.isAppInstalled }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(ordered) { a in
                AIAssistantTile(assistant: a, isInstalled: a.isAppInstalled, isConnected: connected.contains(a),
                    isChecking: checking == a, isUnfinished: unfinished == a,
                    onConnect: { selected = a; sheet = .setup },
                    onTryIt: { selected = a; sheet = .prompts },
                    onDisconnect: { removing = a })
            }
            if connected.count < ordered.count {
                Label("Sign in with the same account you use for WagerProof.", systemImage: "person.crop.circle.badge.checkmark")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            HStack(spacing: 10) {
                action(.prompts, "text.bubble")
                action(.desktop, "laptopcomputer")
            }
        }
        .sheet(item: $sheet, onDismiss: { copied = false }) { page in
            if page == .guide { WagerproofClaudeConnectorGuideSheet() }
            else { details(page).presentationDetents(page == .success ? [.medium, .large] : [.large]) }
        }
        .confirmationDialog("Disconnect \(removing?.name ?? "") from WagerProof?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { a in
            Button("Disconnect", role: .destructive) { Task { await refresh(removing: a) } }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            let target = pending
            checking = target
            defer { checking = nil }
            for attempt in 0..<(target == nil ? 1 : 4) {
                if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
                guard !Task.isCancelled, await refresh() else { return }
                if let target, connected.contains(target) {
                    selected = target
                    pending = nil
                    unfinished = nil
                    sheet = .success
                    return
                }
            }
            unfinished = target
        }
    }

    private func action(_ page: Page, _ icon: String) -> some View {
        Button {
            selected = ordered.first { connected.contains($0) == (page == .prompts) } ?? ordered[0]
            sheet = page
        } label: {
            Label(page.rawValue, systemImage: icon).font(.footnote.bold()).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 44).background(.secondary.opacity(0.1), in: Capsule())
        }.buttonStyle(.plain)
    }

    private func details(_ page: Page) -> some View {
        NavigationStack {
            List {
                if page == .success {
                    HStack(spacing: 12) {
                        Image(selected.markAsset).resizable().scaledToFit().padding(9)
                            .frame(width: 44, height: 44)
                            .background(.white, in: RoundedRectangle(cornerRadius: 13))
                        Text("Connected to \(selected.name) 🎉").font(.title2.bold())
                    }
                    Text("\(selected.name) can now read your agents’ picks and records. Tap a prompt to try it.")
                } else {
                    Picker("Assistant", selection: $selected) {
                        ForEach(ordered) { Text($0.name).tag($0) }
                    }.pickerStyle(.segmented).onChange(of: selected) { copied = false }
                }
                if page == .prompts || page == .success {
                    Section("Try in \(selected.name)") {
                        ForEach(prompts, id: \.self) { prompt in
                            Button { launch(prompt) } label: { Label(prompt, systemImage: "arrow.up.right") }
                                .contextMenu { Button("Copy") { UIPasteboard.general.string = prompt } }
                        }
                    }
                    Text("Access is read-only. Hold a connected tile to disconnect.").font(.footnote)
                } else {
                    Section("1. Set up \(selected.name)") {
                        Text(selected == .muse ? "Paste this message into a new Muse chat and send it." : selected.instructions)
                        Text(selected.payload).font(.footnote.monospaced()).textSelection(.enabled)
                        Button(copied ? "Copied ✓" : selected == .muse ? "Copy prompt" : "Copy URL") {
                            UIPasteboard.general.string = selected.payload
                            copied = true
                        }
                    }
                    Section("2. Sign in and approve read-only access") {
                        Text("Use your WagerProof account, then return here to check the connection.")
                        Button("Copy and open \(selected.name) ↗") { launch(nil) }
                        ShareLink(item: "Connect WagerProof to \(selected.name)\n\(selected.setup)\n\(selected.instructions)\n\(selected == .muse ? "" : AIAssistant.endpoint)\nSign in with your WagerProof account and approve read-only access.", label: { Label("Share setup instructions", systemImage: "square.and.arrow.up") })
                        if selected == .claude { Button("View illustrated guide") { sheet = .guide } }
                        Link("More MCP clients", destination: URL(string: "https://wagerproof.bet/mcp")!)
                    }
                }
            }.navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { sheet = nil } }
        }
    }

    private func launch(_ prompt: String?) {
        let a = selected
        UIPasteboard.general.string = prompt ?? a.payload
        if prompt == nil { pending = a }
        sheet = nil
        openURL(prompt.map(a.chat) ?? (a == .muse ? a.chat(a.payload) : URL(string: a.setup)!))
    }

    @discardableResult
    private func refresh(removing: AIAssistant? = nil) async -> Bool {
        struct Result: Decodable { let providers: [String] }
        do {
            let session = try await MainSupabase.shared.client.auth.session
            var url = URL(string: "https://wagerproof-mcp.habib225.workers.dev/app/connections")!
            if let removing { url.append(path: removing.rawValue) }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.httpMethod = removing == nil ? "GET" : "DELETE"
            request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            try Task.checkCancellation()
            connected = Set(try JSONDecoder().decode(Result.self, from: data).providers.compactMap(AIAssistant.init(rawValue:)))
            if removing != nil { pending = nil }
            message = nil
            return true
        } catch {
            if !Task.isCancelled && (pending != nil || removing != nil) {
                message = removing == nil ? "Couldn’t verify the connection. Check in your AI app." : "Couldn’t disconnect. Please try again."
            }
            return false
        }
    }
}

private struct AIAssistantTile: View {
    let assistant: AIAssistant
    let isInstalled: Bool
    let isConnected: Bool
    let isChecking: Bool
    let isUnfinished: Bool
    let onConnect: () -> Void
    let onTryIt: () -> Void
    let onDisconnect: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var palette: AIAssistant.TilePalette { assistant.palette(for: colorScheme) }


    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    private var motionEnabled: Bool {
        !reduceMotion
    }

    var body: some View {
        Button(action: isConnected ? onTryIt : onConnect) {
            HStack(spacing: 12) {
                Image(assistant.markAsset)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.96))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.black.opacity(colorScheme == .dark ? 0 : 0.08), lineWidth: 1)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if isConnected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15, weight: .bold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color(hex: 0x2E9E5B))
                                .background(Circle().fill(.white).padding(2))
                                .offset(x: 5, y: 5)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(assistant.name)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.title)
                        .lineLimit(1)
                    statusLine
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                actionPill
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background {
                ZStack {
                    LinearGradient(colors: palette.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
                    OptionCardIconChrome(
                        primaryColor: palette.symbols,
                        symbols: assistant.driftSymbols,
                        seed: assistant.driftSeed,
                        speedFactor: 0.9,
                        yJitter: 0,
                        motionEnabled: motionEnabled
                    )
                    LinearGradient(
                        stops: [
                            .init(color: palette.fade, location: 0.0),
                            .init(color: palette.fade, location: 0.42),
                            .init(color: palette.fade.opacity(0), location: 1.0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
                .allowsHitTesting(false)
            }
            .clipShape(shape)
            .overlay(shape.stroke(palette.stroke, lineWidth: 1))
            .background {
                shape
                    .fill(palette.shadow)
                    .padding(.horizontal, 21)
                    .padding(.top, 6)
                    .offset(y: 7)
                    .blur(radius: 7)
                    .allowsHitTesting(false)
            }
            .contentShape(shape)
        }
        .buttonStyle(ConnectToAITileButtonStyle())
        .disabled(isChecking)
        .contextMenu {
            Button {
                onConnect()
            } label: {
                if assistant == .muse {
                    Label("Ask \(assistant.name) to connect", systemImage: "arrow.up.right.square")
                } else {
                    Label("Open \(assistant.name) setup", systemImage: "arrow.up.right.square")
                }
            }
            if isConnected {
                Button(role: .destructive) {
                    onDisconnect()
                } label: {
                    Label("Disconnect", systemImage: "xmark.circle")
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(isConnected
                           ? Text("Opens example prompts for \(assistant.name). Touch and hold to disconnect.")
                           : assistant == .muse
                             ? Text("Shows how to ask \(assistant.name) so it can connect WagerProof.")
                             : Text("Opens WagerProof's setup in \(assistant.name) to connect."))
    }

    private var statusLine: some View {
        HStack(spacing: 4) {
            if isChecking {
                ProgressView().controlSize(.mini).tint(palette.status)
                Text("Checking…")
            } else if isConnected {
                Image(systemName: "checkmark.circle.fill")
                Text("Connected")
            } else if isUnfinished {
                Image(systemName: "exclamationmark.circle.fill")
                Text("Not connected yet · tap to finish")
            } else if isInstalled {
                Image(systemName: "puzzlepiece.extension.fill")
                Text("App on this iPhone")
            } else {
                Image(systemName: "puzzlepiece.extension.fill")
                Text(assistant.setupKind)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(palette.status)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private var actionPill: some View {
        HStack(spacing: 5) {
            Text(isConnected ? "Try it" : "Connect")
            Image(systemName: isConnected ? "sparkles" : "arrow.up.right")
                .font(.system(size: 12, weight: .bold))
        }
        .font(.system(size: 14, weight: .bold))
        .foregroundStyle(palette.pillInk)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(palette.pillFill))
        .fixedSize()
        .opacity(isChecking ? 0.5 : 1)
    }

    private var accessibilityLabel: Text {
        if isConnected {
            return Text("\(assistant.name), connected.")
        }
        return Text("Connect WagerProof to \(assistant.name)")
    }
}

private struct ConnectToAITileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.94 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78),
                       value: configuration.isPressed)
    }
}
