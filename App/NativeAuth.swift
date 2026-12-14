import AuthenticationServices
import UIKit

/// Google blocks sign-in inside WKWebView. So the app opens /native-login in a
/// real Safari sheet (ASWebAuthenticationSession), the page signs in with
/// Google there, gets a Firebase custom token from the server, and returns to
/// madar://auth?token=… — the web view then signs in with that token.
@MainActor
final class NativeAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = NativeAuth()
    private var session: ASWebAuthenticationSession?

    func start(completion: @escaping (String?) -> Void) {
        let url = MadarConfig.baseURL.appendingPathComponent("native-login")
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "madar") { callback, _ in
            let token = callback.flatMap { Self.token(from: $0) }
            Task { @MainActor in
                self.session = nil
                completion(token)
            }
        }
        session.presentationContextProvider = self
        // Keep Safari's Google session, so the next sign-in is one tap.
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        session.start()
    }

    static func token(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "madar", url.host?.lowercased() == "auth",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let token = items.first(where: { $0.name == "token" })?.value, !token.isEmpty
        else { return nil }
        return token
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
        }
    }
}
