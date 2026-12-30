import SwiftUI
import UIKit
import WagerproofDesign
import WagerproofServices

/// The "a new version is ready" card. Shown over the main tabs on launch until
/// the user updates or taps "Stop showing this to me" for this release.
/// See `.claude/docs/37_app_update_prompt.md`.
struct AppUpdatePromptView: View {
    let update: AppUpdate
    let onClose: () -> Void

    @State private var appeared = false
    @State private var pulse = false

    private var notes: [String] {
        (update.releaseNotes ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "•-–*· \t")) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .map { String($0) }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(appeared ? 0.62 : 0)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(spacing: 0) {
                badge
                    .padding(.top, 30)

                Text("A new version is ready")
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(Color.appTextPrimary)
                    .padding(.top, 20)

                Text("Update to get the latest picks tools and fixes.")
                    .font(.system(size: 14.5))
                    .foregroundStyle(Color.appTextSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
                    .padding(.horizontal, 28)

                versionPill.padding(.top, 18)

                if !notes.isEmpty { whatsNew.padding(.top, 20) }

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    UIApplication.shared.open(update.storeURL)
                } label: {
                    Text("Update now")
                        .font(.system(size: 16.5, weight: .heavy))
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(
                            LinearGradient(colors: [Color(hex: 0x4ADE80), Color.appPrimary],
                                           startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 16)
                        )
                        .shadow(color: Color.appPrimary.opacity(0.45), radius: 18, y: 6)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 22)
                .padding(.top, 24)

                Button("Not now") { close() }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .padding(.top, 6)

                Button("Stop showing this to me") {
                    AppUpdateService.stopShowing(update)
                    close()
                }
                .font(.system(size: 13))
                .foregroundStyle(Color.appTextSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.bottom, 12)
            }
            .frame(maxWidth: 360)
            .background {
                ZStack(alignment: .top) {
                    Color.appSurfaceElevated
                    // Soft green light falling from the badge.
                    RadialGradient(colors: [Color.appPrimary.opacity(0.28), .clear],
                                   center: .top, startRadius: 0, endRadius: 230)
                }
                .clipShape(RoundedRectangle(cornerRadius: 30))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 30)
                    .stroke(LinearGradient(colors: [Color.appPrimary.opacity(0.7), Color.appBorder],
                                           startPoint: .top, endPoint: .bottom))
            )
            .shadow(color: .black.opacity(0.6), radius: 40, y: 20)
            .padding(.horizontal, 22)
            .scaleEffect(appeared ? 1 : 0.9)
            .opacity(appeared ? 1 : 0)
        }
        .onAppear {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) { appeared = true }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityAddTraits(.isModal)
    }

    private var badge: some View {
        ZStack {
            Circle()
                .stroke(Color.appPrimary.opacity(0.35), lineWidth: 1.5)
                .frame(width: 96, height: 96)
                .scaleEffect(pulse ? 1.14 : 0.96)
                .opacity(pulse ? 0 : 0.9)
            Circle()
                .fill(Color.appPrimary.opacity(0.14))
                .frame(width: 84, height: 84)
            Circle()
                .stroke(Color.appPrimary, lineWidth: 2)
                .frame(width: 84, height: 84)
            Image(systemName: "arrow.down")
                .font(.system(size: 32, weight: .heavy))
                .foregroundStyle(Color.appPrimary)
                .offset(y: pulse ? 3 : -3)
        }
        .accessibilityHidden(true)
    }

    private var versionPill: some View {
        HStack(spacing: 10) {
            Text(update.currentVersion)
                .foregroundStyle(Color.appTextSecondary)
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(Color.appTextSecondary)
            Text(update.version)
                .foregroundStyle(Color.appPrimary)
        }
        .font(.system(size: 14, weight: .bold).monospacedDigit())
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(Color.appSurfaceMuted, in: Capsule())
        .overlay(Capsule().stroke(Color.appBorderStrong))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Version \(update.currentVersion) to \(update.version)")
    }

    private var whatsNew: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("WHAT'S NEW")
                .font(.system(size: 11, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(Color.appTextSecondary)
            ForEach(notes, id: \.self) { line in
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.appPrimary)
                        .padding(.top, 3)
                    Text(line)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.appTextPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.appSurfaceMuted.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 22)
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.2)) { appeared = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onClose() }
    }
}

#Preview {
    AppUpdatePromptView(
        update: AppUpdate(version: "3.7.0", currentVersion: "3.6.1",
                          releaseNotes: "• Edge Stories alerts\n• Faster game cards\n• Bug fixes",
                          storeURL: URL(string: "https://apps.apple.com")!),
        onClose: {}
    )
    .background(Color.appSurface)
}
