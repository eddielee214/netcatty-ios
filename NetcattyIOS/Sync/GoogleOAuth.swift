import AuthenticationServices
import CryptoKit
import Foundation
import Network
import UIKit

/// Google 登录：和桌面版一样走"授权码 + PKCE + 本机回环地址"。
/// 必须用桌面版的同一个 OAuth 客户端(GoogleOAuthSecrets)，否则看不到桌面版写在 appDataFolder 里的文件。
@MainActor
final class GoogleOAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    struct Tokens: Codable {
        var accessToken: String
        var refreshToken: String?
        var expiresAt: Date
        var email: String?
    }

    enum Failure: LocalizedError {
        case notConfigured, cancelled, server(String), stateMismatch, notSignedIn
        var errorDescription: String? {
            switch self {
            case .notConfigured: return "没有配置 Google OAuth 客户端(GoogleOAuthSecrets.swift)"
            case .cancelled: return "已取消登录"
            case .server(let m): return "Google 登录失败: \(m)"
            case .stateMismatch: return "登录回调校验失败，请重试"
            case .notSignedIn: return "还没有登录 Google 账号"
            }
        }
    }

    static let scope = "https://www.googleapis.com/auth/drive.appdata https://www.googleapis.com/auth/userinfo.profile https://www.googleapis.com/auth/userinfo.email"
    private static let keychainAccount = "google-tokens"

    private(set) var tokens: Tokens? {
        didSet { Keychain.set(tokens.flatMap { try? JSONEncoder().encode($0) }, for: Self.keychainAccount) }
    }
    private var session: ASWebAuthenticationSession?
    private var listener: LoopbackListener?

    override init() {
        super.init()
        tokens = Keychain.data(Self.keychainAccount).flatMap { try? JSONDecoder().decode(Tokens.self, from: $0) }
    }

    var isSignedIn: Bool { tokens?.refreshToken != nil }
    var email: String? { tokens?.email }

    func signOut() { tokens = nil }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }

    func signIn() async throws {
        guard !GoogleOAuthSecrets.clientID.isEmpty else { throw Failure.notConfigured }
        let verifier = Self.randomURLSafe(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        let state = Self.randomURLSafe(24)

        let listener = LoopbackListener()
        self.listener = listener
        defer { listener.stop(); self.listener = nil }
        let port = try await listener.start()
        let redirectURI = "http://127.0.0.1:\(port)/oauth/callback"

        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            .init(name: "client_id", value: GoogleOAuthSecrets.clientID),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: Self.scope),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent"),
        ]

        // 授权页用系统的 ASWebAuthenticationSession 打开；回调落到本机回环地址，由 LoopbackListener 接住。
        let query: [String: String] = try await withCheckedThrowingContinuation { cont in
            var finished = false
            let finish: (Result<[String: String], Error>) -> Void = { result in
                guard !finished else { return }
                finished = true
                cont.resume(with: result)
            }
            listener.onCallback = { query in
                Task { @MainActor in
                    finish(.success(query))
                    self.session?.cancel()
                }
            }
            let s = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: "netcatty-ios-oauth") { _, error in
                Task { @MainActor in
                    // 正常流程是回环地址先收到回调；这里只处理用户关掉页面
                    try? await Task.sleep(for: .milliseconds(300))
                    finish(.failure(error.map { _ in Failure.cancelled } ?? Failure.cancelled))
                }
            }
            s.presentationContextProvider = self
            s.prefersEphemeralWebBrowserSession = false
            self.session = s
            s.start()
        }
        session = nil

        if let err = query["error"] { throw Failure.server(err) }
        guard query["state"] == state else { throw Failure.stateMismatch }
        guard let code = query["code"] else { throw Failure.server("没有拿到授权码") }

        var t = try await tokenRequest([
            "client_id": GoogleOAuthSecrets.clientID,
            "client_secret": GoogleOAuthSecrets.clientSecret,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI,
        ], keepRefresh: nil)
        t.email = try? await fetchEmail(accessToken: t.accessToken)
        tokens = t
    }

    /// 返回有效的 access token，快过期时自动刷新
    func accessToken() async throws -> String {
        guard var t = tokens, let refresh = t.refreshToken else { throw Failure.notSignedIn }
        if t.expiresAt.timeIntervalSinceNow > 60 { return t.accessToken }
        let email = t.email
        t = try await tokenRequest([
            "client_id": GoogleOAuthSecrets.clientID,
            "client_secret": GoogleOAuthSecrets.clientSecret,
            "refresh_token": refresh,
            "grant_type": "refresh_token",
        ], keepRefresh: refresh)
        t.email = email
        tokens = t
        return t.accessToken
    }

    private func tokenRequest(_ form: [String: String], keepRefresh: String?) async throws -> Tokens {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form.map { "\($0.key)=\($0.value.formEncoded)" }.joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONValue.from(data: data))?.objectValue ?? [:]
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let access = json["access_token"]?.stringValue else {
            let msg = json["error_description"]?.stringValue ?? json["error"]?.stringValue ?? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)"
            if json["error"]?.stringValue == "invalid_grant" { tokens = nil }
            throw Failure.server(msg)
        }
        return Tokens(accessToken: access,
                      refreshToken: json["refresh_token"]?.stringValue ?? keepRefresh,
                      expiresAt: Date().addingTimeInterval(TimeInterval(json["expires_in"]?.intValue ?? 3600)),
                      email: nil)
    }

    private func fetchEmail(accessToken: String) async throws -> String? {
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/oauth2/v2/userinfo")!)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try? JSONValue.from(data: data))?["email"]?.stringValue
    }

    private static func randomURLSafe(_ bytes: Int) -> String {
        var d = Data(count: bytes)
        _ = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return d.base64URLEncoded
    }
}

/// 监听 127.0.0.1 的一次性 HTTP 服务，只接 /oauth/callback。
final class LoopbackListener: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "oauth-loopback")
    var onCallback: (([String: String]) -> Void)?

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        params.acceptLocalOnly = true
        let l = try NWListener(using: params)
        listener = l
        l.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
        return try await withCheckedThrowingContinuation { cont in
            var resumed = false
            l.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    cont.resume(returning: l.port?.rawValue ?? 0)
                case .failed(let e):
                    resumed = true
                    cont.resume(throwing: e)
                default: break
                }
            }
            l.start(queue: queue)
        }
    }

    func stop() { listener?.cancel(); listener = nil }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let firstLine = text.split(separator: "\r\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            var query: [String: String]?
            if parts.count >= 2, let comps = URLComponents(string: "http://127.0.0.1" + parts[1]),
               comps.path == "/oauth/callback" {
                query = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            }
            let body = query == nil ? "Not found" :
                "<html><head><meta charset=utf-8><meta name=viewport content='width=device-width'></head><body style='font-family:-apple-system;text-align:center;padding-top:30vh'><h2>登录完成</h2><p>可以回到 Netcatty 了。</p></body></html>"
            let status = query == nil ? "404 Not Found" : "200 OK"
            let resp = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
            if let query { self?.onCallback?(query) }
        }
    }
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension String {
    var formEncoded: String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}
