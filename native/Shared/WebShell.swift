import Foundation
import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Read only the fixed application resources from the signed bundle.
/// This origin cannot resolve arbitrary paths, user documents, or remote addresses.
final class BundleScheme: NSObject, WKURLSchemeHandler {
    private static let files: [String: (String, String)] = [
        "/": ("index.html", "text/html"),
        "/index.html": ("index.html", "text/html"),
        "/style.css": ("style.css", "text/css"),
        "/logic.js": ("logic.js", "application/javascript"),
        "/app.js": ("app.js", "application/javascript"),
        "/manifest.webmanifest": ("manifest.webmanifest", "application/manifest+json"),
        "/apple-touch-icon.png": ("apple-touch-icon.png", "image/png"),
        "/icon-192.png": ("icon-192.png", "image/png"),
        "/icon-512.png": ("icon-512.png", "image/png")
    ]
    private let bundle = Bundle.main

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, url.scheme == "ritm", url.host == "app",
              url.port == nil, url.user == nil, url.password == nil, url.query == nil,
              urlSchemeTask.request.httpMethod == "GET" || urlSchemeTask.request.httpMethod == nil,
              let (name, mime) = Self.files[url.path.isEmpty ? "/" : url.path],
              let base = bundle.resourceURL?.appendingPathComponent("web", isDirectory: true) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        do {
            let file = base.appendingPathComponent(name, isDirectory: false)
            let data: Data
            if mime == "text/html" {
                // The installed app has no browser install prompt or PWA service worker.
                var html = try String(contentsOf: file, encoding: .utf8)
                html = html.replacingOccurrences(of: #"<link rel="manifest" href="/manifest.webmanifest">"#, with: "")
                html = html.replacingOccurrences(of: "</head>", with: """
                    <style>
                    html { -webkit-text-size-adjust: 100%; }
                    body { -webkit-tap-highlight-color: transparent; }
                    </style></head>
                    """)
                // Native storage works even when WebKit treats a custom scheme as opaque.
                html = html.replacingOccurrences(of: "localStorage", with: "window.__RITM_NATIVE_STORE__")
                data = Data(html.utf8)
            } else if name == "app.js" {
                // Adapt only the bundled response. Original web sources remain unchanged.
                var script = try String(contentsOf: file, encoding: .utf8)
                script = script.replacingOccurrences(of: "localStorage", with: "window.__RITM_NATIVE_STORE__")
                script = script.replacingOccurrences(of: "navigator.onLine", with: "true")
                script = script.replacingOccurrences(of: "history.replaceState(", with: "window.__RITM_REPLACE_HISTORY__(")
                script = script.replacingOccurrences(of: "navigator.serviceWorker.register('/sw.js')", with: "Promise.resolve()")
                script = script.replacingOccurrences(of: "'Изменения сохранены'", with: "'Сохраняем изменения'")
                script = script.replacingOccurrences(of: "'Копия восстановлена'", with: "'Восстанавливаем копию'")
                data = Data(script.utf8)
            } else {
                data = try Data(contentsOf: file)
            }
            let response = URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                       textEncodingName: mime.hasPrefix("image/") ? nil : "utf-8")
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch {
            urlSchemeTask.didFailWithError(error)
        }
    }

    // All scheme tasks finish synchronously. No task remains active after start returns.
    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

@MainActor
final class WebCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let scheme = BundleScheme()
    private let bridge: LocalBridge
    private weak var currentWebView: WKWebView?

    init(appearance: ShellAppearance) {
        bridge = LocalBridge(appearance: appearance)
        super.init()
    }

    func create() -> WKWebView {
        let controller = WKUserContentController()
        controller.addScriptMessageHandler(bridge, contentWorld: .page, name: "ritmNative")
        controller.addUserScript(WKUserScript(source: bridge.script(), injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.setURLSchemeHandler(scheme, forURLScheme: "ritm")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = false
        #if os(iOS)
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.alwaysBounceVertical = false
        view.underPageBackgroundColor = .systemBackground
        #else
        view.underPageBackgroundColor = .windowBackgroundColor
        #endif
        currentWebView = view
        bridge.webView = view
        if let url = URL(string: "ritm://app/") { view.load(URLRequest(url: url)) }
        bridge.startCloudMonitoring()
        return view
    }

    func dismantle(_ view: WKWebView) {
        bridge.stopCloudMonitoring()
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "ritmNative",
                                                                            contentWorld: .page)
        bridge.webView = nil
        currentWebView = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard navigationAction.targetFrame?.isMainFrame == true,
              let url = navigationAction.request.url, url.scheme == "ritm", url.host == "app",
              url.port == nil, url.user == nil, url.password == nil, url.query == nil,
              ["/", "/index.html", ""].contains(url.path) else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Reinject up-to-date mirrored preferences/queued edits before recovering a killed page.
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: bridge.script(), injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        webView.reload()
    }
}

#if os(macOS)
struct WebShell: NSViewRepresentable {
    @ObservedObject var appearance: ShellAppearance
    func makeCoordinator() -> WebCoordinator { WebCoordinator(appearance: appearance) }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.create() }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    static func dismantleNSView(_ nsView: WKWebView, coordinator: WebCoordinator) {
        coordinator.dismantle(nsView)
    }
}
#elseif os(iOS)
struct WebShell: UIViewRepresentable {
    @ObservedObject var appearance: ShellAppearance
    func makeCoordinator() -> WebCoordinator { WebCoordinator(appearance: appearance) }
    func makeUIView(context: Context) -> WKWebView { context.coordinator.create() }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: WebCoordinator) {
        coordinator.dismantle(uiView)
    }
}
#endif
