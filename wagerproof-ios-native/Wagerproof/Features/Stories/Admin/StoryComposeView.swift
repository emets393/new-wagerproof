import SwiftUI
import WagerproofDesign
import WagerproofModels
import WagerproofServices

/// The owner writes a story from scratch, with no trigger behind it. Two ways
/// out: send his words exactly as typed, or hand them to the writer as notes
/// and edit the draft in the usual chat. A pick is optional; without one the
/// story is information only. See `.claude/docs/36_edge_stories.md`.
struct StoryComposeView: View {
    @State private var headline = ""
    @State private var text = ""
    @State private var pick = ""
    @State private var busy: String?
    @State private var errorText: String?
    @State private var readyStory: UUID?
    @State private var thread: StoryThread?

    private var trimmedPick: String? {
        let p = pick.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? nil : p
    }
    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var hasHeadline: Bool { !headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                card("HEADLINE") {
                    TextField("Why the Celtics are a different team at home", text: $headline, axis: .vertical)
                        .lineLimit(1...3)
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(Color.appTextPrimary)
                        .modifier(FieldBox())
                }
                card("THE STORY") {
                    TextField("Write it the way you want it read. Leave a blank line between paragraphs.", text: $text, axis: .vertical)
                        .lineLimit(8...24)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.appTextPrimary)
                        .modifier(FieldBox())
                }
                card("THE PICK (OPTIONAL)") {
                    TextField("Celtics Moneyline (-250)", text: $pick)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.appTextPrimary)
                        .autocorrectionDisabled()
                        .modifier(FieldBox())
                    Text(trimmedPick == nil
                         ? "Left empty, this goes out as information only, with no pick."
                         : "Shown as the play on the story. You choose who sees it on the next screen.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.appTextSecondary)
                }
                VStack(spacing: 10) {
                    action("Use my words", icon: "checkmark", filled: true, tag: "mine", enabled: hasHeadline && hasText) {
                        readyStory = try await StoryAdminService.createManualStory(
                            title: headline, body: text, pickTitle: trimmedPick)
                    }
                    action("Have AI write it from my notes", icon: "sparkles", filled: false, tag: "ai", enabled: hasText) {
                        // The headline is part of the brief when he typed one.
                        let notes = hasHeadline ? "Headline idea: \(headline)\n\n\(text)" : text
                        thread = try await StoryAdminService.writeManualStory(notes: notes, pickTitle: trimmedPick)
                    }
                    Text("Either way nothing is sent yet. You review it first.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.appTextSecondary)
                }
                if let errorText {
                    Text(errorText).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.appAccentRed)
                }
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.appSurface.ignoresSafeArea())
        .navigationTitle("Write a story")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $readyStory) { StorySendView(storyId: $0) }
        .navigationDestination(item: $thread) { StoryWriterChatView(thread: $0) }
    }

    private func action(_ title: String, icon: String, filled: Bool, tag: String, enabled: Bool,
                        run: @escaping () async throws -> Void) -> some View {
        Button {
            guard busy == nil else { return }
            busy = tag; errorText = nil
            Task {
                defer { busy = nil }
                do { try await run() } catch { errorText = "That did not work: \(error.localizedDescription)" }
            }
        } label: {
            HStack(spacing: 8) {
                if busy == tag { ProgressView().tint(filled ? .black : Color.appTextPrimary) } else {
                    Image(systemName: icon).font(.system(size: 15, weight: .bold))
                }
                Text(busy == tag && tag == "ai" ? "Writing…" : title).font(.system(size: 16, weight: .heavy))
            }
            .foregroundStyle(filled ? Color(hex: 0x052E16) : Color.appTextPrimary)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(filled ? Color.appPrimary : Color.clear, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(filled ? Color.clear : Color.appBorderStrong))
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled || busy != nil)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 11, weight: .bold)).tracking(0.9).foregroundStyle(Color.appTextSecondary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appSurfaceElevated, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.appBorder))
    }

    private struct FieldBox: ViewModifier {
        func body(content: Content) -> some View {
            content
                .padding(12)
                .background(Color.appSurfaceMuted, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.appBorderStrong))
        }
    }

    init() {}

    #if DEBUG
    /// Filled in for the `-storyComposePreview` screenshot target.
    init(previewFilled: Bool) {
        _headline = State(initialValue: "Why the Celtics are a different team at home")
        _text = State(initialValue: "Boston has been a different team at TD Garden this season, and tonight they get a tired Knicks team on the second night of a back-to-back.\n\nNew York played 48 hard minutes in Philadelphia last night and flew in after midnight.")
        _pick = State(initialValue: "Celtics Moneyline (-250)")
    }
    #endif
}
