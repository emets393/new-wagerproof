import SwiftUI

public struct AgentPickFeedbackCard: View {
    /// Called with the optional free-form description. The card owns the
    /// alert chrome; the caller owns the Supabase write.
    public let onSubmit: (String) async throws -> Void

    @State private var showReportDialog: Bool = false
    @State private var reportDescription: String = ""
    @State private var showThanksDialog: Bool = false
    @State private var showError = false
    @State private var isSubmitting: Bool = false

    public init(onSubmit: @escaping (String) async throws -> Void) {
        self.onSubmit = onSubmit
    }

    public var body: some View {
        Button { showReportDialog = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left")
                Text("Report a mistake").font(.subheadline.weight(.medium))
                Spacer()
                if isSubmitting { ProgressView() }
                else { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting)
        .alert("Couldn’t send feedback", isPresented: $showError) {
            Button("Try again") { showReportDialog = true }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Report an Issue", isPresented: $showReportDialog) {
            TextField("Describe the issue (optional)...", text: $reportDescription)
            Button("Submit") {
                guard !isSubmitting else { return }
                isSubmitting = true
                Task { await submitReport() }
            }
            Button("Cancel", role: .cancel) {
                reportDescription = ""
            }
        } message: {
            Text("What went wrong with this agent's picks?")
        }
        .alert("Thanks for the feedback.", isPresented: $showThanksDialog) {
            Button("Ok") {}
        } message: {
            Text("We will review this agent's picks ASAP and implement fixes for next time.")
        }
    }

    private func submitReport() async {
        let description = reportDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await onSubmit(description)
            await MainActor.run {
                reportDescription = ""
                isSubmitting = false
                showThanksDialog = true
            }
        } catch {
            await MainActor.run {
                showError = true
                isSubmitting = false
            }
        }
    }
}
