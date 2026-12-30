import SwiftUI
import WebKit
import WagerproofDesign

/// A story, shown as its web page without leaving the app.
///
/// The page is the same one that lives at a public address for search and
/// sharing; here it sits inside the app's own chrome. Everything that has to
/// touch the app — saving the pick, opening the game card — is a native button
/// in the bar below, so the page itself never needs to know it is in an app.
/// See `.claude/docs/36_edge_stories.md`.
struct StoryWebScreen: View {
    enum Source {
        case url(URL)
        /// A page that needs the reader's sign-in sent with it, so a subscriber
        /// gets the pick on a story that is locked to the public.
        case request(URLRequest)
        /// A page handed over as markup. Debug previews only.
        case html(String, baseURL: URL?)
    }

    let source: Source
    /// Shown in the header and offered by the share button.
    let shareURL: URL
    /// nil for an information-only story: no bet, so no Save pick button.
    let pickTitle: String?
    var saveLabel = "Save pick"
    /// Whether the Watchlist already holds it. The store owns this, so the
    /// button is right even when the pick was saved from its game card.
    let isSaved: Bool
    let onSavePick: () -> Void
    var openLabel = "Open game"
    let onOpenGame: (() -> Void)?
    /// Set when the pick is for subscribers and this reader is not one.
    var onUnlock: (() -> Void)? = nil
    let onClose: () -> Void

    @State private var progress = 0.0

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack(alignment: .top) {
                StoryWebContent(source: source, progress: $progress)
                if progress < 1 {
                    GeometryReader { geo in
                        Rectangle().fill(Color.appPrimary).frame(width: geo.size.width * progress, height: 2)
                    }
                    .frame(height: 2)
                }
            }
            actionBar
        }
        .background(Color.appSurface.ignoresSafeArea())
    }

    private var isPreview: Bool {
        if case .html = source { return true }
        return false
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close")
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.system(size: 10, weight: .bold))
                Text(isPreview ? "Test article" : (shareURL.host ?? "wagerproof.bet")).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Color.appTextSecondary)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Color.appSurfaceMuted, in: Capsule())
            Spacer(minLength: 0)
            ShareLink(item: shareURL) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Share this story")
            .disabled(isPreview)
            .opacity(isPreview ? 0 : 1)
            .accessibilityHidden(isPreview)
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 4)
        .background(Color.appSurface)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.appBorder).frame(height: 1) }
    }

    @ViewBuilder
    private var actionBar: some View {
        if pickTitle != nil || onOpenGame != nil || onUnlock != nil {
            HStack(spacing: 10) {
                if let onUnlock {
                    Button(action: onUnlock) {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill").font(.system(size: 14, weight: .bold))
                            Text("Unlock the pick").font(.system(size: 15, weight: .heavy))
                        }
                        .foregroundStyle(Color(hex: 0x052E16))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.appPrimary, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
                if let pickTitle {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onSavePick()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 15, weight: .bold))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(isSaved ? "Saved" : saveLabel).font(.system(size: 15, weight: .heavy))
                                Text(pickTitle).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                            }
                        }
                        .foregroundStyle(Color(hex: 0x052E16))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.appPrimary, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
                if let onOpenGame {
                    Button(action: onOpenGame) {
                        HStack(spacing: 6) {
                            Text(openLabel).font(.system(size: 15, weight: .semibold))
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(Color.appTextPrimary)
                        .frame(maxWidth: pickTitle == nil && onUnlock == nil ? .infinity : 132, minHeight: 52)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.appBorderStrong))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 6)
            .background(Color.appSurfaceElevated)
            .overlay(alignment: .top) { Rectangle().fill(Color.appBorder).frame(height: 1) }
        }
    }
}

private struct StoryWebContent: UIViewRepresentable {
    let source: StoryWebScreen.Source
    @Binding var progress: Double

    func makeCoordinator() -> Coordinator { Coordinator(progress: $progress) }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        // Dark before the first paint, so opening a story never flashes white.
        web.isOpaque = false
        web.backgroundColor = UIColor(Color.appSurface)
        web.scrollView.backgroundColor = UIColor(Color.appSurface)
        web.navigationDelegate = context.coordinator
        context.coordinator.observe(web)
        switch source {
        case .url(let url): web.load(URLRequest(url: url))
        case .request(let request): web.load(request)
        case .html(let html, let base): web.loadHTMLString(html, baseURL: base)
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let progress: Binding<Double>
        private var observation: NSKeyValueObservation?

        init(progress: Binding<Double>) { self.progress = progress }

        func observe(_ web: WKWebView) {
            observation = web.observe(\.estimatedProgress) { [progress] web, _ in
                DispatchQueue.main.async { progress.wrappedValue = web.estimatedProgress }
            }
        }

        // Keep the action bar bound to this post. Never forward the bearer to a tapped link.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated else { return .allow }
            if let url = action.request.url, url.scheme == "https" {
                await UIApplication.shared.open(url)
            }
            return .cancel
        }
    }
}
