import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// Settings → "iOS Home Screen Widget": a swipeable gallery of the three
/// widgets, then the steps for adding one.
///
/// The previews are the widgets. `PicksWidgetCard`, `AgentsWidgetCard` and
/// `OutliersWidgetCard` compile into this app and into the widget extension, so
/// the two cannot drift apart. They draw what the placed widget would draw from
/// the same App Group data, or a labelled example when there is none yet.
///
/// DESIGN-NOTE: iOS gives apps no way to open its widget picker, so the button
/// opens instructions instead of pretending to add the widget.
struct IosWidgetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 0 is the intro. 1...3 are `GalleryWidget.allCases`.
    @State private var page = 0
    @State private var size = WidgetCardSize.medium

    init() {
        #if DEBUG
        if ScreenshotHarness.target == .iosWidget {
            let preview = UserDefaults.standard.integer(forKey: "widgetPreviewPage")
            _page = State(initialValue: min(3, max(0, preview)))
            let sample = UserDefaults.standard.string(forKey: "widgetPreviewSize")
            _size = State(initialValue: sample == "large" ? .large : sample == "small" ? .small : .medium)
        }
        #endif
    }
    @State private var content = GalleryContent.load()
    @State private var stepsFor: GalleryWidget?

    private let widgets = GalleryWidget.allCases
    private var current: GalleryWidget? { widgets.indices.contains(page - 1) ? widgets[page - 1] : nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    intro.tag(0)
                    ForEach(Array(widgets.enumerated()), id: \.element) { index, widget in
                        widgetPage(widget).tag(index + 1)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                pageDots
                    .padding(.vertical, Spacing.lg)

                ContinueCTAButton(
                    label: current == nil ? "See the widgets" : "How to add it",
                    tint: .appTextPrimary,
                    foreground: .appSurface
                ) {
                    if let current {
                        stepsFor = current
                    } else {
                        withAnimation(reduceMotion ? nil : .appStandard) { page = 1 }
                    }
                }
                .environment(\.solidContinueButton, true)
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.lg)
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .background(Color.appSurfaceMuted.ignoresSafeArea())
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .tint(Color.appTextPrimary)
                    .accessibilityLabel("Close")
                }
            }
        }
        .sensoryFeedback(.selection, trigger: page)
        .sheet(item: $stepsFor) { AddWidgetSteps(widget: $0) }
        // Data can land while the gallery is open, right after sign-in.
        .onChange(of: page) { _, _ in content = GalleryContent.load() }
    }

    // MARK: - Pages

    private var intro: some View {
        pageLayout(
            title: "WagerProof on your Home Screen",
            detail: "Three widgets: your picks, your agents, and the trends that stand out."
        ) {
            FloatingWidgets(content: content, isMoving: !reduceMotion && page == 0)
        } footer: {
            EmptyView()
        }
    }

    private func widgetPage(_ widget: GalleryWidget) -> some View {
        pageLayout(title: widget.title, detail: widget.detail) {
            FittedPreview(designSize: size.designSize) {
                WidgetPreviewCard(widget: widget, content: content, size: size)
            }
        } footer: {
            VStack(spacing: Spacing.md) {
                Text(content.caption(for: widget))
                    .font(AppFont.caption)
                    .foregroundStyle(Color.appTextSecondary)
                    .multilineTextAlignment(.center)
                Picker("Widget size", selection: $size) {
                    Text("Small").tag(WidgetCardSize.small)
                    Text("Medium").tag(WidgetCardSize.medium)
                    Text("Large").tag(WidgetCardSize.large)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 300)
            }
        }
    }

    private func pageLayout<Preview: View, Footer: View>(
        title: String, detail: String,
        @ViewBuilder preview: () -> Preview, @ViewBuilder footer: () -> Footer
    ) -> some View {
        VStack(spacing: Spacing.sm) {
            Text(title)
                .font(AppFont.title)
                .foregroundStyle(Color.appTextPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(AppFont.body)
                .foregroundStyle(Color.appTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
            preview()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, Spacing.lg)
            footer()
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, Spacing.xl)
    }

    private var pageDots: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(0...widgets.count, id: \.self) { index in
                Circle()
                    .fill(index == page ? Color.appTextPrimary : Color.appTextMuted.opacity(0.4))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page + 1) of \(widgets.count + 1)")
        // The dots are the VoiceOver way to page without the swipe.
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: page = min(page + 1, widgets.count)
            case .decrement: page = max(page - 1, 0)
            @unknown default: break
            }
        }
    }
}

