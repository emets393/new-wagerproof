import SwiftUI
import WagerproofDesign

extension EnvironmentValues {
    @Entry var matchupBar = MatchupBarLayout()
    @Entry var matchupStripHidden: Binding<Bool> = .constant(false)
}

/// Generic swipeable carousel of a sport's game-detail pages — the shared engine
/// behind every sport's matchup detail (MLB/NFL/CFB/NBA/NCAAB wrappers).
///
/// The page CONTENT carousels (each page is transparent), while a SINGLE shared team-color glow sits fixed on
/// top (additive) so it doesn't swipe with the pages — it just re-tints smoothly
/// when the carousel settles on a new matchup. A floating Liquid Glass matchup
/// strip stays pinned at the bottom (replacing the tab bar) and updates to mark
/// which matchup you're on.
///
/// Safe areas: the whole thing bleeds to every edge (full-bleed glow, no toolbar
/// or home-indicator band); the real insets are read via `GeometryReader` and
/// handed to each page so the hero content clears the back button and the last
/// widget clears the strip.
///
/// Callers supply three closures:
///   - `teamColors`  → (away, home) glow colors for a game
///   - `chip`        → the bottom-strip chip for a game (and whether it's current)
///   - `page`        → the detail page for a game, given the top/bottom insets
struct GameDetailCarousel<G: Identifiable, Page: View, Chip: View>: View where G.ID: Hashable {
    let respectsHorizontalInsets: Bool
    let games: [G]
    var onClose: () -> Void = {}
    let teamColors: (G) -> (away: Color, home: Color)
    @ViewBuilder var chip: (_ game: G, _ isCurrent: Bool) -> Chip
    @ViewBuilder var page: (_ game: G, _ topInset: CGFloat, _ bottomInset: CGFloat) -> Page

    /// Set when the page was opened from one specific pick on Home.
    @Environment(\.matchupAccessory) private var accessory
    @Environment(\.dismiss) private var dismiss
    @State private var stripHidden = false
    @State private var selection: Int
    /// The game that was tapped. The accessory belongs to it and to no other.
    private let initialIndex: Int
    /// Center of the "built pages" window. Follows `selection`, but debounced so
    /// the newly-admitted page is constructed on idle rather than mid-swipe.
    @State private var windowCenter: Int
    @State private var windowTask: Task<Void, Never>?

    private let stripHeight: CGFloat = 44
    /// How many pages either side of `windowCenter` stay built. Radius 2 (not 1)
    /// so that even when `windowCenter` is one behind `selection` — the window
    /// covers `center±2`, and a paging TabView only moves one page per gesture —
    /// the page you're swiping toward is always already built. No blank pages.
    private let pageWindowRadius = 2
    /// Long enough that page construction lands after the paging animation
    /// settles, short enough that a fast second swipe still finds its page built.
    private let windowSettleDelay: Duration = .milliseconds(200)

    init(
        games: [G],
        initialGame: G,
        respectsHorizontalInsets: Bool = false,
        onClose: @escaping () -> Void = {},
        teamColors: @escaping (G) -> (away: Color, home: Color),
        @ViewBuilder chip: @escaping (_ game: G, _ isCurrent: Bool) -> Chip,
        @ViewBuilder page: @escaping (_ game: G, _ topInset: CGFloat, _ bottomInset: CGFloat) -> Page
    ) {
        self.games = games
        self.respectsHorizontalInsets = respectsHorizontalInsets
        self.onClose = onClose
        self.teamColors = teamColors
        self.chip = chip
        self.page = page
        let idx = games.firstIndex(where: { $0.id == initialGame.id }) ?? 0
        self.initialIndex = idx
        self._selection = State(initialValue: idx)
        self._windowCenter = State(initialValue: idx)
    }

    /// True when this page should be materialized. Everything outside the window
    /// renders as an empty placeholder that still carries its `.tag`, so the
    /// TabView's paging/index math is unchanged.
    private func isPageBuilt(_ idx: Int) -> Bool {
        abs(idx - windowCenter) <= pageWindowRadius
    }

    private var currentColors: (away: Color, home: Color) {
        guard games.indices.contains(selection) else { return (.clear, .clear) }
        return teamColors(games[selection])
    }

