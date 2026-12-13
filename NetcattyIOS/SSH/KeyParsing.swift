import Citadel
import Crypto
import Foundation
import NIOCore

/// 把桌面版保存的私钥文本(OpenSSH / PEM)变成 Citadel 的登录方式。
enum KeyParsing {
    enum Failure: LocalizedError {
        case unsupported(String), needPassphrase, badPassphrase, malformed
        var errorDescription: String? {
            switch self {
            case .unsupported(let m): return m
            case .needPassphrase: return "这个私钥有口令保护，请在密钥里填写口令"
            case .badPassphrase: return "私钥口令不对"
            case .malformed: return "私钥格式无法识别"
            }
        }
    }

    static func authMethod(username: String, privateKey text: String, passphrase: String?) throws -> SSHAuthenticationMethod {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }

        if key.contains("BEGIN OPENSSH PRIVATE KEY") {
            let type: SSHKeyType
            do { type = try SSHKeyDetection.detectPrivateKeyType(from: key) }
            catch { throw Failure.malformed }
            do {
                if type == .ed25519 {
                    return .ed25519(username: username, privateKey: try Curve25519.Signing.PrivateKey(sshEd25519: key, decryptionKey: pass))
                } else if type == .rsa {
                    return .rsa(username: username, privateKey: try Insecure.RSA.PrivateKey(sshRsa: key, decryptionKey: pass))
                } else {
                    return try openSSHECDSA(username: username, key: key)
                }
            } catch let e as Failure {
                throw e
            } catch {
                let s = String(describing: error)
                if s.contains("missingDecryptionKey") { throw Failure.needPassphrase }
                if pass != nil { throw Failure.badPassphrase }
                throw Failure.malformed
            }
        }
        if key.contains("BEGIN EC PRIVATE KEY") || key.contains("BEGIN PRIVATE KEY") {
            if let k = try? P256.Signing.PrivateKey(pemRepresentation: key) { return .p256(username: username, privateKey: k) }
            if let k = try? P384.Signing.PrivateKey(pemRepresentation: key) { return .p384(username: username, privateKey: k) }
            if let k = try? P521.Signing.PrivateKey(pemRepresentation: key) { return .p521(username: username, privateKey: k) }
            if let k = try? Curve25519.Signing.PrivateKey(pkcs8PEM: key) { return .ed25519(username: username, privateKey: k) }
            throw Failure.unsupported("这种 PEM 私钥暂不支持，可以在电脑上用 ssh-keygen -p -f 私钥文件 转成 OpenSSH 格式")
        }
        if key.contains("BEGIN RSA PRIVATE KEY") {
            throw Failure.unsupported("旧式 PEM RSA 私钥暂不支持，可以在电脑上用 ssh-keygen -p -f 私钥文件 转成 OpenSSH 格式")
        }
        if key.hasPrefix("PuTTY-User-Key-File") {
            throw Failure.unsupported("PuTTY 私钥(.ppk)暂不支持，请先在桌面版里转换成 OpenSSH 格式")
        }
        throw Failure.malformed
    }

    /// 未加密的 OpenSSH 格式 ECDSA 私钥(Citadel 不支持，自己解析)
    private static func openSSHECDSA(username: String, key: String) throws -> SSHAuthenticationMethod {
        let body = key.components(separatedBy: .newlines).filter { !$0.hasPrefix("-----") }.joined()
        guard let data = Data(base64Encoded: body) else { throw Failure.malformed }
        var r = SSHReader(data: data)
        guard r.readMagic("openssh-key-v1\0") else { throw Failure.malformed }
        let cipher = try r.string()
        _ = try r.string(); _ = try r.bytes()               // kdfname, kdfoptions
        guard cipher == "none" else { throw Failure.unsupported("加了口令的 ECDSA 私钥暂不支持，请改用 ed25519 或去掉口令") }
        _ = try r.uint32(); _ = try r.bytes()               // nkeys, public key
        var p = SSHReader(data: try r.bytes())
        _ = try p.uint32(); _ = try p.uint32()              // checkints
        let type = try p.string()
        _ = try p.string(); _ = try p.bytes()               // curve, Q
        var d = try p.bytes()
        while d.first == 0 { d.removeFirst() }
        func padded(_ n: Int) -> Data { Data(repeating: 0, count: max(0, n - d.count)) + d }
        switch type {
        case "ecdsa-sha2-nistp256": return .p256(username: username, privateKey: try P256.Signing.PrivateKey(rawRepresentation: padded(32)))
        case "ecdsa-sha2-nistp384": return .p384(username: username, privateKey: try P384.Signing.PrivateKey(rawRepresentation: padded(48)))
        case "ecdsa-sha2-nistp521": return .p521(username: username, privateKey: try P521.Signing.PrivateKey(rawRepresentation: padded(66)))
        default: throw Failure.malformed
        }
    }

    // MARK: 生成 ed25519 密钥

    /// 返回 (OpenSSH 格式私钥, 公钥一行)
    static func generateEd25519(comment: String) -> (privateKey: String, publicKey: String) {
        let key = Curve25519.Signing.PrivateKey()
        let pub = key.publicKey.rawRepresentation
        var pubBlob = SSHWriter()
        pubBlob.string("ssh-ed25519"); pubBlob.bytes(pub)

        var priv = SSHWriter()
        let check = UInt32.random(in: 0...UInt32.max)
        priv.uint32(check); priv.uint32(check)
        priv.string("ssh-ed25519"); priv.bytes(pub)
        priv.bytes(key.rawRepresentation + pub)
        priv.string(comment)
        var pad: UInt8 = 1
        while priv.data.count % 8 != 0 { priv.data.append(pad); pad += 1 }

        var out = SSHWriter()
        out.data.append(contentsOf: Array("openssh-key-v1".utf8) + [0])
        out.string("none"); out.string("none"); out.bytes(Data())
        out.uint32(1)
        out.bytes(pubBlob.data)
        out.bytes(priv.data)

        let b64 = out.data.base64EncodedString()
        let lines = stride(from: 0, to: b64.count, by: 70).map { i -> String in
            let s = b64.index(b64.startIndex, offsetBy: i)
            let e = b64.index(s, offsetBy: min(70, b64.count - i))
            return String(b64[s..<e])
        }
        let pem = "-----BEGIN OPENSSH PRIVATE KEY-----\n" + lines.joined(separator: "\n") + "\n-----END OPENSSH PRIVATE KEY-----\n"
        return (pem, "ssh-ed25519 \(pubBlob.data.base64EncodedString()) \(comment)")
    }
}

