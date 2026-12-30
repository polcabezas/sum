import CryptoKit
import Foundation

// OAuth 2.0 for an installed app, as Google documents it for iOS and macOS: one OAuth client of type "iOS" (it serves
// the Mac app too), no client secret, the authorization code flow with PKCE (S256), and the reversed client ID as
// the redirect scheme ("com.googleusercontent.apps.<id>:/oauth2redirect"), caught by ASWebAuthenticationSession on
// both platforms. Everything here is pure: building requests and reading responses. The app sends them.

public struct GoogleOAuthConfig: Sendable, Hashable {
    /// "1234-abc.apps.googleusercontent.com"
    public var clientID: String

    public init(clientID: String) {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Who you are (email, name, picture) from the ID token; your calendars and their events, read-only; and the
    /// calendars sum. makes itself ("sum."), which it may change. sum. can't change any other calendar's events.
    public static let scopes = [
        "openid",
        "email",
        "profile",
        "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
        "https://www.googleapis.com/auth/calendar.events.readonly",
        SumCalendar.scope,
    ]

    /// Whether this looks like a Google OAuth client ID at all (the unset placeholder doesn't).
    public var isConfigured: Bool {
        clientID.hasSuffix(".apps.googleusercontent.com") && clientID.count > ".apps.googleusercontent.com".count
    }

    /// The client ID with its dot-separated parts reversed: "com.googleusercontent.apps.1234-abc".
    public var reversedClientID: String {
        clientID.split(separator: ".").reversed().joined(separator: ".")
    }

    /// The redirect URI's scheme, which ASWebAuthenticationSession listens for.
    public var callbackScheme: String { reversedClientID }

    public var redirectURI: String { "\(reversedClientID):/oauth2redirect" }

    public static let authorizationEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    public static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!
    public static let revocationEndpoint = URL(string: "https://oauth2.googleapis.com/revoke")!
}

/// A PKCE pair: the verifier stays here, its SHA-256 challenge goes to Google.
public struct PKCE: Sendable, Hashable {
    public var verifier: String
    public var challenge: String

    public init(verifier: String) {
        self.verifier = verifier
        self.challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// A fresh random verifier: 32 random bytes, 43 characters.
    public static func make() -> PKCE {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return PKCE(verifier: base64URL(Data(bytes)))
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Tokens for one Google account. Kept in the Keychain, one item per account.
public struct GoogleTokenSet: Codable, Sendable, Hashable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date
    public var scope: String?
    public var idToken: String?

    public init(accessToken: String, refreshToken: String?, expiresAt: Date, scope: String? = nil, idToken: String? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.scope = scope
        self.idToken = idToken
    }

    /// Good for at least another minute.
    public func isFresh(at now: Date) -> Bool {
        expiresAt.timeIntervalSince(now) > 60
    }

    /// After a refresh: the new access token, keeping the refresh token Google doesn't send again.
    public func refreshed(with new: GoogleTokenSet) -> GoogleTokenSet {
        var merged = new
        merged.refreshToken = new.refreshToken ?? refreshToken
        merged.idToken = new.idToken ?? idToken
        return merged
    }
}

/// Who an account is, from its ID token.
public struct GoogleIdentity: Codable, Sendable, Hashable {
    /// Google's stable account ID.
    public var subject: String
    public var email: String
    public var name: String?
    public var pictureURL: String?

    public init(subject: String, email: String, name: String? = nil, pictureURL: String? = nil) {
        self.subject = subject
        self.email = email
        self.name = name
        self.pictureURL = pictureURL
    }
}

public enum GoogleOAuthError: Error, Equatable, Sendable {
    case notConfigured
    case cancelled
    /// The redirect came back without a code: Google's error ("access_denied"), or none.
    case denied(String?)
    case stateMismatch
    /// The refresh token was revoked or expired (7 days while the consent screen is in Testing): connect again.
    case invalidGrant
    case badResponse(String)
}

public enum GoogleOAuth {
    /// The consent page. `select_account consent` lets you pick any of your accounts every time, and makes Google
    /// send a refresh token even for an account connected before.
    public static func authorizationURL(config: GoogleOAuthConfig, pkce: PKCE, state: String, loginHint: String? = nil) -> URL {
        var components = URLComponents(url: GoogleOAuthConfig.authorizationEndpoint, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: config.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: GoogleOAuthConfig.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "prompt", value: "select_account consent"),
        ]
        if let loginHint { items.append(URLQueryItem(name: "login_hint", value: loginHint)) }
        components.queryItems = items
        return components.url!
    }

    /// The authorization code from the redirect, checking it answers our request.
    public static func code(fromRedirect url: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        if let error = value("error") { throw GoogleOAuthError.denied(error) }
        guard value("state") == expectedState else { throw GoogleOAuthError.stateMismatch }
        guard let code = value("code"), !code.isEmpty else { throw GoogleOAuthError.denied(nil) }
        return code
    }

    public static func tokenRequest(code: String, pkce: PKCE, config: GoogleOAuthConfig) -> URLRequest {
        form(GoogleOAuthConfig.tokenEndpoint, [
            "grant_type": "authorization_code",
            "code": code,
            "client_id": config.clientID,
            "redirect_uri": config.redirectURI,
            "code_verifier": pkce.verifier,
        ])
    }

    public static func refreshRequest(refreshToken: String, config: GoogleOAuthConfig) -> URLRequest {
        form(GoogleOAuthConfig.tokenEndpoint, [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": config.clientID,
        ])
    }

    /// Revoking the refresh token revokes the access tokens it gave too.
    public static func revokeRequest(token: String) -> URLRequest {
        form(GoogleOAuthConfig.revocationEndpoint, ["token": token])
    }

    /// Reads a token response, or the error Google sent instead.
    public static func tokens(from data: Data, status: Int, now: Date) throws -> GoogleTokenSet {
        struct Body: Decodable {
            var access_token: String?
            var refresh_token: String?
            var expires_in: Double?
            var scope: String?
            var id_token: String?
            var error: String?
            var error_description: String?
        }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else {
            throw GoogleOAuthError.badResponse("HTTP \(status)")
        }
        if body.error == "invalid_grant" { throw GoogleOAuthError.invalidGrant }
        guard (200..<300).contains(status), let access = body.access_token else {
            throw GoogleOAuthError.badResponse(body.error_description ?? body.error ?? "HTTP \(status)")
        }
        return GoogleTokenSet(
            accessToken: access,
            refreshToken: body.refresh_token,
            expiresAt: now.addingTimeInterval(body.expires_in ?? 3600),
            scope: body.scope,
            idToken: body.id_token
        )
    }

    /// The account in an ID token. It came straight from Google's token endpoint over TLS, so its claims are read
    /// without checking the signature (as Google allows for tokens received that way).
    public static func identity(fromIDToken token: String) -> GoogleIdentity? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        struct Claims: Decodable {
            var sub: String
            var email: String?
            var name: String?
            var picture: String?
        }
        guard let data = Data(base64Encoded: base64),
              let claims = try? JSONDecoder().decode(Claims.self, from: data),
              let email = claims.email else { return nil }
        return GoogleIdentity(subject: claims.sub, email: email, name: claims.name, pictureURL: claims.picture)
    }

    private static func form(_ url: URL, _ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(fields.sorted { $0.key < $1.key }
            .map { "\(formEncode($0.key))=\(formEncode($0.value))" }
            .joined(separator: "&").utf8)
        return request
    }

    /// Unreserved characters stay; everything else is percent-encoded.
    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func formEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
}