    var body: some View {
        let c = currentColors
        // Read the real safe-area insets so we can bleed the page fully to every
        // edge (full-bleed glow, no toolbar/home-indicator band) while still
        // insetting the hero content and the last widget by the exact amounts.
        GeometryReader { geo in
            let topInset = geo.safeAreaInsets.top
            let bottomInset = geo.safeAreaInsets.bottom
            // Duo portrait puts the system indicators to the right of the row.
            let widePortrait = geo.size.width >= 580 && geo.size.width < 760 && geo.size.height > geo.size.width
            // The opened display already insets the page below its top edge.
            // The front display puts status items in a side rail instead.
            let rowTop: CGFloat = widePortrait ? 0 : max(30, topInset + 2)
            let layout = MatchupBarLayout(height: rowTop + 52, leading: 72,
                                           trailing: widePortrait ? 212 : 16,
                                           goBack: { dismiss() })
            ZStack {
                // Full-bleed base behind the pages.
                Color.appSurface.ignoresSafeArea()

                // Single shared team glow, BEHIND the pages.
                //
                // It used to composite ABOVE the TabView with `.plusLighter`.
                // A non-normal blend mode makes the enclosing group
                // non-flattenable, so Core Animation had to render the entire
                // backdrop — two live pages and ~22 glass layers — into an
                // offscreen buffer and re-blend it every frame. That was the
                // single most expensive thing on this screen.
                //
                // Drawn over the opaque surface instead, with NO blend mode. On
                // the dark surface (0x0A0A0A) additive-over-black and
                // normal-over-that are near identical. The pages are
                // transparent (`transparentPage: true`), including their hero
                // band, so the glow remains continuous during a page swipe.
                //
                // Cross-FADES between two static aura layers (identity keyed on
                // `selection`) instead of animating awayColor/homeColor. The
                // blobs cache themselves in a `drawingGroup`; animating their
                // colors invalidated that cache, so a matchup change re-ran two
                // large blurred blobs on every frame of the 0.45s transition.
                // Opacity is a free GPU op on the already-rasterized textures.
                ZStack {
                    TeamAuraBackground(awayColor: c.away, homeColor: c.home, progress: 0, showBase: false)
                        .opacity(0.66)
                        .mask(alignment: .top) {
                            LinearGradient(colors: [.black, .black.opacity(0.85), .clear],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: 390)
                        }
                        .id(selection)
                        .transition(.opacity)
                }
                .animation(.smooth(duration: 0.45), value: selection)
                .ignoresSafeArea()
                .allowsHitTesting(false)

                // Pages carousel — transparent and bled to ALL edges, so the
                // paging TabView reserves no opaque band at the top (under the
                // nav bar) or bottom (home indicator). Each page insets its own
                // hero/content via the passed safe-area values instead.
                TabView(selection: $selection) {
                    ForEach(Array(games.enumerated()), id: \.element.id) { idx, game in
                        // Only a small window around the current page is built.
                        // A paging TabView keeps every page it's given resident,
                        // so building the whole slate meant N heavy detail sheets
                        // — and N `.task` data loads — constructed before the push
                        // animation even ran. Building purely on demand fixes that
                        // but reintroduces per-swipe hitching, because the page is
                        // constructed mid-gesture. The window gets both: neighbors
                        // are always ready before you can reach them, and the rest
                        // of the slate costs nothing.
                        if isPageBuilt(idx) {
                            page(
                                game,
                                // Pull the hero up to sit just clear of the back
                                // chevron rather than below the whole nav bar.
                                max(20, rowTop + 10),
                                // Clear the floating strip + the home indicator.
                                stripHeight + 24 + bottomInset
                                    + (idx == initialIndex && accessory != nil ? MatchupAccessory.height : 0)
                            )
                            .environment(\.matchupBar, layout)
                            .environment(\.matchupStripHidden, idx == selection ? $stripHidden : .constant(false))
                            .tag(idx)
                        } else {
                            Color.clear.tag(idx)
                        }
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea(edges: respectsHorizontalInsets ? .vertical : .all)

                if let accessory, selection == initialIndex {
                    VStack {
                        Spacer()
                        accessory.content
                            .padding(.horizontal, 14)
                            .padding(.bottom, (bottomInset > 0 ? bottomInset : 12) + (games.count > 1 ? stripHeight + 8 : 0))
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
                    .transition(.opacity)
                }

                // Floating matchup strip — fixed, never swipes; sits just above
                // the home indicator over the bled background.
                if games.count > 1 {
                    VStack {
                        Spacer()
                        matchupStrip
                            .background {
                                if respectsHorizontalInsets {
                                    LinearGradient(colors: [.clear, Color.appSurface, Color.appSurface],
                                        startPoint: .top, endPoint: .bottom)
                                        .padding(.horizontal, -16).padding(.top, -34).padding(.bottom, -32)
                                        .allowsHitTesting(false)
                                }
                            }
                            .offset(y: stripHidden ? stripHeight + bottomInset + 28 : 0)
                            .opacity(stripHidden ? 0 : 1)
                            .allowsHitTesting(!stripHidden)
                            .accessibilityHidden(stripHidden)
                            .animation(.easeOut(duration: 0.24), value: stripHidden)
                            .padding(.horizontal, 14)
                            .padding(.bottom, bottomInset > 0 ? bottomInset : 12)
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
                }
            }
        }
        // Landing on a new matchup is the big beat on this screen, so it gets the
        // heavy impact — the per-section ticks while scrolling a page are light by
        // comparison (see `WidgetCollapsingSection`). Fires when the page settles,
        // and equally when a strip chip is tapped, since both change the matchup.
        .sensoryFeedback(.impact(weight: .heavy), trigger: selection)
        // Recenter the built-pages window after the swipe settles, so admitting a
        // new page never constructs a detail sheet during the paging animation.
        .onChange(of: selection) { _, new in
            stripHidden = false
            windowTask?.cancel()
            windowTask = Task {
                try? await Task.sleep(for: windowSettleDelay)
                guard !Task.isCancelled else { return }
                windowCenter = new
            }
        }
        .onDisappear { windowTask?.cancel() }
        // Replace the app tab bar with the matchup strip on detail pages.
        .toolbar(.hidden, for: .tabBar)
        // Keep the system scroll-edge material off the compact odds.
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: - Liquid Glass matchup strip (fixed, never swipes)

    @ViewBuilder
    private var matchupStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                // Lazy: an eager HStack built every chip — two logo views each —
                // for the whole slate the moment the detail page opened.
                LazyHStack(spacing: 6) {
                    ForEach(Array(games.enumerated()), id: \.element.id) { idx, game in
                        chip(game, idx == selection)
                            .id(idx)
                            .contentShape(Capsule())
                            .onTapGesture {
                                // Set selection plainly — wrapping a paging
                                // TabView's programmatic selection in
                                // withAnimation while it's also driven by manual
                                // swipes desyncs the binding from the visible
                                // page (tapping then lands on the wrong game).
                                // The TabView animates the page change itself.
                                selection = idx
                            }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .frame(height: stripHeight)
            // The scroll view's default clip is rectangular, but the visible
            // strip is a capsule. Clip the moving chips to that same silhouette
            // so partial matchups never paint through the rounded end caps.
            .clipShape(Capsule())
            .liquidGlassBackground(in: Capsule())
            .onChange(of: selection) { _, new in
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(new, anchor: .center) }
            }
            .task { proxy.scrollTo(selection, anchor: .center) }
        }
    }
}

/// Default matchup-strip chip: away logo + "AWAY @ HOME" + home logo, in a
/// highlightable capsule. Sports pass their own logo view via `logo`.
struct CarouselMatchupChip<Logo: View>: View {
    let awayAbbr: String
    let homeAbbr: String
    let isCurrent: Bool
    @ViewBuilder var awayLogo: Logo
    @ViewBuilder var homeLogo: Logo

    init(
        awayAbbr: String,
        homeAbbr: String,
        isCurrent: Bool,
        @ViewBuilder awayLogo: () -> Logo,
        @ViewBuilder homeLogo: () -> Logo
    ) {
        self.awayAbbr = awayAbbr
        self.homeAbbr = homeAbbr
        self.isCurrent = isCurrent
        self.awayLogo = awayLogo()
        self.homeLogo = homeLogo()
    }

    var body: some View {
        HStack(spacing: 5) {
            awayLogo
            Text("\(awayAbbr) @ \(homeAbbr)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isCurrent ? Color.appTextPrimary : Color.appTextSecondary)
            homeLogo
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(isCurrent ? Color.appPrimary.opacity(0.20) : Color.clear))
        .overlay(Capsule().stroke(isCurrent ? Color.appPrimary.opacity(0.55) : Color.clear, lineWidth: 1))
        .opacity(isCurrent ? 1 : 0.7)
    }
}


// Read the scroll fraction only in these small presentation views. The market
// calculations and ticket lists don't need a new body on every scroll frame.
@MainActor @Observable
final class MatchupCollapse {
    var height: CGFloat = 210
    var distance: CGFloat = 0

    func progress(_ compactHeight: CGFloat) -> CGFloat {
        min(1, distance / max(60, height - compactHeight))
    }
}

private struct ExpandedMatchup<Header: View>: View {
    let header: Header
    let collapse: MatchupCollapse
    let compactHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let p = collapse.progress(compactHeight)
        let fade = min(1, max(0, (p - 0.15) / 0.58))
        header
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { collapse.height = $0 }
            .scaleEffect(reduced ? 1 : 1 - 0.26 * p)
            .offset(y: reduced ? 0 : 0.36 * p * (collapse.height - compactHeight))
            .opacity(1 - fade)
            .allowsHitTesting(p < 0.55)
            .accessibilityHidden(p >= 0.55)
    }
}

struct MatchupBarLayout {
    var height: CGFloat = 54
    var leading: CGFloat = 16
    var trailing: CGFloat = 16
    var goBack: (@MainActor () -> Void)?
}

private struct CompactMatchup<Bar: View>: View {
    @Environment(\.matchupBar) private var layout
    let bar: Bar
    let collapse: MatchupCollapse
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    @ViewBuilder private var inlineBack: some View {
        let button = Button { layout.goBack?() } label: {
            Image(systemName: "chevron.backward").font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
        }.accessibilityLabel("Back").tint(Color.primary)
        if #available(iOS 26, *) {
            button.buttonStyle(.plain).glassEffect(.regular.interactive(), in: Circle())
        } else {
            button.buttonStyle(.plain).background(.regularMaterial, in: Circle())
        }
    }

    var body: some View {
        let p = collapse.progress(height)
        let fade = min(1, max(0, (p - 0.46) / 0.5))
        HStack(spacing: 0) {
            if layout.goBack != nil {
                inlineBack.padding(.leading, 14).frame(width: layout.leading, alignment: .leading)
            }
            bar
                .frame(maxWidth: 570)
                .frame(maxWidth: .infinity)
                .padding(.leading, layout.goBack == nil ? layout.leading : 0)
                .padding(.trailing, layout.trailing)
                .scaleEffect(reduced ? 1 : 1.08 - 0.08 * p)
                .offset(y: reduced ? 0 : 26 * (1 - p))
                .opacity(fade)
                .allowsHitTesting(p >= 0.55)
                .accessibilityHidden(p < 0.55)
        }
        .frame(height: 52)
        .padding(.top, height - 52)
    }
}

private struct MatchupEdges: View {
    let collapse: MatchupCollapse
    let height: CGFloat
    var body: some View {
        let p = max(0, (collapse.progress(height) - 0.55) / 0.45)
        VStack(spacing: 0) {
            Color.clear.frame(height: p * height)
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 22 * p)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 24)
        }
    }
}

extension View {
    func expandedMatchup(_ collapse: MatchupCollapse, height: CGFloat) -> some View {
        ExpandedMatchup(header: self, collapse: collapse, compactHeight: height)
    }

