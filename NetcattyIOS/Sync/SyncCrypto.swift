import CommonCrypto
import CryptoKit
import Foundation

/// 与桌面版 infrastructure/services/EncryptionService.ts 完全一致：
/// PBKDF2-SHA256(默认 600000 次) 派生 256 位密钥，AES-256-GCM，IV 12 字节，salt 32 字节；
/// 密文 = WebCrypto 输出的 ciphertext‖tag(16 字节)，Base64 存放。
enum SyncCrypto {
    static let iterations = 600_000
    static let saltLength = 32
    static let ivLength = 12

    enum Failure: LocalizedError {
        case badFile, wrongPassword, kdf
        var errorDescription: String? {
            switch self {
            case .badFile: return "云端同步文件格式不对"
            case .wrongPassword: return "主密码不对，无法解密云端数据"
            case .kdf: return "密钥派生失败"
            }
        }
    }

    static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        var derived = [UInt8](repeating: 0, count: 32)
        let pw = Array(password.utf8)
        let status = salt.withUnsafeBytes { saltPtr in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                 pw.map { Int8(bitPattern: $0) }, pw.count,
                                 saltPtr.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                                 &derived, derived.count)
        }
        guard status == kCCSuccess else { throw Failure.kdf }
        return SymmetricKey(data: derived)
    }

    /// 解密 SyncedFile，返回明文 JSON(SyncPayload)
    static func decrypt(file: JSONObject, password: String) throws -> Data {
        guard let meta = file["meta"]?.objectValue,
              let saltB64 = meta["salt"]?.stringValue, let salt = Data(base64Encoded: saltB64),
              let ivB64 = meta["iv"]?.stringValue, let iv = Data(base64Encoded: ivB64),
              let ctB64 = file["payload"]?.stringValue, let combined = Data(base64Encoded: ctB64),
              combined.count > 16 else { throw Failure.badFile }
        let key = try deriveKey(password: password, salt: salt,
                                iterations: meta["kdfIterations"]?.intValue ?? iterations)
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv),
                                            ciphertext: combined.prefix(combined.count - 16),
                                            tag: combined.suffix(16))
            return try AES.GCM.open(box, using: key)
        } catch {
            throw Failure.wrongPassword
        }
    }

    /// 加密明文 payload，生成新的 SyncedFile。每次都换新 salt 和 IV(和桌面版一样)。
    static func encrypt(payload: Data, password: String, version: Int, deviceId: String,
                        deviceName: String, appVersion: String, schemaVersion: Int?) throws -> JSONObject {
        var salt = Data(count: saltLength)
        _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, saltLength, $0.baseAddress!) }
        let key = try deriveKey(password: password, salt: salt, iterations: iterations)
        let nonce = AES.GCM.Nonce()
        let box = try AES.GCM.seal(payload, using: key, nonce: nonce)
        var meta: JSONObject = [
            "version": .number(Double(version)),
            "updatedAt": .number((Date().timeIntervalSince1970 * 1000).rounded()),
            "deviceId": .string(deviceId),
            "deviceName": .string(deviceName),
            "appVersion": .string(appVersion),
            "iv": .string(Data(nonce).base64EncodedString()),
            "salt": .string(salt.base64EncodedString()),
            "algorithm": .string("AES-256-GCM"),
            "kdf": .string("PBKDF2"),
            "kdfIterations": .number(Double(iterations)),
        ]
        if let schemaVersion { meta["syncSchemaVersion"] = .number(Double(schemaVersion)) }
        return ["meta": .object(meta), "payload": .string((box.ciphertext + box.tag).base64EncodedString())]
    }
}
