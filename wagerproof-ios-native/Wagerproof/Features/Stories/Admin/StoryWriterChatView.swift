import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// The owner's back-and-forth with the writer. Each reply produces a whole new
/// draft; earlier drafts stay in the thread and any of them can be made the
/// current one. See `.claude/docs/36_edge_stories.md`.
struct StoryWriterChatView: View {
    @State private var thread: StoryThread
    @State private var reply = ""
    @State private var isSending = false
    @State private var errorText: String?
    @FocusState private var replyFocused: Bool

    init(thread: StoryThread) {
        _thread = State(initialValue: thread)
    }

    /// The draft the story carries now: normally the newest, or an earlier one
    /// the owner picked with "Use this one".
    private var currentDraftId: UUID? {
        let drafts = thread.messages.filter { $0.draft != nil }
        // Body-only edits can leave both headline and notification unchanged.
        let saved = thread.story.blocks?.first { $0.type == "article" }?.sections
        let excerpt = thread.story.blocks?.first { $0.type == "read" }?.paragraphs
        return drafts.last { message in
            guard let draft = message.draft, draft.headline == thread.story.title,
                  draft.pushBody == thread.story.pushBody else { return false }
            if let saved { return draft.article == saved }
            return excerpt == nil || draft.read == excerpt
        }?.id ?? drafts.last?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(thread.messages) { message in
                        if message.isOwner {
                            ownerBubble(message.body ?? "")
                        } else if let draft = message.draft {
                            draftCard(draft, message: message)
                        }
                    }
                    if isSending {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Writing…").font(.system(size: 13)).foregroundStyle(Color.appTextSecondary)
                        }
                    }
                    if !thread.warnings.isEmpty { warningsCard }
                    if let errorText {
                        Text(errorText).font(.system(size: 13)).foregroundStyle(Color.appAccentRed)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .onChange(of: thread.messages.count) { _, _ in
                withAnimation { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .background(Color.appSurface.ignoresSafeArea())
        .navigationTitle(StorySituation.label(thread.story.situation))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { composer }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // Review and send is where the audience settings live now, so
                // there is one path to sending and it always shows them first.
                NavigationLink("Review & send") {
                    StorySendView(storyId: thread.story.id)
                }
                .font(.system(size: 15, weight: .bold))
                .tint(Color.appPrimary)
            }
        }
    }

    private func ownerBubble(_ text: String) -> some View {
        HStack {
            Spacer(minLength: 40)
            Text(text)
                .font(.system(size: 14.5))
                .foregroundStyle(Color.appTextPrimary)
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
                .background(Color.appPrimary.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.appPrimary))
        }
    }

    private func draftCard(_ draft: StoryDraft, message: StoryMessage) -> some View {
        let isCurrent = message.id == currentDraftId
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isCurrent ? "CURRENT DRAFT" : "EARLIER DRAFT")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(isCurrent ? Color.appPrimary : Color.appTextSecondary)
                Spacer()
                if !isCurrent {
                    Button("Use this one") { Task { await use(message) } }
                        .font(.system(size: 13, weight: .bold))
                        .tint(Color.appPrimary)
                        .frame(minHeight: 44)
                }
            }
            Text(draft.headline)
                .font(.system(size: 18, weight: .heavy))
                .foregroundStyle(Color.appTextPrimary)
                .fixedSize(horizontal: false, vertical: true)

            // The notification exactly as it will arrive.
            VStack(alignment: .leading, spacing: 3) {
                Text(draft.pushTitle).font(.system(size: 14, weight: .bold)).foregroundStyle(Color.appTextPrimary)
                Text(draft.pushBody).font(.system(size: 13)).foregroundStyle(Color.appTextPrimary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 14))

            ForEach(Array(draft.readerSections.enumerated()), id: \.offset) { _, section in
                if !section.heading.isEmpty {
                    Text(section.heading).font(.headline).foregroundStyle(Color.appTextPrimary)
                }
                ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.appTextPrimary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let teaser = draft.teaser, !teaser.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("PUBLIC TEASER")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(Color.appTextSecondary)
                    Text(teaser).font(.system(size: 13.5)).foregroundStyle(Color.appTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.appBorderStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            }
            if !draft.note.isEmpty {
                Text(draft.note).font(.system(size: 12)).foregroundStyle(Color.appTextSecondary)
            }
        }
        .padding(14)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(isCurrent ? Color.appPrimary.opacity(0.5) : Color.appBorder))
    }

    // What the number check still objects to. Shown, never hidden: the owner decides.
    private var warningsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CHECK BEFORE SENDING")
                .font(.system(size: 11, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(Color.appAccentAmber)
            ForEach(thread.warnings, id: \.self) { warning in
                Text(warning).font(.system(size: 13)).foregroundStyle(Color.appTextPrimary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.appAccentAmber.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.appAccentAmber))
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Tell the writer what to change", text: $reply, axis: .vertical)
                .lineLimit(1...5)
                .font(.system(size: 15))
                .foregroundStyle(Color.appTextPrimary)
                .focused($replyFocused)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.appBorderStrong))
            Button {
                Task { await send() }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(Color.appSurface)
                    .frame(width: 44, height: 44)
                    .background(canSend ? Color.appPrimary : Color.appBorderStrong, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("Send to the writer")
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color.appSurfaceElevated)
    }

    private var canSend: Bool {
        !isSending && !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() async {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSending = true
        defer { isSending = false }
        do {
            thread = try await StoryAdminService.reply(storyId: thread.story.id, message: text)
            reply = ""
            errorText = nil
        } catch {
            // Keep what they typed so a failed call costs nothing.
            errorText = error.localizedDescription
        }
    }

    private func use(_ message: StoryMessage) async {
        do {
            thread = try await StoryAdminService.useDraft(storyId: thread.story.id, messageId: message.id)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}
