import SwiftUI
import WebKit

struct YoeTownWebView: View {
    let session: YoeSession
    @Environment(\.dismiss) private var dismiss
    @State private var ready = false
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        TownBrowser(session: session, onExit: { dismiss() }, onFinished: {
            ready = true
            failed = false
        }, onFailure: { failed = true })
        .id(attempt)
        .overlay {
            if failed {
                VStack(spacing: 12) {
                    Label("暂时无法打开广场", systemImage: "wifi.slash")
                    Button("重新加载") {
                        ready = false
                        failed = false
                        attempt += 1
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
            } else if !ready {
                ProgressView("正在加载广场…")
            }
        }
    }
}

private struct TownBrowser: UIViewRepresentable {
    let session: YoeSession
    let onExit: () -> Void
    let onFinished: () -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onExit: onExit, onFinished: onFinished, onFailure: onFailure)
    }

    func makeUIView(context: Context) -> WKWebView {
        let view = createWebView(context: context)
        view.accessibilityIdentifier = "yoe-3d-plaza"
        return view
    }

    private func createWebView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        let values = [
            "aiedu.gate.v1": "1",
            "aiedu.gate.who": session.user,
            "aiedu.gate.name": session.name,
            "aiedu.gate.accountId": session.accountId?.uuidString.lowercased() ?? "",
            "aiedu.rank.token": session.rankingToken,
        ]
        if let encoded = try? JSONEncoder().encode(values) {
            let stateKey = "aiedu.state.v2:" + session.storageID
            let encodedStateKey = (try? JSONEncoder().encode(stateKey)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
            let script = """
            if (location.origin === 'https://yanyiyoe.com' && ['/storybook-town.html','/index.html'].includes(location.pathname)) {
              for (const [key, value] of Object.entries(\(String(decoding: encoded, as: UTF8.self)))) {
                if (value) sessionStorage.setItem(key, value);
              }
              const stateKey = \(encodedStateKey);
              if (stateKey && !localStorage.getItem(stateKey)) {
                localStorage.setItem(stateKey, JSON.stringify({me:{onboard:{done:true}}}));
              }
            }
            """
            configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: YoeAccount.origin.appending(path: "storybook-town.html")))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onExit: () -> Void
        let onFinished: () -> Void
        let onFailure: () -> Void

        init(onExit: @escaping () -> Void, onFinished: @escaping () -> Void, onFailure: @escaping () -> Void) {
            self.onExit = onExit
            self.onFinished = onFinished
            self.onFailure = onFailure
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url,
                  url.scheme == "https", url.host == YoeAccount.origin.host else { decisionHandler(.cancel); return }
            if url.path == "/index.html" && url.fragment == "home" && action.sourceFrame.isMainFrame {
                decisionHandler(.cancel)
                onExit()
                return
            }
            guard ["/storybook-town.html", "/index.html", "/yoe-community.html"].contains(url.path) else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onFinished() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { onFailure() }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onFailure() }
    }
}
