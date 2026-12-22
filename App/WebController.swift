import SwiftUI
import UIKit
import WebKit

/// The web app inside a WKWebView, and the bridge both ways.
/// Web → native: `window.webkit.messageHandlers.madar.postMessage({type, ...})`
///   login · sync · open · haptic · focusScreen
/// Native → web: `window.madarNative.signIn(token)`, `window.madarNative.getIdToken()`,
///   `window.madarNative.command({action, ...})` when the page defines them.
@MainActor
final class WebController: NSObject, ObservableObject {
    @Published var isLoading = true
    @Published var hasError = false
    @Published var errorMessage = ""

    private(set) var webView: WKWebView?
    private var pendingCommands: [[String: Any]] = []
    var onSync: (() -> Void)?
    var onLoginRequest: (() -> Void)?

    func makeWebView() -> WKWebView {
        if let webView { return webView }
        let content = WKUserContentController()
        content.add(WeakMessageHandler(self), name: "madar")
        content.addUserScript(WKUserScript(
            source: "window.__madarIOS = true;",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        // منع الزوم: viewport ثابت وخط الحقول لا يقل عن 16px مهما تغيّر الموقع.
        content.addUserScript(WKUserScript(
            source: Self.noZoomJS,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))

        let config = WKWebViewConfiguration()
        config.userContentController = content
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.preferences.isElementFullscreenEnabled = true

        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsBackForwardNavigationGestures = false
        view.scrollView.delegate = self
        view.scrollView.bouncesZoom = false
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardDidHide),
            name: UIResponder.keyboardDidHideNotification, object: nil
        )

        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullToRefresh(_:)), for: .valueChanged)
        view.scrollView.refreshControl = refresh

        webView = view
        view.load(URLRequest(url: MadarConfig.baseURL))
        return view
    }

    /// بعد إغلاق الكيبورد ترجع الشاشة لحجمها الطبيعي.
    @objc private func keyboardDidHide() {
        guard let scroll = webView?.scrollView, scroll.zoomScale != 1 else { return }
        scroll.setZoomScale(1, animated: true)
    }

    static let noZoomJS = """
    (function () {
      var VIEWPORT = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
      var head = document.head || document.documentElement;
      var m = document.querySelector('meta[name="viewport"]');
      if (!m) { m = document.createElement('meta'); m.name = 'viewport'; head.appendChild(m); }
      if (m.content !== VIEWPORT) m.content = VIEWPORT;
      if (!document.getElementById('madar-native-style')) {
        var s = document.createElement('style');
        s.id = 'madar-native-style';
        s.textContent = 'input:not([type=checkbox]):not([type=radio]):not([type=range]),textarea,select{font-size:max(16px,1em)!important}';
        head.appendChild(s);
      }
    })();
    """

    func reload() {
        hasError = false
        guard let webView else { return }
        if webView.url == nil { webView.load(URLRequest(url: MadarConfig.baseURL)) } else { webView.reload() }
    }

    @objc private func pullToRefresh(_ sender: UIRefreshControl) {
        reload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { sender.endRefreshing() }
    }

    // MARK: native → web

    /// Signs the page in with a Firebase custom token from /native-login.
    func signIn(token: String) {
        callAsync("if (window.madarNative && window.madarNative.signIn) { await window.madarNative.signIn(token); return true } return false",
                  arguments: ["token": token]) { _ in }
    }

    /// The page's current Firebase ID token, or nil when signed out.
    func idToken() async -> String? {
        await withCheckedContinuation { cont in
            callAsync("if (window.madarNative && window.madarNative.getIdToken) { return await window.madarNative.getIdToken() } return null",
                      arguments: [:]) { value in
                cont.resume(returning: (value as? String).flatMap { $0.isEmpty ? nil : $0 })
            }
        }
    }

    /// Asks the page to do something (open quick add, open a task, open focus…).
    func command(_ action: String, _ payload: [String: Any] = [:]) {
        var cmd = payload
        cmd["action"] = action
        guard !isLoading, webView != nil else { pendingCommands.append(cmd); return }
        run(cmd)
    }

    private func run(_ cmd: [String: Any]) {
        callAsync("if (window.madarNative && window.madarNative.command) { window.madarNative.command(cmd); return true } return false",
                  arguments: ["cmd": cmd]) { _ in }
    }

    private func callAsync(_ body: String, arguments: [String: Any], done: @escaping (Any?) -> Void) {
        guard let webView else { done(nil); return }
        webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) { result in
            switch result {
            case .success(let value): done(value)
            case .failure: done(nil)
            }
        }
    }

    // MARK: web → native

    fileprivate func handle(_ body: Any) {
        guard let dict = body as? [String: Any], let type = dict["type"] as? String else { return }
        switch type {
        case "login":
            onLoginRequest?()
        case "sync":
            onSync?()
        case "open":
            if let raw = dict["url"] as? String, let url = URL(string: raw) { UIApplication.shared.open(url) }
        case "haptic":
            Haptics.play(dict["style"] as? String ?? "light")
        case "focusScreen":
            FocusSession.setFocus(on: dict["active"] as? Bool ?? false)
        default:
            break
        }
    }

    fileprivate static func arabicNetworkMessage(_ error: Error) -> String {
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return "تعذّر الاتصال بمدار." }
        switch ns.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed:
            return "ما فيه اتصال بالإنترنت."
        case NSURLErrorTimedOut:
            return "انتهت مهلة الاتصال."
        default:
            return "تعذّر الاتصال بمدار."
        }
    }
}

extension WebController: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        hasError = false
        let queued = pendingCommands
        pendingCommands.removeAll()
        // Give the page a moment to define window.madarNative.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            queued.forEach { self?.run($0) }
            self?.onSync?()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        isLoading = false
        hasError = true
        errorMessage = Self.arabicNetworkMessage(error)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.allow) }
        let host = url.host?.lowercased() ?? ""
        let ownHost = MadarConfig.baseURL.host?.lowercased() ?? ""
        let scheme = url.scheme?.lowercased() ?? ""
        // Madar itself and the sign-in / WHOOP pages it needs stay inside.
        if scheme == "about" || scheme == "blob" || scheme == "data" { return decisionHandler(.allow) }
        if host == ownHost || host.hasSuffix(".firebaseapp.com") || host.hasSuffix("whoop.com") {
            return decisionHandler(.allow)
        }
        // Everything else (maps, WhatsApp, tel:, other sites) opens in its own app.
        UIApplication.shared.open(url)
        decisionHandler(.cancel)
    }

    /// `window.open` / target=_blank: open outside instead of losing the link.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { UIApplication.shared.open(url) }
        return nil
    }
}

/// No pinch or focus zoom inside the app.
extension WebController: UIScrollViewDelegate {
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { nil }
    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        scrollView.pinchGestureRecognizer?.isEnabled = false
    }
}

/// Avoids the retain cycle between WKUserContentController and the controller.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebController?
    init(_ target: WebController) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body
        Task { @MainActor in self.target?.handle(body) }
    }
}

struct MadarWebView: UIViewRepresentable {
    let controller: WebController
    func makeUIView(context: Context) -> WKWebView { controller.makeWebView() }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

enum Haptics {
    static func play(_ style: String) {
        switch style {
        case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
        case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case "selection": UISelectionFeedbackGenerator().selectionChanged()
        case "medium": UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case "heavy": UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        default: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}
