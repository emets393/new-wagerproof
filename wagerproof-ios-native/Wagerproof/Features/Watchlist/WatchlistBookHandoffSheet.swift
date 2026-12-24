#if DEBUG
import SwiftUI
import UIKit
import WagerproofDesign
import WagerproofModels
import WagerproofStores

/// DEBUG proof of concept. Shows what a sportsbook link would hold, then opens it
/// only when tapped. It never sends a wager and never changes the Watchlist.
struct WatchlistBookHandoffSheet: View {
    enum Source: Identifiable {
        /// The counted picks as they were when the sheet opened, and how many saved picks are left out.
        case picks([WatchlistPick], leftOut: Int)
        /// Two real games from the sample, unrelated to anything saved.
        case linkTest

        var id: String {
            switch self {
            case .picks: return "picks"
            case .linkTest: return "linkTest"
            }
        }
    }

    let source: Source
    let sample: WatchlistBookSample?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @State private var book = WatchlistBook.preferred(SportsbookPreference.selectedBookKeys)
    @State private var status: String?

    var body: some View {
        // Refreshes so a game that starts, or a sample that expires, closes the link.
        TimelineView(.periodic(from: .now, by: 15)) { context in page(now: context.date) }
            .presentationDragIndicator(.visible)
            .onChange(of: book) { _, _ in status = nil }
    }

    private var isLinkTest: Bool { if case .linkTest = source { return true } else { return false } }

    private func handoff(now: Date) -> WatchlistHandoff? {
        guard let sample else { return nil }
        switch source {
        case .picks(let picks, _): return .review(picks, book: book, sample: sample, now: now)
        case .linkTest: return .linkTest(book: book, sample: sample, now: now)
        }
    }

    private func page(now: Date) -> some View {
        let handoff = handoff(now: now)
        return NavigationStack {
            List {
                about(now: now)
                Section {
                    Picker("Sportsbook", selection: $book) {
                        ForEach(WatchlistBook.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("watchlist.book.picker")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if let handoff { legs(handoff, now: now) }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.appSurface.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { footer(handoff) }
            .navigationTitle(isLinkTest ? (sample?.pricesOnly == true ? "Two-game price preview" : "Two-game link test") : "Review parlay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    // MARK: - Sections

    private func about(now: Date) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("Test build only", systemImage: "hammer").font(.subheadline.weight(.semibold))
                if isLinkTest {
                    Text("Compare two upcoming games without changing your Watchlist. These are test selections.")
                }
                if let date = sample?.capturedDate {
                    Text("Sample odds from \(HomeFeedFormat.timeLabel(date, now: .distantPast)). Not live odds.")
                }
            }
            .font(.footnote)
            .foregroundStyle(Color.appTextPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
        .listRowBackground(Color.appSurfaceElevated)
    }

    private func legs(_ handoff: WatchlistHandoff, now: Date) -> some View {
        Section {
            ForEach(handoff.legs) { leg in row(leg, now: now) }
        } header: {
            Text("\(handoff.legs.count) legs").textCase(nil)
        } footer: {
            if case .picks(_, let leftOut) = source, leftOut > 0 {
                Text("\(leftOut) other saved \(leftOut == 1 ? "pick isn’t" : "picks aren’t") counted, so \(leftOut == 1 ? "it isn’t" : "they aren’t") included.")
            }
        }
        .listRowBackground(Color.appSurfaceElevated)
    }

    private func row(_ leg: WatchlistHandoff.Leg, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(leg.title).font(.callout.weight(.semibold)).foregroundStyle(Color.appTextPrimary)
            Text([leg.context, leg.startsAt.map { HomeFeedFormat.timeLabel($0, now: now) }].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(Color.appTextSecondary)
            switch leg.result {
            case .success(let match):
                Label("\(book.name) sample: \(match.wording), \(HomeFeedFormat.price(match.price))", systemImage: "checkmark.circle")
                    .font(.footnote).foregroundStyle(Color.appTextPrimary)
                if let saved = leg.savedPrice {
                    Text(saved == match.price ? "Same price as your Watchlist"
                         : "Your Watchlist has \(HomeFeedFormat.price(saved)), so the price is different")
                        .font(.footnote)
                        .foregroundStyle(saved == match.price ? Color.appTextSecondary : warning)
                }
            case .failure(let problem):
                Label(problem.text(book), systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(warning)
                if let saved = leg.savedPrice {
                    Text("Your Watchlist has \(HomeFeedFormat.price(saved))").font(.footnote).foregroundStyle(Color.appTextSecondary)
                }
            }
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("watchlist.book.leg.\(leg.id)")
    }

    private func footer(_ handoff: WatchlistHandoff?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let handoff, let link = handoff.link {
                Text("Check every leg, line and price in \(book.name) before betting. Legs can be missing or changed. No wager amount is sent, and WagerProof can’t see what loads.")
                    .font(.footnote).foregroundStyle(Color.appTextPrimary)
                Button { open(link) } label: {
                    Text("Open \(handoff.legs.count) legs in \(book.name)").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.appPrimaryStrong)
                .accessibilityHint("Leaves WagerProof")
                .accessibilityIdentifier("watchlist.book.open")
                // Lets a tester tap the same link from Notes or Messages.
                Button("Copy link for testing", systemImage: "doc.on.doc") { copy(link) }
                    .font(.subheadline).frame(maxWidth: .infinity, minHeight: 34)
                    .accessibilityIdentifier("watchlist.book.copy")
            } else {
                Label(blocker(handoff), systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.medium)).foregroundStyle(warning)
                    .accessibilityIdentifier("watchlist.book.blocker")
            }
            if let status { Text(status).font(.footnote).foregroundStyle(Color.appTextSecondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 20).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private func blocker(_ handoff: WatchlistHandoff?) -> String {
        if let blocker = handoff?.blocker { return blocker }
        return sample == nil ? "This build has no sportsbook sample, or it can’t be read."
            : "The sample doesn’t have two upcoming \(book.name) games to test."
    }

    /// Amber is too light to read as text on a light background.
    private var warning: Color { colorScheme == .dark ? .appAccentAmber : Color(red: 0.6, green: 0.3, blue: 0) }

    // MARK: - Actions

    /// Checks again at the moment of the tap. Only the legs on screen may open.
    private func stillValid(_ link: WatchlistBookLink) -> Bool {
        if handoff(now: Date())?.link == link { return true }
        announce("Something changed since this was checked. Review the legs again.")
        return false
    }

    private func open(_ link: WatchlistBookLink) {
        guard stillValid(link) else { return }
        openURL(link.url) { accepted in
            announce(accepted ? "Link opened. Check that every leg loaded." : "The link couldn’t be opened.")
        }
    }

    private func copy(_ link: WatchlistBookLink) {
        guard stillValid(link) else { return }
        UIPasteboard.general.string = link.text
        announce("Link copied. Paste it into Notes and tap it there.")
    }

    private func announce(_ text: String) {
        status = text
        AccessibilityNotification.Announcement(text).post()
    }
}

extension WatchlistBookSample {
    /// Show the preview only while there are two upcoming games to compare.
    func offersLinkTest(now: Date) -> Bool {
        WatchlistBook.allCases.contains { WatchlistHandoff.linkTest(book: $0, sample: self, now: now) != nil }
    }
}
#endif
