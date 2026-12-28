import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

// MARK: - Keychain (token TIDAK pernah ditulis ke UserDefaults / log)

enum KeychainHelper {
    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecAttrService as String: "com.bangmujer.mjrcloudflow",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty
        else { return nil }
        return value
    }

    static func set(_ value: String, account: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecAttrService as String: "com.bangmujer.mjrcloudflow",
        ]
        let attrs: [String: Any] = [kSecValueData as String: data]
        if SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess {
            SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        } else {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecAttrService as String: "com.bangmujer.mjrcloudflow",
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Auth

enum DriveAuthError: LocalizedError {
    case notSignedIn
    case noClientID
    case cancelled
    case noCode
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Belum login Google. Buka Pengaturan dan login, atau tempel access token."
        case .noClientID: return "Client ID OAuth belum diisi. Buat di Google Cloud Console (lihat panduan di Pengaturan)."
        case .cancelled: return "Login dibatalkan."
        case .noCode: return "Google tidak mengembalikan kode otorisasi."
        case .http(let code, let body): return "Google menolak (\(code)): \(body.prefix(160))"
        }
    }
}

private struct TokenResponse: Decodable {
    var access_token: String
    var expires_in: Int?
    var refresh_token: String?
}

struct DriveAbout: Decodable {
    struct User: Decodable { var displayName: String?; var emailAddress: String? }
    struct Quota: Decodable { var limit: String?; var usage: String? }
    var user: User?
    var storageQuota: Quota?
}

/// Otentikasi Google Drive.
///
/// Dua jalur, keduanya tanpa secret yang ditulis di chat / repo:
/// 1. Login OAuth (PKCE, client publik iOS) — refresh token disimpan di
///    Keychain, access token diperbarui otomatis saat kedaluwarsa.
/// 2. Tempel token — access token ditempel manual (mis. dari OAuth
///    Playground), plus refresh token opsional untuk perpanjangan otomatis.
@MainActor
final class DriveAuth: ObservableObject {
    @Published var isSignedIn = false
    @Published var accountEmail: String?
    @Published var accountName: String?

    /// Client ID iOS bawaan (project Google Cloud "MJR CloudFlow").
    /// Client ID iOS adalah identifier publik, bukan rahasia — aman
    /// ditanam. Bisa diganti di Pengaturan kalau pakai project sendiri.
    static let defaultClientID = "917481254691-rletvmkgkkrh7blru9ra3lore7pkogu6.apps.googleusercontent.com"
    /// ID salah salin yang sempat tertanam di v1.1.1–v1.1.2
    /// (Google membalas invalid_client). Kalau tersimpan, ganti.
    private static let brokenClientID = "917481254691-1b0fkn8e7h4q8n5v5a2h7ejk5j9s6c3u.apps.googleusercontent.com"

    @Published var clientID: String {
        didSet { UserDefaults.standard.set(clientID, forKey: "mjrcloudflow.clientID") }
    }

    private let accessAccount = "drive-access-token"
    private let refreshAccount = "drive-refresh-token"
    private var expiry: Date?

    init() {
        let stored = UserDefaults.standard.string(forKey: "mjrcloudflow.clientID") ?? ""
        self.clientID = (stored.isEmpty || stored == DriveAuth.brokenClientID) ? DriveAuth.defaultClientID : stored
        self.isSignedIn = KeychainHelper.get(accessAccount) != nil
            || KeychainHelper.get(refreshAccount) != nil
        if let raw = UserDefaults.standard.string(forKey: "mjrcloudflow.tokenExpiry") {
            expiry = ISO8601DateFormatter().date(from: raw)
        }
    }

    var hasRefreshToken: Bool { KeychainHelper.get(refreshAccount) != nil }

