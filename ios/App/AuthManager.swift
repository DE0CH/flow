import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

// Native Google Sign-In via ASWebAuthenticationSession (OAuth 2.0 + PKCE) -> Firebase Auth
// (`accounts:signInWithIdp`), with Keychain persistence and automatic ID token refresh.

enum AuthError: Error, LocalizedError {
    case missingClientConfig
    case cancelled
    case missingCode
    case tokenExchangeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingClientConfig:
            return "Firebase iOS OAuth client is not configured yet."
        case .cancelled:
            return "Sign-in cancelled."
        case .missingCode:
            return "Google sign-in did not return an authorization code."
        case .tokenExchangeFailed(let msg):
            return "Sign-in failed: \(msg)"
        }
    }
}

final class AuthManager: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let keychainAccount = "dev.de0ch.flow.firebase.session"
    private let config: FirebaseConfig
    private let client: FirebaseClient
    private(set) var session: AuthSession?
    private weak var anchorWindow: UIWindow?
    private var activeAuthSession: ASWebAuthenticationSession?

    init(config: FirebaseConfig, client: FirebaseClient) {
        self.config = config
        self.client = client
        super.init()
        self.session = loadFromKeychain()
    }

    var isSignedIn: Bool { session != nil }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let w = anchorWindow { return w }
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let w = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
            return w
        }
        return ASPresentationAnchor()
    }

    func validSession() async throws -> AuthSession {
        guard let current = session else { throw FirebaseError.notAuthenticated }
        if !current.isExpired() { return current }
        let refreshed = try await client.refreshSession(current)
        self.session = refreshed
        saveToKeychain(refreshed)
        return refreshed
    }

    @MainActor
    func signInWithGoogle(from window: UIWindow?) async throws -> AuthSession {
        guard !config.iosClientId.isEmpty, !config.reversedClientId.isEmpty else {
            throw AuthError.missingClientConfig
        }
        self.anchorWindow = window

        let verifier = randomURLSafeString(length: 64)
        let challenge = sha256Base64URL(verifier)
        let redirectURI = "\(config.reversedClientId):/oauth2redirect/google"

        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: config.iosClientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]

        let callbackURL: URL = try await withCheckedThrowingContinuation { cont in
            let webSession = ASWebAuthenticationSession(
                url: comps.url!,
                callbackURLScheme: config.reversedClientId
            ) { [weak self] url, error in
                self?.activeAuthSession = nil
                if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    cont.resume(throwing: AuthError.cancelled)
                    return
                }
                if let error {
                    cont.resume(throwing: error)
                    return
                }
                guard let url else {
                    cont.resume(throwing: AuthError.missingCode)
                    return
                }
                cont.resume(returning: url)
            }
            webSession.presentationContextProvider = self
            webSession.prefersEphemeralWebBrowserSession = false
            self.activeAuthSession = webSession
            webSession.start()
        }

        guard let cbComps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
              let code = cbComps.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw AuthError.missingCode
        }

        // Exchange authorization code for Google ID token (PKCE, no client secret needed for iOS clients)
        var tokenReq = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        tokenReq.httpMethod = "POST"
        tokenReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var bodyComps = URLComponents()
        bodyComps.queryItems = [
            URLQueryItem(name: "client_id", value: config.iosClientId),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: verifier),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
        ]
        tokenReq.httpBody = Data((bodyComps.percentEncodedQuery ?? "").utf8)

        let (tokenData, tokenResp) = try await URLSession.shared.data(for: tokenReq)
        guard let http = tokenResp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let tokenJSON = try? JSONSerialization.jsonObject(with: tokenData) as? [String: Any],
              let idToken = tokenJSON["id_token"] as? String else {
            let msg = String(data: tokenData, encoding: .utf8) ?? "invalid token response"
            throw AuthError.tokenExchangeFailed(msg)
        }

        let fbSession = try await client.signInWithGoogle(idToken: idToken)
        self.session = fbSession
        saveToKeychain(fbSession)
        return fbSession
    }

    func signOut() {
        session = nil
        deleteFromKeychain()
    }

    // MARK: - Keychain

    private func saveToKeychain(_ s: AuthSession) {
        guard let data = try? JSONEncoder().encode(s) else { return }
        deleteFromKeychain()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private func loadFromKeychain() -> AuthSession? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(AuthSession.self, from: data)
    }

    private func deleteFromKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func randomURLSafeString(length: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func sha256Base64URL(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
