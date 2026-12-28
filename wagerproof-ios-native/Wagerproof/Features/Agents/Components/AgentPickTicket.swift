import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

// =====================================================================
// AgentPickTicket — an agent pick rendered as a boarding-pass "ticket".
//
// Ported from Orbital Focus's MissionHistoryView boarding-pass system
// (the user's own app) and re-skinned for sports betting: the launch
// site → destination route becomes AWAY → HOME, the mission outcome
// becomes the pick result (WIN / LOSS / PUSH / PENDING), and the
// flight stamps become market / odds / units. The folder rolodex that
// holds these tickets lives in PickHistoryFolder.swift.
//
// Two sizes share the same cardstock + perforation geometry:
//   • AgentPickTicket          — the stacked/list ticket (folder + sheet)
//   • ExpandedAgentPickTicket  — the full pass shown when a ticket is tapped
// =====================================================================

// MARK: - Stack ticket

/// The compact boarding-pass ticket for a single pick. Geometry is FIXED so the
/// perforation notches always land on the tear line (content is uniform).
struct AgentPickTicket: View {
    let pick: AgentPick
    /// Agent brand tint — drives the units chip + confidence pill (the mission
    /// ticket used the crew-role color here).
    var accent: Color = .appPrimary
    /// Onboarding-reveal teaser mode: teams/date stay legible but the actual
    /// pick (market, odds, units, selection, confidence) blurs behind a lock —
    /// the user sees WHAT was generated without the details until they enter
    /// the app (where the paywall makes the ask).
    var teaserBlur: Bool = false

    static let height: CGFloat = 250
    static let notchY: CGFloat = 150

    private var status: PickTicketStatus { pick.ticketStatus }

    var body: some View {
        VStack(spacing: 0) {
            topSection
                .frame(height: Self.notchY)
            bottomSection
                .frame(height: Self.height - Self.notchY)
        }
        .frame(height: Self.height)
        .background {
            // clipShape trims the OUTER halves of the notch circles — the
            // even-odd rule fills them, which would otherwise read as bumps
            // sticking off the edges.
            PickTicketShape(notchY: Self.notchY)
                .fill(LinearGradient(colors: [Color(hex: 0x1D1D20), Color(hex: 0x151516)],
                                     startPoint: .top, endPoint: .bottom),
                      style: FillStyle(eoFill: true))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(.white.opacity(0.07), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(teaserBlur ? "\(pick.matchup), locked pick" : "\(pick.matchup), \(pick.pickSelection), \(status.text)")
        .accessibilityHint(teaserBlur ? "" : "Tap to expand the pick")
    }

    private var topSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(PickTicketFormat.gameDate(pick.gameDate))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.appTextSecondary)
                Spacer()
                Text(status.text)
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(0.6)
                    .foregroundStyle(status.color)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(status.color.opacity(0.16),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Spacer(minLength: 8)

            // The pick itself, promoted to the ticket's hero line: in the fanned
            // rolodex only the TOP of each ticket peeks out, so leading with the
            // selection (not the matchup) is what makes the pile scannable.
            // In teaser mode it blurs behind the lock — the matchup route below
            // stays legible so the game is still identifiable.
            Text(pick.pickSelection)
                .font(.system(size: 24, weight: .heavy))
                .foregroundStyle(Color.appTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .blur(radius: teaserBlur ? 6 : 0)
                .overlay { if teaserBlur { teaserLockChip } }

            Spacer(minLength: 8)

            // Matchup demoted beneath the pick — the team route stays for context
            // (which game) but no longer competes with the selection for the eye.
            PickRouteLineRow(pick: pick, codeSize: 22)

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .overlay(alignment: .bottom) {
            PickDashLine()
                .stroke(Color.white.opacity(0.16),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                .frame(height: 1)
                .padding(.horizontal, 18)
        }
    }

    private var bottomSection: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                PickTicketStamp(label: "Market", value: PickTicketFormat.market(pick), alignment: .leading)
                Spacer()
                PickTicketStamp(label: "Odds", value: pick.odds?.nonEmpty ?? "—", alignment: .center)
                Spacer()
                PickTicketStamp(label: "Units", value: PickTicketFormat.units(pick.units), alignment: .trailing)
            }

            // Confidence as a 5-dot meter — conviction read at a glance now that
            // the selection itself has moved up to the hero line.
            HStack(spacing: 8) {
                Text("CONFIDENCE")
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1)
                    .foregroundStyle(Color.appTextSecondary)
                Spacer()
                HStack(spacing: 4) {
                    ForEach(0..<5, id: \.self) { i in
                        Circle()
                            .fill(i < pick.confidence ? accent : Color.white.opacity(0.14))
                            .frame(width: 7, height: 7)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 14)
        // Teaser: the stub (market/odds/units/confidence) blurs unreadable; the
        // lock chip lives on the hero pick above. Clip so the blur doesn't smear
        // past the cardstock edges.
        .blur(radius: teaserBlur ? 6 : 0)
        .clipped()
    }

    /// The "Unlock in the app" chip overlaid on the blurred hero pick in teaser
    /// (onboarding-reveal) mode.
    private var teaserLockChip: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.fill")
                .font(.system(size: 11, weight: .bold))
            Text("Unlock in the app")
                .font(.system(size: 12, weight: .heavy))
                .tracking(0.3)
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color(hex: 0x151516).opacity(0.85)))
        .overlay(Capsule().strokeBorder(accent.opacity(0.5), lineWidth: 1))
    }
}