// MARK: - Widgets and their data

private enum GalleryWidget: String, CaseIterable, Identifiable {
    case picks, agents, outliers

    var id: String { rawValue }

    /// Same words as each widget's `configurationDisplayName`, because the
    /// steps tell people to look for this name in the iOS picker.
    var title: String {
        switch self {
        case .picks: "Picks"
        case .agents: "Agents"
        case .outliers: "Outliers"
        }
    }

    var detail: String {
        switch self {
        case .picks: "The top of your Picks feed. Each pick leaves when its game starts."
        case .agents: "Record, units and the latest pick from up to three of your agents."
        case .outliers: "The strongest trends right now, or only the market you choose."
        }
    }
}

/// What the previews draw: the user's cached widget data, or an example.
private struct GalleryContent {
    let picks: PicksWidgetSnapshot?
    let agents: [TopAgentWidgetData]
    let market: OutliersWidgetMarketData?
    let access: WidgetAccess?
    let date: Date

    static func load() -> GalleryContent {
        let now = Date()
        #if DEBUG
        if ScreenshotHarness.target == .iosWidget {
            return GalleryContent(picks: nil, agents: [], market: nil, access: nil, date: now)
        }
        #endif
        let access = PicksWidgetCache.access()
        let payload = TopAgentsWidgetService.readPayload()
        let picks = PicksWidgetCache.picks().map { PicksWidgetSnapshot(items: $0.upcoming(at: now), updatedAt: $0.updatedAt) }
        // Data left from before a plan change is not shown on the widget either.
        return GalleryContent(
            picks: picks?.items.isEmpty == false ? picks : nil,
            agents: access?.agents == false ? [] : payload?.topAgentPicks ?? [],
            market: access?.outliers == false ? nil : payload?.outlierMarkets.first { !$0.upcoming(at: now).isEmpty },
            access: access,
            date: now
        )
    }

    func caption(for widget: GalleryWidget) -> String {
        switch widget {
        case .picks:
            if picks != nil { return "Showing your picks" }
            return access?.picks == false ? "Example. Model picks come with WagerProof Premium." : "Example"
        case .agents:
            if !agents.isEmpty { return "Showing your agents" }
            return access?.agents == false ? "Example. Agents come with WagerProof Pro." : "Example"
        case .outliers:
            if market != nil { return "Showing today’s outliers" }
            return access?.outliers == false ? "Example. Outliers come with WagerProof Premium Plus." : "Example"
        }
    }
}

// MARK: - Previews

