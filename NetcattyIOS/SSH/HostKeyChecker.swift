import Crypto
import Foundation
import NIOCore
import NIOSSH

/// 主机指纹校验，规则同桌面版 electron/bridges/hostKeyVerifier.cjs：
/// 同一 host:port 有指纹相同的记录 → 信任；同类型但指纹不同 → 警告(可能被劫持)；
/// 否则是第一次见到的主机：自动信任并记进 knownHosts(随同步到桌面版)，不打扰用户。
final class HostKeyChecker: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    enum Decision { case trustOnce, trustAndSave, reject }
    struct Prompt: Identifiable {
        let id = UUID()
        let hostname: String
        let port: Int
        let keyType: String
        let fingerprint: String
        /// 有值表示指纹变了(旧指纹)
        let previousFingerprint: String?
        let respond: (Decision) -> Void
    }

    struct Rejected: LocalizedError {
        var errorDescription: String? { "已拒绝该主机指纹，连接已取消" }
    }

    let hostname: String
    let port: Int
    private let knownHosts: [KnownHost]
    private let ask: @MainActor (Prompt) -> Void
    private let save: @MainActor (KnownHost) -> Void
    /// 进度回调：指纹已确认 / 正在等用户确认指纹
    var onVerified: @MainActor (_ note: String) -> Void = { _ in }
    var onAsking: @MainActor () -> Void = {}

    init(hostname: String, port: Int, knownHosts: [KnownHost],
         ask: @escaping @MainActor (Prompt) -> Void, save: @escaping @MainActor (KnownHost) -> Void) {
        self.hostname = hostname
        self.port = port
        self.knownHosts = knownHosts
        self.ask = ask
        self.save = save
    }

    static func fingerprint(blob: Data) -> String {
        Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    static func fingerprint(ofPublicKey line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.uppercased().hasPrefix("SHA256:") { return String(t.dropFirst(7)).replacingOccurrences(of: "=", with: "") }
        let parts = t.split(whereSeparator: \.isWhitespace)
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return nil }
        return fingerprint(blob: blob)
    }

    /// 桌面版 matchesHostAndPort：hostname 可能是 known_hosts 格式("a,b" 或 "[host]:port")，端口没存时按 22
    static func matches(_ k: KnownHost, hostname: String, port: Int) -> Bool {
        let first = (k.hostname.split(separator: ",").first.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
        var name = first.lowercased()
        var patternPort: Int?
        if first.hasPrefix("["), let close = first.firstIndex(of: "]"), first[first.index(after: close)...].hasPrefix(":") {
            name = String(first[first.index(after: first.startIndex)..<close]).lowercased()
            patternPort = Int(first[first.index(close, offsetBy: 2)...])
        }
        guard !name.isEmpty, name != "(hashed)" else { return false }
        let storedPort = k.raw["port"]?.doubleValue.map { Int($0) } ?? patternPort ?? 22
        return name == hostname.trimmingCharacters(in: .whitespaces).lowercased() && storedPort == port
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let line = String(openSSHPublicKey: hostKey)
        let parts = line.split(separator: " ")
        let keyType = parts.first.map(String.init) ?? "unknown"
        let fp = Self.fingerprint(ofPublicKey: line) ?? ""

        let candidates = knownHosts.filter { Self.matches($0, hostname: hostname, port: port) }
        func stored(_ k: KnownHost) -> String {
            let f = k.fingerprint.replacingOccurrences(of: "SHA256:", with: "").replacingOccurrences(of: "=", with: "")
            return f.isEmpty ? (Self.fingerprint(ofPublicKey: k.publicKey) ?? "") : f
        }
        let verified = onVerified
        if candidates.contains(where: { stored($0) == fp }) {
            Task { @MainActor in verified("主机指纹已验证 \(keyType) SHA256:\(fp.prefix(12))…") }
            validationCompletePromise.succeed(())
            return
        }
        let previous = candidates.first(where: { $0.keyType == keyType }).map(stored)
        let hostname = self.hostname, port = self.port
        let save = self.save
        guard previous != nil else {
            // 第一次连接：自动记住指纹，以后只有指纹变了才提醒
            Task { @MainActor in
                save(KnownHost.new(hostname: hostname, port: port, keyType: keyType, publicKey: line, fingerprint: fp))
                verified("首次连接，已记住主机指纹 \(keyType) SHA256:\(fp.prefix(12))…")
            }
            validationCompletePromise.succeed(())
            return
        }
        let prompt = Prompt(hostname: hostname, port: port, keyType: keyType, fingerprint: fp,
                            previousFingerprint: previous) { decision in
            switch decision {
            case .reject:
                validationCompletePromise.fail(Rejected())
            case .trustOnce:
                Task { @MainActor in verified("已信任新的主机指纹(仅本次)") }
                validationCompletePromise.succeed(())
            case .trustAndSave:
                Task { @MainActor in
                    save(KnownHost.new(hostname: hostname, port: port, keyType: keyType, publicKey: line, fingerprint: fp))
                    verified("已信任并保存新的主机指纹")
                }
                validationCompletePromise.succeed(())
            }
        }
        let ask = self.ask, asking = onAsking
        Task { @MainActor in asking(); ask(prompt) }
    }
}