extension Curve25519.Signing.PrivateKey {
    /// PKCS#8 PEM 的 ed25519 私钥：DER 最后 32 字节是种子
    init(pkcs8PEM pem: String) throws {
        let body = pem.components(separatedBy: .newlines).filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: body), der.count == 48,
              der.range(of: Data([0x06, 0x03, 0x2B, 0x65, 0x70])) != nil else { throw KeyParsing.Failure.malformed }
        try self.init(rawRepresentation: der.suffix(32))
    }
}

struct SSHReader {
    var data: Data
    var offset = 0
    init(data: Data) { self.data = Data(data) }

    mutating func readMagic(_ m: String) -> Bool {
        let bytes = Array(m.utf8)
        guard data.count >= bytes.count, Array(data.prefix(bytes.count)) == bytes else { return false }
        offset = bytes.count
        return true
    }
    mutating func uint32() throws -> UInt32 {
        guard offset + 4 <= data.count else { throw KeyParsing.Failure.malformed }
        let v = data[offset..<offset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        offset += 4
        return v
    }
    mutating func bytes() throws -> Data {
        let n = Int(try uint32())
        guard offset + n <= data.count else { throw KeyParsing.Failure.malformed }
        defer { offset += n }
        return Data(data[offset..<offset + n])
    }
    mutating func string() throws -> String { String(decoding: try bytes(), as: UTF8.self) }
}

struct SSHWriter {
    var data = Data()
    mutating func uint32(_ v: UInt32) { data.append(contentsOf: [UInt8(v >> 24), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)]) }
    mutating func bytes(_ d: Data) { uint32(UInt32(d.count)); data.append(d) }
    mutating func string(_ s: String) { bytes(Data(s.utf8)) }
}