    func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh,
           let token = KeychainHelper.get(accessAccount),
           let expiry, expiry > Date().addingTimeInterval(60) {
            return token
        }
        if let refresh = KeychainHelper.get(refreshAccount) {
            return try await refreshAccessToken(refreshToken: refresh)
        }
        if let token = KeychainHelper.get(accessAccount) {
            // Token tempelan tanpa refresh: pakai apa adanya, server yang
            // menilai. Kalau 401, pemanggil akan memaksa refresh / gagal
            // dengan pesan login ulang.
            return token
        }
        throw DriveAuthError.notSignedIn
    }

    // MARK: OAuth PKCE

    func signInWithGoogle() async throws {
        let clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else { throw DriveAuthError.noClientID }
        let verifier = Self.randomVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        // Skema redirect standar client iOS Google: reversed Client ID
        // (dikonfirmasi Gemini + kolom "iOS URL scheme" di Console).
        let prefix = clientID.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
        let scheme = "com.googleusercontent.apps.\(prefix)"
        let redirect = "\(scheme):/oauth2redirect"
        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "https://www.googleapis.com/auth/drive.file"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "select_account consent"),
        ]
        guard let authURL = comps.url else { throw DriveAuthError.noCode }
        let code = try await Self.presentWebAuth(url: authURL, scheme: scheme)
        try await exchangeCode(code, verifier: verifier, clientID: clientID, redirect: redirect)
    }

    private static func presentWebAuth(url: URL, scheme: String) async throws -> String {
        let provider = AuthPresentationProvider()
        return try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    cont.resume(throwing: DriveAuthError.cancelled)
                    return
                }
                if error != nil {
                    cont.resume(throwing: DriveAuthError.cancelled)
                    return
                }
                guard let callback,
                      let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                        .queryItems?.first(where: { $0.name == "code" })?.value,
                      !code.isEmpty
                else {
                    cont.resume(throwing: DriveAuthError.noCode)
                    return
                }
                cont.resume(returning: code)
            }
            session.presentationContextProvider = provider
            session.prefersEphemeralWebBrowserSession = false
            // Simpan provider + session selama autentikasi berjalan.
            AuthPresentationProvider.keepAlive(provider, session: session)
            if !session.start() {
                cont.resume(throwing: DriveAuthError.cancelled)
            }
        }
    }

    private func exchangeCode(_ code: String, verifier: String, clientID: String, redirect: String) async throws {
        let body: [String: String] = [
            "code": code,
            "client_id": clientID,
            "redirect_uri": redirect,
            "grant_type": "authorization_code",
            "code_verifier": verifier,
        ]
        let token = try await postToken(body: body)
        store(token: token)
        _ = try? await fetchAbout()
    }

    private func refreshAccessToken(refreshToken: String) async throws -> String {
        let clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else { throw DriveAuthError.noClientID }
        let body: [String: String] = [
            "refresh_token": refreshToken,
            "client_id": clientID,
            "grant_type": "refresh_token",
        ]
        let token = try await postToken(body: body)
        store(token: token, keepRefresh: true)
        return token.access_token
    }

    private func postToken(body: [String: String]) async throws -> TokenResponse {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = body.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value)"
        }.joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw DriveAuthError.http(0, "Tidak ada respons") }
        guard (200..<300).contains(http.statusCode) else {
            throw DriveAuthError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private func store(token: TokenResponse, keepRefresh: Bool = false) {
        KeychainHelper.set(token.access_token, account: accessAccount)
        if let refresh = token.refresh_token {
            KeychainHelper.set(refresh, account: refreshAccount)
        } else if !keepRefresh {
            // Respons refresh kadang tidak membawa refresh_token baru;
            // yang lama tetap dipakai (keepRefresh menangani itu).
        }
        if let seconds = token.expires_in {
            expiry = Date().addingTimeInterval(TimeInterval(seconds))
            UserDefaults.standard.set(ISO8601DateFormatter().string(from: expiry!), forKey: "mjrcloudflow.tokenExpiry")
        }
        isSignedIn = true
    }

    // MARK: Tempel token

    func savePastedAccessToken(_ token: String, refreshToken: String?) {
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        KeychainHelper.set(clean, account: accessAccount)
        expiry = Date().addingTimeInterval(3600)
        UserDefaults.standard.set(ISO8601DateFormatter().string(from: expiry!), forKey: "mjrcloudflow.tokenExpiry")
        if let refresh = refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines), !refresh.isEmpty {
            KeychainHelper.set(refresh, account: refreshAccount)
        }
        isSignedIn = true
    }

    func signOut() {
        KeychainHelper.delete(accessAccount)
        KeychainHelper.delete(refreshAccount)
        UserDefaults.standard.removeObject(forKey: "mjrcloudflow.tokenExpiry")
        expiry = nil
        isSignedIn = false
        accountEmail = nil
        accountName = nil
    }

    // MARK: Uji koneksi

    func fetchAbout() async throws -> DriveAbout {
        let token = try await validAccessToken()
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/about?fields=user,storageQuota")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw DriveAuthError.http((resp as? HTTPURLResponse)?.statusCode ?? 0, String(data: data, encoding: .utf8) ?? "")
        }
        let about = try JSONDecoder().decode(DriveAbout.self, from: data)
        accountEmail = about.user?.emailAddress
        accountName = about.user?.displayName
        return about
    }

    // MARK: PKCE helpers

    private static func randomVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func codeChallenge(for verifier: String) -> String {
        let hash = SHA256.hash(data: Data(verifier.utf8))
        return Data(hash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private final class AuthPresentationProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    private static var alive: [Any] = []

    static func keepAlive(_ provider: AuthPresentationProvider, session: ASWebAuthenticationSession) {
        alive.append(provider)
        alive.append(session)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        return window ?? UIWindow()
    }
}