/// The real widget view on a Home Screen sized card.
private struct WidgetPreviewCard: View {
    let widget: GalleryWidget
    let content: GalleryContent
    let size: WidgetCardSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WidgetCardSize.cornerRadius, style: .continuous)
        card
            .frame(width: size.designSize.width, height: size.designSize.height)
            .background(WidgetPalette.background)
            .clipShape(shape)
            .overlay(shape.strokeBorder(WidgetPalette.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
            // Rows are links on the Home Screen. Here they would close Settings.
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Preview of the \(widget.title) widget")
            .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder
    private var card: some View {
        switch widget {
        case .picks:
            PicksWidgetCard(
                items: content.picks?.items ?? WidgetSampleData.picks,
                updatedAt: content.picks?.updatedAt, date: content.date, size: size
            )
        case .agents:
            AgentsWidgetCard(
                agents: content.agents.isEmpty ? WidgetSampleData.topAgents : content.agents,
                date: content.date, size: size
            )
        case .outliers:
            let market = content.market ?? WidgetSampleData.outlierMarkets[0]
            OutliersWidgetCard(
                marketTitle: market.title, items: market.upcoming(at: content.date),
                updatedAt: market.updatedAt, date: content.date, size: size
            )
        }
    }
}

/// Scales a fixed-size preview down to the space there is, as one piece, so
/// text and spacing keep the proportions they have on the Home Screen.
private struct FittedPreview<Content: View>: View {
    let designSize: CGSize
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / designSize.width, proxy.size.height / designSize.height, 1.15)
            content
                .frame(width: designSize.width, height: designSize.height)
                .scaleEffect(max(scale, 0.1))
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

/// All three widgets drifting slowly. Still when Reduce Motion is on, and
/// paused while another page is showing.
private struct FloatingWidgets: View {
    let content: GalleryContent
    let isMoving: Bool

    private static let canvas = CGSize(width: 372, height: 400)

    var body: some View {
        FittedPreview(designSize: Self.canvas) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isMoving)) { timeline in
                let time = isMoving ? timeline.date.timeIntervalSinceReferenceDate : 0
                ZStack {
                    floating(.agents, .small, x: -90, y: -112, tilt: -4, phase: 0, time: time)
                    floating(.outliers, .small, x: 90, y: -84, tilt: 4, phase: 2.1, time: time)
                    floating(.picks, .medium, x: 0, y: 98, tilt: -1.5, phase: 4.2, time: time)
                }
                .frame(width: Self.canvas.width, height: Self.canvas.height)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Previews of the Picks, Agents and Outliers widgets")
        .accessibilityAddTraits(.isImage)
    }

    private func floating(
        _ widget: GalleryWidget, _ size: WidgetCardSize, x: CGFloat, y: CGFloat,
        tilt: Double, phase: Double, time: TimeInterval
    ) -> some View {
        // One rise and fall every eight seconds, each card out of step.
        let wave = isMoving ? sin(time * .pi / 4 + phase) : 0
        return WidgetPreviewCard(widget: widget, content: content, size: size)
            .rotation3DEffect(.degrees(wave * 5), axis: (x: 0.4, y: 1, z: 0), perspective: 0.6)
            .rotationEffect(.degrees(tilt))
            .offset(x: x, y: y + wave * 6)
    }
}

// MARK: - Steps

/// How to add the widget by hand, in the words iOS 18 and later use on screen.
private struct AddWidgetSteps: View {
    let widget: GalleryWidget
    @Environment(\.dismiss) private var dismiss

    private var steps: [String] {
        [
            "Touch and hold an empty spot on your Home Screen until the apps jiggle.",
            "Tap Edit in the top corner, then Add Widget.",
            "Search for WagerProof, then swipe to \(widget.title) in the size you want.",
            "Tap Add Widget, then Done."
        ]
    }

    private var notes: [String] {
        var notes = ["The widget updates when you open WagerProof."]
        if widget == .outliers {
            notes.insert("To follow one market, touch and hold the widget, tap Edit Widget and choose it.", at: 0)
        }
        return notes
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text("Add the \(widget.title) widget")
                    .font(AppFont.title)
                    .foregroundStyle(Color.appTextPrimary)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                            Text("\(index + 1)")
                                .font(AppFont.bodyEmphasized)
                                .monospacedDigit()
                                .foregroundStyle(Color.appTextSecondary)
                                .frame(width: 16, alignment: .leading)
                            Text(step)
                                .font(AppFont.body)
                                .foregroundStyle(Color.appTextPrimary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    ForEach(notes, id: \.self) { note in
                        Text(note)
                    }
                }
                .font(AppFont.caption)
                .foregroundStyle(Color.appTextSecondary)
                ContinueCTAButton(label: "Done", tint: .appTextPrimary, foreground: .appSurface) { dismiss() }
                    .environment(\.solidContinueButton, true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(Spacing.xl)
        }
        .background(Color.appSurface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