    @ViewBuilder private var matchupScrollEdges: some View {
        if #available(iOS 26, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }

    func compactMatchup<Bar: View>(_ collapse: MatchupCollapse, height: CGFloat,
                                   @ViewBuilder bar: () -> Bar) -> some View {
        matchupScrollEdges.onScrollGeometryChange(for: CGFloat.self) { geometry in
            min(480, max(0, geometry.contentOffset.y + geometry.contentInsets.top))
        } action: { _, y in collapse.distance = y }
        .mask { MatchupEdges(collapse: collapse, height: height) }
        .overlay(alignment: .top) { CompactMatchup(bar: bar(), collapse: collapse, height: height) }
    }

    /// An illuminated upper edge behind the heading, fading to the shared
    /// page surface. The labels themselves stay at full contrast.
    func matchupSurface(top: CGFloat = 38, bottom: CGFloat = 44) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 19)
            .background(alignment: .top) {
                LinearGradient(stops: [
                    .init(color: Color.primary.opacity(0.115), location: 0),
                    .init(color: Color.primary.opacity(0.066), location: 0.32),
                    .init(color: Color.primary.opacity(0), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                .frame(maxHeight: 188)
                .overlay {
                    RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.primary.opacity(0.17), .clear],
                            startPoint: .top, endPoint: .center), lineWidth: 0.6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                .padding(.horizontal, -9)
                .allowsHitTesting(false)
            }
            .padding(.top, max(0, top - 19))
            .padding(.bottom, bottom)
    }
}


/// Keep the surrounding caption size while using the app wordmark colors.
struct MatchupMarkerLabel: View {
    let model: Bool
    var body: some View {
        if model {
            HStack(spacing: 0) {
                Text("Wager").foregroundStyle(Color.appTextPrimary)
                Text("Proof").foregroundStyle(Color(hex: 0x00E676))
            }
            .fontWeight(.heavy)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("WagerProof")
        } else {
            Text("Vegas").foregroundStyle(.secondary)
        }
    }
}
