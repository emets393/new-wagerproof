import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// Who gets this story, and who gets its pick. The story page is also a public
/// web page, so "subscribers only" is enforced by the database (`get_story`),
/// not by the app hiding it. See `.claude/docs/36_edge_stories.md`.
struct StoryAudienceView: View {
    @State private var story: EdgeStory
    @State private var isSaving = false
    @State private var saved = false
    @State private var errorText: String?

    init(story: EdgeStory) {
        _story = State(initialValue: story)
    }

    private var pickTitles: [String] { story.picks.compactMap(\.title) }
    private var hasPick: Bool { !pickTitles.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                pickCard
                card("HOW IT OPENS") {
                    toggleRow("Dramatic intro", isOn: $story.dramaticIntro)
                    Text(story.dramaticIntro
                         ? "Tapping the alert plays the hold-to-open animation, then the story. Save it for big plays."
                         : "Tapping the alert opens the story straight away.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.appTextSecondary)
                    if story.dramaticIntro {
                        Divider().overlay(Color.appBorder)
                        Text("WHAT IT SAYS")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.9)
                            .foregroundStyle(Color.appTextSecondary)
                        TextField("Big Play", text: $story.introTitle)
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundStyle(Color.appTextPrimary)
                            .textInputAutocapitalization(.words)
                            .padding(12)
                            .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.appBorderStrong))
                            .onChange(of: story.introTitle) { _, new in
                                // Set in very large type, so it has to stay short.
                                if new.count > 24 { story.introTitle = String(new.prefix(24)) }
                            }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(["Big Play", "Huge Edge", "Major Insight", "Sharp Alert", "Lock In"], id: \.self) { phrase in
                                    Button(phrase) { story.introTitle = phrase }
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color.appTextPrimary)
                                        .padding(.horizontal, 12)
                                        .frame(height: 36)
                                        .background(story.introTitle == phrase ? Color.appPrimary.opacity(0.16) : .clear, in: Capsule())
                                        .overlay(Capsule().stroke(story.introTitle == phrase ? Color.appPrimary : Color.appBorderStrong))
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                card("WHO GETS THE ALERT") {
                    choice("Everyone", "Subscribers and free users", story.targetSubscription == "all") { story.targetSubscription = "all" }
                    choice("Subscribers only", "Free users are not notified", story.targetSubscription == "pro") { story.targetSubscription = "pro" }
                    choice("Free users only", "Use it to show them what they are missing", story.targetSubscription == "free") { story.targetSubscription = "free" }
                }
                card("WHICH PHONES") {
                    toggleRow("iPhone", isOn: platform("ios"))
                    toggleRow("Android", isOn: platform("android"))
                }
                if let errorText {
                    Text(errorText).font(.system(size: 13)).foregroundStyle(Color.appAccentRed)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .background(Color.appSurface.ignoresSafeArea())
        .navigationTitle("Audience")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await save() }
            } label: {
                Text(isSaving ? "Saving…" : saved ? "Saved" : "Save")
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(Color.appSurface)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Color.appPrimary, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(Color.appSurfaceElevated)
        }
        .onChange(of: story) { _, _ in saved = false }
    }

    @ViewBuilder
    private var pickCard: some View {
        if hasPick {
            card("THE PICK") {
                ForEach(pickTitles, id: \.self) { title in
                    Text(title).font(.system(size: 16, weight: .heavy)).foregroundStyle(Color.appTextPrimary)
                }
                toggleRow("Include the pick in this story", isOn: $story.includePicks)
                if story.includePicks {
                    Divider().overlay(Color.appBorder)
                    choice("Subscribers only", "Everyone else sees the headline and the teaser", story.pickAccess == "pro") { story.pickAccess = "pro" }
                    choice("Give it to everyone", "The pick is public, on the web page too", story.pickAccess == "everyone") { story.pickAccess = "everyone" }
                } else {
                    Text("This goes out as information only. No pick is shown and there is no Save pick button.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.appTextSecondary)
                }
            }
        } else {
            card("THE PICK") {
                Text("This story has no pick. It goes out as information only, and everyone who gets it can read all of it.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.appTextPrimary)
            }
        }
    }

    private func platform(_ name: String) -> Binding<Bool> {
        Binding(
            get: { story.targetPlatforms.contains(name) },
            set: { on in
                // The database refuses a story aimed at no phones, so the last one stays on.
                if on { if !story.targetPlatforms.contains(name) { story.targetPlatforms.append(name) } }
                else if story.targetPlatforms.count > 1 { story.targetPlatforms.removeAll { $0 == name } }
            }
        )
    }

    private func choice(_ title: String, _ detail: String, _ selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 21))
                    .foregroundStyle(selected ? Color.appPrimary : Color.appBorderStrong)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(Color.appTextPrimary)
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(Color.appTextSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.appTextPrimary)
        }
        .tint(Color.appPrimary)
        .frame(minHeight: 44)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(Color.appTextSecondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.appBorder))
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await StoryAdminService.saveAudience(story)
            saved = true
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}
