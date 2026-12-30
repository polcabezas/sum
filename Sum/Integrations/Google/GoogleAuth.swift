import AuthenticationServices
import Foundation
import Security
import SumCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Signing in to Google: the client ID from the build, the system's web sign-in sheet (ASWebAuthenticationSession),
// tokens in the Keychain (one item per account), and refreshing them. None of it needs a paid developer account or
// an entitlement: the sheet catches the reversed-client-ID redirect itself, so no URL scheme is registered.

enum GoogleConfig {
    /// The OAuth client ID baked in from `Sum/Config/Google.xcconfig` (see docs/google-calendar-setup.md), or nil
    /// while it isn't set.
    static let oauth: GoogleOAuthConfig? = {
        let id = Bundle.main.object(forInfoDictionaryKey: "SumGoogleClientID") as? String ?? ""
        let config = GoogleOAuthConfig(clientID: id)
        return config.isConfigured ? config : nil
    }()
}

/// The Keychain item per Google account: its tokens, as JSON, under the account's email.
enum GoogleKeychain {
    private static let service = "com.polcabezas.sum.google"

    static func read(_ account: String) -> GoogleTokenSet? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(GoogleTokenSet.self, from: data)
    }

    static func write(_ tokens: GoogleTokenSet, account: String) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        let update: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(base(account) as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = base(account)
            add[kSecValueData as String] = data
            #if os(iOS)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            #endif
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func delete(_ account: String) {
        SecItemDelete(base(account) as CFDictionary)
    }

    private static func base(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// Hands out access tokens per account, refreshing at most once at a time per account, and keeps the Keychain
/// up to date.
actor GoogleTokenBroker {
    static let shared = GoogleTokenBroker()

    private var cache: [String: GoogleTokenSet] = [:]
    private var refreshing: [String: Task<GoogleTokenSet, Error>] = [:]
    private let transport = URLSessionTransport()

    func store(_ tokens: GoogleTokenSet, for account: String) {
        cache[account] = tokens
        GoogleKeychain.write(tokens, account: account)
    }

    /// Forgets an account's tokens and hands back the last ones, to revoke.
    func remove(_ account: String) -> GoogleTokenSet? {
        let tokens = cache[account] ?? GoogleKeychain.read(account)
        cache[account] = nil
        refreshing[account]?.cancel()
        refreshing[account] = nil
        GoogleKeychain.delete(account)
        return tokens
    }

    func accessToken(for account: String, config: GoogleOAuthConfig, forceRefresh: Bool) async throws -> String {
        guard let current = cache[account] ?? GoogleKeychain.read(account) else { throw GoogleOAuthError.invalidGrant }
        cache[account] = current
        if !forceRefresh, current.isFresh(at: Date()) { return current.accessToken }
        if let running = refreshing[account] { return try await running.value.accessToken }
        guard let refreshToken = current.refreshToken else { throw GoogleOAuthError.invalidGrant }
        let transport = self.transport
        let task = Task { () throws -> GoogleTokenSet in
            let (data, response) = try await transport.send(GoogleOAuth.refreshRequest(refreshToken: refreshToken, config: config))
            return current.refreshed(with: try GoogleOAuth.tokens(from: data, status: response.statusCode, now: Date()))
        }
        refreshing[account] = task
        defer { refreshing[account] = nil }
        let fresh = try await task.value
        store(fresh, for: account)
        return fresh.accessToken
    }

    /// Revokes a refresh (or access) token at Google. Best effort: a token already revoked is fine.
    func revoke(_ tokens: GoogleTokenSet) async {
        _ = try? await transport.send(GoogleOAuth.revokeRequest(token: tokens.refreshToken ?? tokens.accessToken))
    }
}

/// The system's web sign-in sheet, on the Mac and on iPhone and iPad alike.
@MainActor
final class GoogleWebSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// Signs in with `config`: the consent page, the code from the redirect, then tokens and who the account is.
    func signIn(config: GoogleOAuthConfig) async throws -> (GoogleIdentity, GoogleTokenSet) {
        let pkce = PKCE.make()
        let state = UUID().uuidString
        let url = GoogleOAuth.authorizationURL(config: config, pkce: pkce, state: state)
        let redirect = try await present(url, scheme: config.callbackScheme)
        let code = try GoogleOAuth.code(fromRedirect: redirect, expectedState: state)
        let (data, response) = try await URLSessionTransport().send(GoogleOAuth.tokenRequest(code: code, pkce: pkce, config: config))
        let tokens = try GoogleOAuth.tokens(from: data, status: response.statusCode, now: Date())
        guard let identity = tokens.idToken.flatMap(GoogleOAuth.identity(fromIDToken:)) else {
            throw GoogleOAuthError.badResponse("Google didn't say which account this is.")
        }
        guard tokens.refreshToken != nil else { throw GoogleOAuthError.badResponse("Google sent no refresh token. Try again.") }
        return (identity, tokens)
    }

    private func present(_ url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            // The system calls this on a queue of its own: it must not inherit the main actor from here, or Swift's
            // isolation check stops the app when Google redirects back.
            let completion: @Sendable (URL?, (any Error)?) -> Void = { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: GoogleOAuthError.cancelled)
                } else {
                    continuation.resume(throwing: error ?? GoogleOAuthError.cancelled)
                }
            }
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme, completionHandler: completion)
            session.presentationContextProvider = self
            // Shared cookies: an account signed in to in Safari is offered straight away; the account picker still
            // shows every time (prompt=select_account).
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() { continuation.resume(throwing: GoogleOAuthError.cancelled) }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // Asked on the main thread in practice; hop there if not, rather than stop the app.
        Thread.isMainThread ? MainActor.assumeIsolated { Self.anchor() } : DispatchQueue.main.sync { MainActor.assumeIsolated { Self.anchor() } }
    }

    private static func anchor() -> ASPresentationAnchor {
        #if os(macOS)
        return NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible } ?? NSWindow()
        #else
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first { return window }
        return scenes.first.map { UIWindow(windowScene: $0) } ?? ASPresentationAnchor()
        #endif
    }
}
