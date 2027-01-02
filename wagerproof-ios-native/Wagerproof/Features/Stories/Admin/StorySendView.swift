import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// The last screen before a story goes out: what the notification says, who
/// gets it, how it opens, then test it or send it. Sending publishes the story
/// and queues its notification in one database call, and cannot be undone.
/// See `.claude/docs/36_edge_stories.md`.
struct StorySendView: View {
    let storyId: UUID

    @State private var story: EdgeStory?
    @State private var audience: StoryAdminService.Audience?
    private let isPreview: Bool

    init(storyId: UUID) {
        self.storyId = storyId
        isPreview = false
    }

    #if DEBUG
    /// A filled-in screen for the `-storySendPreview` screenshot target. Loads nothing.
    init(preview story: EdgeStory, audience: StoryAdminService.Audience) {
        storyId = story.id
        isPreview = true
        _story = State(initialValue: story)
        _audience = State(initialValue: audience)
        // `-storySendEditing` opens the preview with the notification editor showing.
        if ProcessInfo.processInfo.arguments.contains("-storySendEditing") {
            _editing = State(initialValue: true)
            _draftTitle = State(initialValue: story.pushTitle ?? "")
            _draftBody = State(initialValue: story.pushBody ?? "")
        }
    }

    static var sample: StorySendView? {
        let story = #"{"id":"7B0B7C1E-5C0B-4F5E-9B43-0D6E6E7B8A11","situation":"agent_consensus","status":"ready","title":"Every agent betting this spread is on the Bucks","push_title":"🚨 28 agents. One side. Bucks tonight.","push_body":"Every agent betting this spread took Milwaukee +12.5, and our model agrees 🔥 See what they all spotted.","picks":[{"title":"Bucks Spread (+12.5)"}],"include_picks":true,"pick_access":"pro","target_subscription":"all","target_platforms":["ios","android"],"dramatic_intro":true,"intro_title":"Huge Edge"}"#
        let audience = #"{"users":395,"ios_users":394,"android_users":1}"#
        guard let s = try? JSONDecoder().decode(EdgeStory.self, from: Data(story.utf8)),
              let a = try? JSONDecoder().decode(StoryAdminService.Audience.self, from: Data(audience.utf8)) else { return nil }
        return StorySendView(preview: s, audience: a)
    }
    #endif
    @State private var busy: String?
    @State private var editing = false
    @State private var draftTitle = ""
    @State private var draftBody = ""
    @State private var notice: String?
    @State private var errorText: String?
    @State private var confirmSend = false
    @State private var confirmQuiet = false
    @State private var sent: StoryAdminService.SendResult?

