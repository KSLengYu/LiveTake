import Foundation
import AuthenticationServices
import CryptoKit
import UIKit

enum GoogleOAuthError: LocalizedError {
    case invalidClientID
    case cancelled
    case missingAuthorizationCode
    case tokenExchangeFailed(String)
    case notSignedIn

    var errorDescription: String? {
        switch self {
        case .invalidClientID:
            return "请先填写有效的 Google Cloud iOS OAuth Client ID（以 .apps.googleusercontent.com 结尾）"
        case .cancelled:
            return "已取消 Google 账号登录"
        case .missingAuthorizationCode:
            return "Google 授权回调未返回授权码"
        case .tokenExchangeFailed(let msg):
            return "获取 Google 访问令牌失败：\(msg)"
        case .notSignedIn:
            return "尚未登录 Google 账号"
        }
    }
}

@MainActor
final class GoogleOAuthManager: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let pickerScope = "https://www.googleapis.com/auth/photospicker.mediaitems.readonly"
    private static let authEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    private static let tokenEndpoint = "https://oauth2.googleapis.com/token"

    private var activeSession: ASWebAuthenticationSession?

    static func deriveCallbackScheme(from clientID: String) -> String? {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        guard trimmed.hasSuffix(suffix) else { return nil }
        let prefix = String(trimmed.dropLast(suffix.count))
        guard !prefix.isEmpty else { return nil }
        return "com.googleusercontent.apps.\(prefix)"
    }

    func signIn(clientID: String) async throws -> GoogleOAuthCredentials {
        let cleanID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = Self.deriveCallbackScheme(from: cleanID) else {
            throw GoogleOAuthError.invalidClientID
        }
        let redirectURI = "\(scheme):/oauth2redirect"
        let codeVerifier = generateCodeVerifier()
        let codeChallenge = generateCodeChallenge(from: codeVerifier)
        let state = UUID().uuidString

        var components = URLComponents(string: Self.authEndpoint)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: cleanID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.pickerScope),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state)
        ]

        guard let authURL = components.url else {
            throw GoogleOAuthError.invalidClientID
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: scheme
            ) { url, error in
                if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: GoogleOAuthError.cancelled)
                    return
                }
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let url else {
                    continuation.resume(throwing: GoogleOAuthError.missingAuthorizationCode)
                    return
                }
                continuation.resume(returning: url)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.activeSession = session
            session.start()
        }

        let queryItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let err = queryItems.first(where: { $0.name == "error" })?.value {
            throw GoogleOAuthError.tokenExchangeFailed(err)
        }
        let returnedState = queryItems.first(where: { $0.name == "state" })?.value
        guard returnedState == state else {
            throw GoogleOAuthError.tokenExchangeFailed("OAuth state 校验失败")
        }
        guard let code = queryItems.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw GoogleOAuthError.missingAuthorizationCode
        }

        let credentials = try await exchangeCodeForToken(
            code: code,
            clientID: cleanID,
            redirectURI: redirectURI,
            codeVerifier: codeVerifier
        )
        _ = SecureTokenStore.shared.saveCredentials(credentials)
        return credentials
    }

    func validAccessToken() async throws -> String {
        guard var creds = SecureTokenStore.shared.loadCredentials() else {
            throw GoogleOAuthError.notSignedIn
        }
        if !creds.isExpired {
            return creds.accessToken
        }
        guard let refreshToken = creds.refreshToken, !refreshToken.isEmpty else {
            throw GoogleOAuthError.notSignedIn
        }
        creds = try await refreshAccessToken(credentials: creds, refreshToken: refreshToken)
        _ = SecureTokenStore.shared.saveCredentials(creds)
        return creds.accessToken
    }

    func signOut() {
        SecureTokenStore.shared.clearCredentials()
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            if let keyWindow = scene.windows.first(where: { $0.isKeyWindow }) {
                return keyWindow
            }
        }
        return scenes.first?.windows.first ?? ASPresentationAnchor()
    }

    // MARK: - Token Requests

    private func exchangeCodeForToken(
        code: String,
        clientID: String,
        redirectURI: String,
        codeVerifier: String
    ) async throws -> GoogleOAuthCredentials {
        let bodyParams: [String: String] = [
            "code": code,
            "client_id": clientID,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": codeVerifier
        ]
        let response = try await postTokenRequest(params: bodyParams)
        return GoogleOAuthCredentials(
            clientId: clientID,
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expiresIn ?? 3600)),
            accountEmail: nil
        )
    }

    private func refreshAccessToken(
        credentials: GoogleOAuthCredentials,
        refreshToken: String
    ) async throws -> GoogleOAuthCredentials {
        let bodyParams: [String: String] = [
            "client_id": credentials.clientId,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        let response = try await postTokenRequest(params: bodyParams)
        return GoogleOAuthCredentials(
            clientId: credentials.clientId,
            accessToken: response.accessToken,
            refreshToken: response.refreshToken ?? refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expiresIn ?? 3600)),
            accountEmail: credentials.accountEmail
        )
    }

    private struct TokenResponse: Decodable {
        let accessToken: String
        let expiresIn: Int?
        let refreshToken: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }
    }

    private func postTokenRequest(params: [String: String]) async throws -> TokenResponse {
        var req = URLRequest(url: URL(string: Self.tokenEndpoint)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        let encodedBody = params.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        req.httpBody = encodedBody.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw GoogleOAuthError.tokenExchangeFailed("网络响应无效")
        }
        guard (200..<300).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw GoogleOAuthError.tokenExchangeFailed(bodyText)
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    // MARK: - PKCE

    private func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    private func generateCodeChallenge(from verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URL(Data(digest))
    }

    private func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
