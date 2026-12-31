import SwiftUI
import WebKit

/// YouTube's own player, which starts by itself without sound. Its rules: nothing may cover it, only one plays by
/// itself on a page, it is at least 200 points each way, and nothing is stored.
struct Tube: View {
    let video: String
    @State private var offline = false

    var body: some View {
        TubePlayer(video: video, offline: $offline).id(video)
            .overlay {
                if offline {
                    Text(tr("连上网才能看这段视频。")).font(.callout).multilineTextAlignment(.center).padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
                }
            }
            .onChange(of: video) { offline = false }
    }
}

private struct TubePlayer: UIViewRepresentable {
    let video: String
    @Binding var offline: Bool

    func makeCoordinator() -> Guide { Guide { offline = true } }

    func makeUIView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.allowsInlineMediaPlayback = true
        setup.mediaTypesRequiringUserActionForPlayback = []
        // Nothing about the viewer is kept from one video to the next.
        setup.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: setup)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.scrollView.isScrollEnabled = false
        web.isOpaque = false
        web.backgroundColor = .black
        if let url = URL(string: "https://www.youtube-nocookie.com/embed/\(video)?autoplay=1&mute=1&playsinline=1&rel=0&loop=1&playlist=\(video)") {
            var request = URLRequest(url: url)
            // YouTube only plays inside apps that say who they are.
            request.setValue("https://\((Bundle.main.bundleIdentifier ?? "").lowercased())", forHTTPHeaderField: "Referer")
            web.load(request)
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Guide) { web.loadHTMLString("", baseURL: nil) }

    /// Links in the player open in YouTube, not in the small frame.
    final class Guide: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let failed: () -> Void
        init(failed: @escaping () -> Void) { self.failed = failed }

        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) { failed() }

        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated else { return .allow }
            open(action)
            return .cancel
        }

        func webView(_ web: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            open(action)
            return nil
        }

        @MainActor private func open(_ action: WKNavigationAction) {
            if let url = action.request.url { UIApplication.shared.open(url) }
        }
    }
}
