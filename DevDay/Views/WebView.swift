import SwiftUI
import WebKit

struct WebView: NSViewRepresentable {
    let url: URL
    let reloadToken: UUID
    @Binding var isLoading: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        context.coordinator.loadedURL = url
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.loadedURL != url {
            context.coordinator.loadedURL = url
            webView.load(URLRequest(url: url))
        } else if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            webView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: WebView
        var loadedURL: URL?
        var lastReloadToken: UUID?

        init(_ parent: WebView) {
            self.parent = parent
            self.lastReloadToken = parent.reloadToken
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.isLoading = false
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url {
                let scheme = url.scheme?.lowercased() ?? ""
                if scheme == "linear" || LinkPolicy.isBlocked(url) {
                    decisionHandler(.cancel)
                    return
                }
                if !scheme.isEmpty && !["http", "https", "about", "data", "blob", "javascript"].contains(scheme) {
                    decisionHandler(.cancel)
                    return
                }
            }
            decisionHandler(.allow)
        }
    }
}

struct WebPane: View {
    let url: URL
    var title: String? = nil

    @State private var reloadToken = UUID()
    @State private var isLoading = true

    private var isWebURL: Bool {
        LinkPolicy.isWebURL(url)
    }

    private var isBlockedLink: Bool {
        LinkPolicy.isBlocked(url)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "globe")
                    .foregroundStyle(.secondary)
                Text(url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                if isLoading && isWebURL {
                    ProgressView()
                        .controlSize(.small)
                }
                if !isBlockedLink {
                    Button {
                        if isWebURL { reloadToken = UUID() } else { NSWorkspace.shared.open(url) }
                    } label: {
                        Image(systemName: isWebURL ? "arrow.clockwise" : "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .help(isWebURL ? "Reload" : "Open")
                }

                if isWebURL {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderless)
                    .help("Open in Browser")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if isBlockedLink {
                ContentUnavailableView {
                    Label("Linear Link Not Opened", systemImage: "link.badge.plus")
                } description: {
                    Text("\(url.absoluteString)\n\nLinear links are not opened by DevDay to avoid the system App Store search prompt.")
                }
            } else if isWebURL {
                WebView(url: url, reloadToken: reloadToken, isLoading: $isLoading)
                    .background(Color(nsColor: .windowBackgroundColor))
            } else {
                ContentUnavailableView {
                    Label("Can’t Preview This Link", systemImage: "link")
                } description: {
                    Text("\(url.absoluteString)\n\nOnly web links (http or https) can be previewed here.")
                }
            }
        }
    }
}
