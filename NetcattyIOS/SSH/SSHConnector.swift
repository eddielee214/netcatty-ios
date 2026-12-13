import Citadel
import Foundation
import NIOCore
import NIOSSH

/// 根据主机配置(含身份、密钥)建立 SSH 连接。终端和 SFTP 共用。
@MainActor
struct SSHConnector {
    let vault: VaultStore
    let prompter: Prompter

    struct ConnectError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private enum Credential {
        case password(String?)
        case key(SSHKey)
    }

    /// 按桌面版的规则决定用户名和登录方式
    private func resolve(_ host: Host) -> (username: String, primary: Credential, fallbackPassword: String?) {
        if let identity = vault.identity(id: host.identityId) {
            let user = identity.username.isEmpty ? host.username : identity.username
            if identity.authMethod != "password", let key = vault.key(id: identity.keyId) {
                return (user, .key(key), identity.password ?? host.password)
            }
            return (user, .password(identity.password ?? host.password), nil)
        }
        let method = host.authMethod ?? "auto"
        let key = vault.key(id: host.identityFileId)
        switch method {
        case "password":
            return (host.username, .password(host.password), nil)
        case "key", "certificate":
            if let key { return (host.username, .key(key), nil) }
            return (host.username, .password(host.password), nil)
        default:
            if let key { return (host.username, .key(key), host.password) }
            return (host.username, .password(host.password), nil)
        }
    }

    /// 连接进度，给终端页的连接动画用
    enum Step {
        case dialing
        case awaitingUser
        case verified(String)
        case authenticating(String)
    }

    func connect(_ host: Host, progress: @escaping @MainActor (Step) -> Void = { _ in }) async throws -> SSHClient {
        let (username, primary, fallback) = resolve(host)
        guard !host.hostname.isEmpty else { throw ConnectError(message: "主机地址是空的") }
        guard !username.isEmpty else { throw ConnectError(message: "没有填用户名") }

        let checker = HostKeyChecker(
            hostname: host.hostname, port: host.port, knownHosts: vault.knownHosts,
            ask: { [prompter] prompt in prompter.hostKey = prompt },
            save: { [vault] known in vault.save(known) })
        checker.onAsking = { progress(.awaitingUser) }
        checker.onVerified = { note in progress(.verified(note)) }

        var methods: [SSHAuthenticationMethod] = []
        switch primary {
        case .key(let key):
            methods.append(try KeyParsing.authMethod(username: username, privateKey: key.privateKey, passphrase: key.passphrase))
            if let fallback, !fallback.isEmpty { methods.append(.passwordBased(username: username, password: fallback)) }
        case .password(let pw):
            var password = pw ?? ""
            if password.isEmpty {
                progress(.awaitingUser)
                guard let typed = await prompter.askPassword(title: "输入密码", message: "\(username)@\(host.hostname)") else {
                    throw ConnectError(message: "已取消")
                }
                password = typed
            }
            methods.append(.passwordBased(username: username, password: password))
        }

        var lastError: Error?
        progress(.dialing)
        for (i, method) in methods.enumerated() {
            let label: String
            switch (primary, i) {
            case (.key(let k), 0): label = "使用密钥「\(k.label)」登录 \(username)"
            default: label = "使用密码登录 \(username)"
            }
            progress(.authenticating(label))
            do {
                var settings = SSHClientSettings(
                    host: host.hostname, port: host.port,
                    authenticationMethod: { method },
                    hostKeyValidator: .custom(checker))
                settings.algorithms = .all
                settings.connectTimeout = .seconds(15)
                return try await SSHClient.connect(to: settings)
            } catch {
                lastError = error
                if error is HostKeyChecker.Rejected { break }
                if !Self.isAuthFailure(error) { break }
            }
        }
        throw ConnectError(message: Self.describe(lastError))
    }

    static func isAuthFailure(_ error: Error?) -> Bool {
        guard let error else { return false }
        let s = String(describing: error)
        return s.contains("allAuthenticationOptionsFailed") || s.contains("authentication") || s.contains("Authentication")
    }

    static func describe(_ error: Error?) -> String {
        guard let error else { return "连接失败" }
        if let e = error as? LocalizedError, let d = e.errorDescription { return d }
        let s = String(describing: error)
        if isAuthFailure(error) { return "登录失败：用户名、密码或密钥不对(RSA 密钥在新版 OpenSSH 上可能被拒绝，建议改用 ed25519)" }
        if s.contains("connectTimeout") || s.contains("timeout") { return "连接超时：\(s)" }
        if s.contains("connectionRefused") || s.contains("Connection refused") { return "连接被拒绝(端口没开或 SSH 没运行)" }
        if s.contains("NXDOMAIN") || s.contains("resolve") { return "找不到这个主机名" }
        return s
    }
}
