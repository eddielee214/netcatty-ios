import CryptoKit
import Foundation
import Security

/// iOS 钥匙串的小封装(只存在本机、不进 iCloud 钥匙串)。
enum Keychain {
    private static let service = "netcatty-ios"

    static func data(_ account: String) -> Data? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func set(_ data: Data?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let data else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func string(_ account: String) -> String? {
        data(account).map { String(decoding: $0, as: UTF8.self) }
    }

    static func set(_ string: String?, for account: String) {
        set(string.map { Data($0.utf8) }, for: account)
    }
}

/// 本地数据文件(主机、密钥、同步副本里都有密码和私钥)：
/// 用钥匙串里的随机 AES 密钥加密后写到 Application Support，并开文件保护。
enum SecureFile {
    private static var fileKey: SymmetricKey {
        if let d = Keychain.data("file-key"), d.count == 32 { return SymmetricKey(data: d) }
        let key = SymmetricKey(size: .bits256)
        Keychain.set(key.withUnsafeBytes { Data($0) }, for: "file-key")
        return key
    }

    static var directory: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Netcatty", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func read(_ name: String) -> Data? {
        let url = directory.appendingPathComponent(name)
        guard let sealed = try? Data(contentsOf: url),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? AES.GCM.open(box, using: fileKey) else { return nil }
        return plain
    }

    static func write(_ data: Data, to name: String) throws {
        let url = directory.appendingPathComponent(name)
        let sealed = try AES.GCM.seal(data, using: fileKey)
        try sealed.combined!.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func remove(_ name: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
}