    private var isPublished: Bool { story?.status == "published" || sent != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let story {
                    if isPublished { sentCard }
                    notification(story)
                    summary(story)
                    if !isPublished { actions(story) }
                    if let notice {
                        Text(notice).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.appPrimary)
                    }
                } else if errorText == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
                if let errorText {
                    Text(errorText).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.appAccentRed)
                }
            }
            .padding(18)
        }
        .background(Color.appSurface.ignoresSafeArea())
        .navigationTitle("Review and send")
        .navigationBarTitleDisplayMode(.inline)
        // Fresh every time: the Audience screen saves to the story, not to the
        // copy the chat is holding.
        .task { if !isPreview { await load() } }
        .confirmationDialog(sendQuestion, isPresented: $confirmSend, titleVisibility: .visible) {
            Button("Send now") { Task { await publish(notify: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This publishes the story and sends the notification. It cannot be undone.") }
        .confirmationDialog("Publish without a notification?", isPresented: $confirmQuiet, titleVisibility: .visible) {
            Button("Publish quietly") { Task { await publish(notify: false) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The story goes on the website and in the app. Nobody is notified.") }
    }

    private var sendQuestion: String {
        guard let audience else { return "Send this story?" }
        return "Send to \(audience.users) \(audience.users == 1 ? "person" : "people")?"
    }

    private var sentCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 26)).foregroundStyle(Color.appPrimary)
            VStack(alignment: .leading, spacing: 2) {
                Text(sent?.notified == false ? "Published" : "Sent").font(.system(size: 17, weight: .heavy))
                if let count = sent?.recipients, sent?.notified == true {
                    Text("Going out to \(count) \(count == 1 ? "phone" : "phones") now.")
                        .font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
                } else {
                    Text("This story is live.").font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color.appTextPrimary)
        .padding(16)
        .background(Color.appPrimary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.appPrimary))
    }

    /// Drawn the way it lands on a lock screen, because that is all most people
    /// see. The owner can rewrite both lines here; his wording is what sends.
    private func notification(_ story: EdgeStory) -> some View {
        card("THE NOTIFICATION") {
            if editing {
                field("HEADER", text: $draftTitle, limit: StoryAdminService.pushTitleMax, lines: 1...1, weight: .bold)
                field("MESSAGE", text: $draftBody, limit: StoryAdminService.pushBodyMax, lines: 2...6, weight: .regular)
                HStack(spacing: 10) {
                    Button("Cancel") { editing = false }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.appTextPrimary)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.appBorderStrong))
                    Button { Task { await saveText() } } label: {
                        Text(busy == "text" ? "Saving…" : "Save")
                            .font(.system(size: 15, weight: .heavy))
                            .foregroundStyle(Color(hex: 0x052E16))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color.appPrimary, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(busy != nil || draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || draftBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .buttonStyle(.plain)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 9).fill(Color.appPrimary).frame(width: 38, height: 38)
                        .overlay(Image(systemName: "bolt.fill").font(.system(size: 17, weight: .black)).foregroundStyle(.black))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("WagerProof").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.appTextSecondary)
                            Spacer()
                            Text("now").font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
                        }
                        Text(story.pushTitle ?? "No header yet").font(.system(size: 15, weight: .bold))
                        Text(story.pushBody ?? "").font(.system(size: 14)).lineSpacing(1)
                    }
                    .foregroundStyle(Color.appTextPrimary)
                }
                .padding(12)
                .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 16))
                if !isPublished {
                    Button {
                        draftTitle = story.pushTitle ?? ""
                        draftBody = story.pushBody ?? ""
                        editing = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "pencil").font(.system(size: 13, weight: .bold))
                            Text("Edit the header and message").font(.system(size: 14, weight: .bold))
                        }
                        .foregroundStyle(Color.appPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func field(_ title: String, text: Binding<String>, limit: Int, lines: ClosedRange<Int>, weight: Font.Weight) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 11, weight: .bold)).tracking(0.9).foregroundStyle(Color.appTextSecondary)
                Spacer()
                // The phone cuts a notification off past these lengths, so the count is live.
                Text("\(text.wrappedValue.count)/\(limit)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(text.wrappedValue.count >= limit ? Color.appAccentAmber : Color.appTextSecondary)
            }
            TextField("", text: text, axis: .vertical)
                .lineLimit(lines)
                .font(.system(size: 15, weight: weight))
                .foregroundStyle(Color.appTextPrimary)
                .padding(12)
                .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.appBorderStrong))
                .onChange(of: text.wrappedValue) { _, new in
                    if new.count > limit { text.wrappedValue = String(new.prefix(limit)) }
                }
        }
    }

    private func saveText() async {
        guard let current = story, busy == nil else { return }
        busy = "text"; errorText = nil; notice = nil
        defer { busy = nil }
        do {
            try await StoryAdminService.savePushText(storyId: current.id, title: draftTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                                                     body: draftBody.trimmingCharacters(in: .whitespacesAndNewlines))
            // Read it back: the screen shows what is stored, which is what sends.
            if !isPreview { await load() }
            editing = false
            notice = "Notification updated."
        } catch {
            errorText = "Not saved: \(error.localizedDescription)"
        }
    }

    private func summary(_ story: EdgeStory) -> some View {
        card("BEFORE IT GOES") {
            row("person.2.fill", "Who gets it", whoText(story))
            Divider().overlay(Color.appBorder)
            row("lock.fill", "The pick", pickText(story))
            Divider().overlay(Color.appBorder)
            row("sparkles", "How it opens", story.dramaticIntro ? "Intro: \"\(story.introTitle)\", then the story" : "Straight to the story")
            NavigationLink { StoryAudienceView(story: story) } label: {
                Text("Change these").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.appPrimary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }

    private func actions(_ story: EdgeStory) -> some View {
        VStack(spacing: 10) {
            button("Preview the story", icon: "eye", filled: false, tag: "preview") {
                await StoryPresenter.shared.open(id: story.id)
            }
            button("Send a test to my phone", icon: "iphone", filled: false, tag: "test") {
                let result = try await StoryAdminService.sendTest(storyId: story.id)
                notice = result.success == true ? "Test sent. Check your phone." : "No test sent: \(result.error ?? "no phone registered for this account")."
            }
            Button { confirmSend = true } label: {
                label("Send now", icon: "paperplane.fill", filled: true, working: busy == "send")
            }
            .buttonStyle(.plain)
            // Unsaved edits would not be what sends, so finish or cancel them first.
            .disabled(busy != nil || editing || story.pushTitle?.isEmpty != false)
            Button("Publish without a notification") { confirmQuiet = true }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
                .frame(minHeight: 44)
                .disabled(busy != nil)
        }
    }

    // MARK: Words

    private func whoText(_ story: EdgeStory) -> String {
        let who = story.targetSubscription == "pro" ? "Subscribers" : story.targetSubscription == "free" ? "Non-subscribers" : "Everyone"
        let phones = story.targetPlatforms.count == 2 ? "iPhone and Android" : story.targetPlatforms.first == "android" ? "Android only" : "iPhone only"
        guard let audience else { return "\(who) · \(phones)" }
        return "\(who) · \(phones) · \(audience.users) \(audience.users == 1 ? "person" : "people")"
    }

    private func pickText(_ story: EdgeStory) -> String {
        let titles = story.picks.compactMap(\.title)
        if titles.isEmpty || !story.includePicks { return "No pick: information only" }
        let who = story.pickAccess == "everyone" ? "everyone sees it" : "subscribers only"
        return "\(titles.joined(separator: ", ")) · \(who)"
    }

    // MARK: Work

    private func load() async {
        do {
            let fresh = try await StoryAdminService.fetchThread(storyId: storyId).story
            story = fresh
            audience = try? await StoryAdminService.audience(for: fresh)
        } catch {
            errorText = "Could not load the story: \(error.localizedDescription)"
        }
    }

    private func publish(notify: Bool) async {
        guard let story, busy == nil else { return }
        busy = "send"; errorText = nil; notice = nil
        defer { busy = nil }
        do {
            sent = try await StoryAdminService.publish(storyId: story.id, notify: notify)
        } catch {
            errorText = "Not sent: \(error.localizedDescription)"
        }
    }

    // MARK: Pieces

    private func button(_ title: String, icon: String, filled: Bool, tag: String, action: @escaping () async throws -> Void) -> some View {
        Button {
            guard busy == nil else { return }
            busy = tag; errorText = nil; notice = nil
            Task {
                defer { busy = nil }
                do { try await action() } catch { errorText = error.localizedDescription }
            }
        } label: { label(title, icon: icon, filled: filled, working: busy == tag) }
        .buttonStyle(.plain)
        .disabled(busy != nil)
    }

    private func label(_ title: String, icon: String, filled: Bool, working: Bool) -> some View {
        HStack(spacing: 8) {
            if working { ProgressView().tint(filled ? .black : Color.appTextPrimary) } else { Image(systemName: icon).font(.system(size: 15, weight: .bold)) }
            Text(title).font(.system(size: 16, weight: .heavy))
        }
        .foregroundStyle(filled ? Color(hex: 0x052E16) : Color.appTextPrimary)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(filled ? Color.appPrimary : Color.clear, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(filled ? Color.clear : Color.appBorderStrong))
    }

    private func row(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .bold)).foregroundStyle(Color.appPrimary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.appTextSecondary)
                Text(value).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.appTextPrimary)
            }
            Spacer(minLength: 0)
        }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 11, weight: .bold)).tracking(0.9).foregroundStyle(Color.appTextSecondary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.appBorder))
    }
}