// MARK: - Expanded pass (tap a ticket)

/// Both single picks and parlays use this layout on screen and in shared images.
/// The audit action is only supplied to the interactive ticket.
struct AgentPlayTicket<Content: View>: View {
    let title: String
    let subtitle: String
    let status: PickTicketStatus
    let odds: String
    let stake: Double
    let confidence: Int
    let reasoning: PickReasoning
    let agent: TicketAgent
    /// Draws the matching ball behind the header. Nil when legs mix sports.
    let sport: AgentSport?
    let showsBranding: Bool
    /// A shared image keeps the reasons but drops every control.
    var forSharing = false
    var onFactor: ((PickFactor) -> Void)? = nil
    var onAudit: (() -> Void)? = nil
    var prop: PlayerPropRoute? = nil
    @ViewBuilder let content: Content

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(subtitle).foregroundStyle(Color.appTextSecondary)
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        Circle().fill(status.color).frame(width: 6, height: 6)
                        Text(status.text.capitalized).foregroundStyle(status.color)
                    }
                }
                .font(.caption.weight(.medium))
                Group {
                    if let prop, !forSharing {
                        NavigationLink { RoutedPlayerProp(route: prop) } label: {
                            Text(title) + Text(" ") + Text(Image(systemName: "chevron.right")).font(.subheadline)
                        }.buttonStyle(.plain)
                    } else {
                        Text(title)
                    }
                }
                    .font(.title.bold()).tracking(-0.6)
                    .fixedSize(horizontal: false, vertical: true)
                content
                Divider()
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
                layout {
                    metric("Odds") { Text(odds) }
                    metric("Rec. stake", highlight: true) { Text(PickTicketFormat.units(stake)) }
                    metric("Confidence") {
                        // Hidden digits keep the stars on the same line as the other two values.
                        Text("0").hidden().accessibilityHidden(true)
                            .frame(minWidth: 0)
                            .overlay(alignment: typeSize.isAccessibilitySize ? .leading : .center) {
                                ConfidenceStars(confidence: confidence).fixedSize()
                            }
                    }
                }
            }
            .padding(20)
            .background { if let sport { TicketSportMark(sport: sport) } }
            .background(LinearGradient(colors: [Color.appPrimary.opacity(0.09), .clear],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipped()

            // The notches stay on the tear line even when a pick wraps or a
            // parlay has many legs. Share renders the same variable-height view.
            PickDashLine()
                .stroke(.white.opacity(0.23), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                .frame(height: 1).padding(.horizontal, 17)
                .overlay {
                    HStack {
                        Circle().frame(width: 18, height: 18).offset(x: -9)
                        Spacer()
                        Circle().frame(width: 18, height: 18).offset(x: 9)
                    }.blendMode(.destinationOut)
                }

            VStack(alignment: .leading, spacing: 18) {
                TicketReasons(reasoning: reasoning, agent: agent, onFactor: onFactor, forSharing: forSharing)
                HStack {
                    if showsBranding { WagerproofTicketFooter() }
                    Spacer()
                    if let onAudit {
                        Button(action: onAudit) {
                            Label("Data audit", systemImage: "doc.text.magnifyingglass")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color.appTextSecondary)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, onAudit == nil ? 20 : 8)
        }
        .foregroundStyle(Color.appTextPrimary)
        .background(Color(hex: 0x1B1C1F))
        .compositingGroup()
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func metric(_ label: String, highlight: Bool = false, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: typeSize.isAccessibilitySize ? .leading : .center, spacing: 4) {
            value().font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(highlight ? Color.appPrimary : Color.appTextPrimary)
            Text(label).font(.caption).foregroundStyle(Color.appTextSecondary)
                .accessibilityLabel(label == "Rec. stake" ? "Recommended stake" : label)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .center)
        .accessibilityElement(children: .combine)
    }
}

struct ExpandedAgentPickTicket: View {
    let pick: AgentPick
    let reasoning: PickReasoning
    let agent: TicketAgent
    var forSharing = false
    var onFactor: ((PickFactor) -> Void)? = nil
    var onAudit: (() -> Void)? = nil
    var showsBranding = false

    var body: some View {
        AgentPlayTicket(title: pick.pickSelection,
                        subtitle: "\(pick.sport.label) · \(PickTicketFormat.market(pick)) · \(PickTicketFormat.gameDate(pick.gameDate))",
                        status: pick.ticketStatus, odds: pick.odds?.nonEmpty ?? "—", stake: pick.units,
                        confidence: pick.confidence, reasoning: reasoning, agent: agent, sport: pick.sport,
                        showsBranding: showsBranding, forSharing: forSharing, onFactor: onFactor, onAudit: onAudit,
                        prop: PlayerPropRoute(sport: pick.sport, game: pick.gameId, date: pick.gameDate, name: pick.propPlayer,
                                              market: pick.propMarket, line: pick.propLine, title: pick.pickSelection)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    if let teams = pick.awayHomeNames {
                        HStack(spacing: -7) {
                            PickTeamAvatar(visual: PickTicketFormat.teamVisual(teams.away, sport: pick.sport), size: 34)
                            PickTeamAvatar(visual: PickTicketFormat.teamVisual(teams.home, sport: pick.sport), size: 34)
                        }
                        .accessibilityHidden(true)
                    }
                    Text(pick.matchup).font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let result = pick.actualResult, !result.isEmpty {
                    Text(result).font(.subheadline.weight(.medium))
                }
            }
        }
    }
}

// MARK: - Branding footer

/// WagerProof logo + two-tone wordmark, shown at the bottom of a shareable pick
/// card so exported images carry the brand.
struct WagerproofTicketFooter: View {
    var body: some View {
        HStack(spacing: 7) {
            Image("WagerproofLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
            HStack(spacing: 0) {
                Text("Wager").foregroundStyle(Color.appTextPrimary.opacity(0.7))
                Text("Proof").foregroundStyle(Color(hex: 0x00E676))
            }
            .font(.system(size: 13, weight: .heavy))
        }
        .opacity(0.9)
    }
}

// MARK: - Shared ticket pieces

/// "🟦KC ·――🏈――· BUF🟥" — the route header both ticket sizes share. Each end
/// pairs the team's real abbreviation with a flat (non-glass) logo avatar disc;
/// the sport glyph rides the dashed route line between them.
struct PickRouteLineRow: View {
    let pick: AgentPick
    let codeSize: CGFloat
    /// Bumped after NBA/NCAAB identity tables load so the row redraws with
    /// real marks instead of the first-frame initials.
    @State private var identityEpoch = 0

    private var dotColor: Color { pick.ticketStatus.color }
    private var away: PickTeamVisual {
        _ = identityEpoch
        return PickTicketFormat.teamVisual(pick.awayHomeNames?.away ?? pick.matchup, sport: pick.sport)
    }
    private var home: PickTeamVisual {
        _ = identityEpoch
        return PickTicketFormat.teamVisual(pick.awayHomeNames?.home ?? "", sport: pick.sport)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            teamEnd(visual: away)
            routeLine
            teamEnd(visual: home)
        }
        .task {
            async let college: Void = CFBTeamsService.shared.ensureLoaded()
            async let basketball: Void = NCAABTeamIdentityService.shared.ensureLoaded()
            async let football: Void = NFLTeamsService.shared.ensureLoaded()
            _ = await (college, basketball, football)
            identityEpoch += 1
        }
    }

    /// Logo stacked ABOVE the abbreviation (rather than beside it) so the logo
    /// can be the prominent, larger element and the code reads as its label.
    @ViewBuilder
    private func teamEnd(visual: PickTeamVisual) -> some View {
        VStack(spacing: 4) {
            PickTeamAvatar(visual: visual, size: codeSize * 1.25)
            Text(visual.code)
                .font(.system(size: codeSize * 0.8, weight: .heavy, design: .rounded))
                .foregroundStyle(Color.appTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var routeLine: some View {
        HStack(spacing: 6) {
            Circle().fill(dotColor).frame(width: 6, height: 6)
            PickDashLine()
                .stroke(Color.white.opacity(0.22),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                .frame(height: 1)
            Image(systemName: pick.sport.sfSymbol)
                .font(.system(size: codeSize * 0.42, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
            PickDashLine()
                .stroke(Color.white.opacity(0.22),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                .frame(height: 1)
            Circle().fill(dotColor).frame(width: 6, height: 6)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Flat (non-glass) team logo avatar for the pick ticket — carries the ESPN
/// logo (MLB) or the abbreviation as fallback initials over a team-tinted
/// gradient disc, plus a faint contrast plate so a same-color logo never
/// vanishes into the disc.
///
/// Deliberately skips the `teamGlassDisc` treatment `GameRowCard` /
/// `PropPlayerCard` use — Pick History can render dozens of these at once
/// (folder peek + the full rolodex sheet), and real Liquid Glass per disc
/// is too much compositing cost multiplied across a long scrolling list.
struct PickTeamAvatar: View {
    let visual: PickTeamVisual
    var size: CGFloat = 28

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let plate = logoContrastPlate(for: visual.primary)
        ZStack {
            if let urlString = visual.logoURL, let url = URL(string: urlString) {
                // Share renders a fresh view synchronously. Reuse the decoded
                // team mark already shown on screen, falling back to initials offline.
                CachedAsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let img):
                        ZStack {
                            if let plate { Circle().fill(plate) }
                            img.resizable().scaledToFit()
                                .padding(plate != nil ? size * 0.07 : 0)
                        }
                    default:
                        initials
                    }
                }
                .frame(width: size * 0.82, height: size * 0.82)
                .clipShape(Circle())
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .background(
            Circle()
                .fill(Color.appSurfaceElevated)
                .overlay(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [visual.primary, visual.secondary],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .opacity(0.45)
                )
                .overlay(Circle().strokeBorder(Color.appSurfaceElevated, lineWidth: 1.5))
        )
    }

    private var initials: some View {
        Text(visual.code)
            .font(.system(size: size * 0.36, weight: .bold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    /// Same logic as `GameRowCard.logoContrastPlate` — drop a faint
    /// opposite-luminance wash behind a same-color logo so it stays legible.
    private func logoContrastPlate(for primary: Color) -> Color? {
        let lum = primary.relativeLuminance
        switch colorScheme {
        case .dark:
            return lum < 0.45 ? Color(white: 0.78).opacity(0.15) : nil
        default:
            return lum > 0.6 ? Color.black.opacity(0.55) : nil
        }
    }
}

struct PickTicketStamp: View {
    let label: String
    let value: String
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Color.appTextSecondary)
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.appTextPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

// MARK: - Status + formatting

struct PickTicketStatus {
    let text: String
    let color: Color
}

extension AgentPick {
    var ticketStatus: PickTicketStatus {
        switch result {
        case .won:     return PickTicketStatus(text: "WIN", color: .appWin)
        case .lost:    return PickTicketStatus(text: "LOSS", color: .appLoss)
        case .push:    return PickTicketStatus(text: "PUSH", color: .appPending)
        case .pending: return PickTicketStatus(text: "PENDING", color: .appTextSecondary)
        }
    }

    /// Away / home team names parsed from the matchup string (`Away @ Home`,
    /// `Away vs Home`, …). Returns nil when the matchup isn't a 2-team split.
    var awayHomeNames: (away: String, home: String)? {
        let parts = PickTicketFormat.splitMatchup(matchup)
        guard parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }

    @MainActor
    var ticketAwayCode: String {
        PickTicketFormat.teamCode(awayHomeNames?.away ?? matchup, sport: sport)
    }

    @MainActor
    var ticketHomeCode: String {
        PickTicketFormat.teamCode(awayHomeNames?.home ?? "", sport: sport)
    }
}

/// Pure formatting helpers shared by the ticket, folder, and sheet.
enum PickTicketFormat {
    static func gameDate(_ s: String) -> String {
        if s.isEmpty { return "Pending" }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        guard let date = df.date(from: s) else { return s }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if cal.isDateInTomorrow(date) { return "Tomorrow" }
        let out = DateFormatter()
        out.dateFormat = "MMM d, yyyy"
        return out.string(from: date)
    }

    /// Short market label for a stamp ("Spread", "Total", "ML", …).
    static func market(_ pick: AgentPick) -> String {
        let bt = pick.betType.lowercased()
        if bt.contains("moneyline") || bt == "ml" { return "Moneyline" }
        if bt.contains("spread") || bt.contains("runline") || bt.contains("run line") { return "Spread" }
        if bt.contains("team") && bt.contains("total") { return "Team total" }
        if bt.contains("total") || bt.contains("over") || bt.contains("under") { return "Total" }
        return pick.betType.isEmpty ? "Pick" : pick.betType.capitalized
    }

    static func units(_ u: Double) -> String {
        if u == u.rounded() { return String(format: "%.0fu", u) }
        return String(format: "%.1fu", u)
    }

    static func splitMatchup(_ matchup: String) -> [String] {
        let separators = [" @ ", " at ", " vs. ", " vs ", " v. ", " v "]
        for separator in separators {
            let parts = matchup.components(separatedBy: separator)
            if parts.count == 2 {
                return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        return []
    }

    /// Airport-code-style team abbreviation from the same registries game cards use.
    @MainActor
    static func teamCode(_ name: String, sport: AgentSport) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "—" }
        switch sport {
        case .mlb:
            if let info = MLBTeams.info(for: trimmed) { return info.team }
        case .nfl:
            return NFLTeamAssets.abbr(for: trimmed)
        case .cfb:
            return CFBTeamAssets.abbr(for: trimmed)
        case .nba:
            return NBATeams.abbreviation(for: trimmed)
        case .ncaab:
            if let code = NCAABTeamAssets.abbrev(for: trimmed), !code.isEmpty {
                return code.uppercased()
            }
            if let code = CFBTeamAssets.team(for: trimmed)?.abbr, !code.isEmpty {
                return code.uppercased()
            }
        }
        let words = trimmed.split(separator: " ").map(String.init)
        if words.count >= 2 {
            return words.prefix(3).compactMap(\.first).map(String.init).joined().uppercased()
        }
        return String(trimmed.prefix(3)).uppercased()
    }

    /// Full display identity for a team on a ticket: real abbreviation + logo +
    /// brand colors from the same registries as NFL/CFB/MLB game cards.
    @MainActor
    static func teamVisual(_ name: String, sport: AgentSport) -> PickTeamVisual {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let neutral = PickTeamVisual(
            code: "—",
            logoURL: nil,
            primary: Color(hex: 0x1F2937),
            secondary: Color(hex: 0x6B7280)
        )
        guard !trimmed.isEmpty else { return neutral }

        switch sport {
        case .mlb:
            if let logo = MLBTeams.logoUrl(for: trimmed) {
                let (primary, secondary) = MLBTeams.colors(for: trimmed)
                return PickTeamVisual(
                    code: MLBTeams.info(for: trimmed)?.team ?? trimmed.uppercased(),
                    logoURL: logo,
                    primary: Color(hex: Int(primary)),
                    secondary: Color(hex: Int(secondary))
                )
            }
        case .nfl:
            let colors = NFLTeamColors.colorPair(for: trimmed)
            return PickTeamVisual(
                code: NFLTeamAssets.abbr(for: trimmed),
                logoURL: NFLTeamAssets.logo(for: trimmed),
                primary: colors.primary,
                secondary: colors.secondary
            )
        case .cfb:
            let colors = CFBTeamColors.colorPair(for: trimmed)
            return PickTeamVisual(
                code: CFBTeamAssets.abbr(for: trimmed),
                logoURL: CFBTeamAssets.logo(for: trimmed),
                primary: colors.primary,
                secondary: colors.secondary
            )
        case .nba:
            let colors = NBATeams.colorPair(for: trimmed)
            return PickTeamVisual(
                code: NBATeams.abbreviation(for: trimmed),
                logoURL: NBATeams.logoURL(for: trimmed),
                primary: colors.primary,
                secondary: colors.secondary
            )
        case .ncaab:
            let colors = NCAABTeamColors.colorPair(for: trimmed)
            let mappedLogo = NCAABTeamAssets.logo(for: trimmed)
            let mappedCode = NCAABTeamAssets.abbrev(for: trimmed)
            let school = CFBTeamAssets.team(for: trimmed)
            return PickTeamVisual(
                code: (mappedCode?.isEmpty == false ? mappedCode : school?.abbr)?.uppercased()
                    ?? teamCode(trimmed, sport: sport),
                logoURL: mappedLogo ?? CFBTeamAssets.logo(for: trimmed),
                primary: colors.primary,
                secondary: colors.secondary
            )
        }

        return PickTeamVisual(
            code: teamCode(trimmed, sport: sport),
            logoURL: nil,
            primary: Color(hex: 0x1F2937),
            secondary: Color(hex: 0x6B7280)
        )
    }
}

/// Resolved display identity for one team on a pick ticket — see
/// `PickTicketFormat.teamVisual`.
struct PickTeamVisual {
    let code: String
    let logoURL: String?
    let primary: Color
    let secondary: Color
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Shapes

/// A boarding pass: rounded rect with circular notches punched into both edges
/// at the tear line. Even-odd fill cuts true holes, so the surface behind shows
/// through the notches.
struct PickTicketShape: Shape {
    let notchY: CGFloat
    var cornerRadius: CGFloat = 22
    var notchRadius: CGFloat = 9

    func path(in rect: CGRect) -> Path {
        var p = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
        p.addEllipse(in: CGRect(x: rect.minX - notchRadius, y: rect.minY + notchY - notchRadius,
                                width: notchRadius * 2, height: notchRadius * 2))
        p.addEllipse(in: CGRect(x: rect.maxX - notchRadius, y: rect.minY + notchY - notchRadius,
                                width: notchRadius * 2, height: notchRadius * 2))
        return p
    }
}

/// The folder's FRONT panel: a low brim on the left rising over a chamfer to a
/// raised tab on the right — the mirror of the back flap, so together they read
/// as an open manila folder.
struct PickFolderFrontShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 18          // top corner radius
        let rb: CGFloat = 26         // bottom corner radius
        let brimDrop: CGFloat = 26   // how far the left brim sits below the tab
        let chamferStart = rect.minX + rect.width * 0.46
        let chamferEnd = chamferStart + 34

        var p = Path()
        p.move(to: CGPoint(x: rect.minX + rb, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - rb),
                       control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + brimDrop + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY + brimDrop),
                       control: CGPoint(x: rect.minX, y: rect.minY + brimDrop))
        p.addLine(to: CGPoint(x: chamferStart, y: rect.minY + brimDrop))
        p.addLine(to: CGPoint(x: chamferEnd, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r),
                       control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - rb))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - rb, y: rect.maxY),
                       control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// The folder's back flap: a wide tab on the left, then a chamfer down to the
/// main edge — only its top sliver shows behind the tickets.
struct PickFolderTabShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 18
        let tabDrop: CGFloat = 30        // how far the right side sits below the tab
        let tabEnd = rect.minX + rect.width * 0.52
        let chamferEnd = tabEnd + 34

        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY),
                       control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: tabEnd, y: rect.minY))
        p.addLine(to: CGPoint(x: chamferEnd, y: rect.minY + tabDrop))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY + tabDrop))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + tabDrop + r),
                       control: CGPoint(x: rect.maxX, y: rect.minY + tabDrop))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// A 1-pt horizontal line — stroked with a dash style for perforations and
/// route lines.
struct PickDashLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}
