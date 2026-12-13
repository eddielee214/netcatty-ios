import Foundation

/// 字段名和桌面版 domain/models/connection.ts 保持一致。
struct Host: JSONRecord {
    var raw: JSONObject

    static func new() -> Host {
        Host(raw: [
            "id": .string(UUID().uuidString.lowercased()),
            "label": .string(""),
            "hostname": .string(""),
            "port": .number(22),
            "username": .string("root"),
            "tags": .array([]),
            "os": .string("linux"),
            "protocol": .string("ssh"),
            "createdAt": .number(Date().timeIntervalSince1970 * 1000),
        ])
    }

    var label: String {
        get { string("label") ?? "" }
        set { raw["label"] = .string(newValue) }
    }
    var hostname: String {
        get { string("hostname") ?? "" }
        set { raw["hostname"] = .string(newValue) }
    }
    var port: Int {
        get { int("port") ?? 22 }
        set { set("port", newValue) }
    }
    var username: String {
        get { string("username") ?? "" }
        set { raw["username"] = .string(newValue) }
    }
    var group: String? {
        get { string("group") }
        set { set("group", newValue) }
    }
    var tags: [String] {
        get { raw["tags"]?.arrayValue?.compactMap(\.stringValue) ?? [] }
        set { raw["tags"] = .array(newValue.map { .string($0) }) }
    }
    var password: String? {
        get { string("password") }
        set { set("password", newValue) }
    }
    /// 'auto' | 'password' | 'key' | 'certificate'
    var authMethod: String? {
        get { string("authMethod") }
        set { set("authMethod", newValue) }
    }
    var identityFileId: String? {
        get { string("identityFileId") }
        set { set("identityFileId", newValue) }
    }
    var identityId: String? {
        get { string("identityId") }
        set { set("identityId", newValue) }
    }
    var proto: String { string("protocol") ?? "ssh" }
    var pinned: Bool {
        get { bool("pinned") ?? false }
        set { set("pinned", newValue ? true : nil) }
    }
    var notes: String? {
        get { string("notes") }
        set { set("notes", newValue) }
    }
    var startupCommand: String? {
        get { string("startupCommand") }
        set { set("startupCommand", newValue) }
    }
    var distro: String? { string("manualDistro") ?? string("distro") }
    var order: Double { raw["order"]?.doubleValue ?? .greatestFiniteMagnitude }
    var createdAt: Double { raw["createdAt"]?.doubleValue ?? 0 }

    /// iOS 版能连的协议：SSH 主机(没写 protocol 的老记录也算 SSH)
    var isSSH: Bool { proto == "ssh" || proto == "mosh" || proto == "et" }
    var displayName: String { label.isEmpty ? hostname : label }
}

struct SSHKey: JSONRecord {
    var raw: JSONObject

    static func new(label: String, type: String, privateKey: String, publicKey: String?) -> SSHKey {
        var k = SSHKey(raw: [
            "id": .string(UUID().uuidString.lowercased()),
            "label": .string(label),
            "type": .string(type),
            "privateKey": .string(privateKey),
            "source": .string("imported"),
            "category": .string("key"),
            "created": .number(Date().timeIntervalSince1970 * 1000),
        ])
        k.set("publicKey", publicKey)
        return k
    }

    var label: String {
        get { string("label") ?? "" }
        set { raw["label"] = .string(newValue) }
    }
    /// 'RSA' | 'ECDSA' | 'ED25519' | 'ED25519-SK' | 'ECDSA-SK'
    var type: String { string("type") ?? "" }
    var privateKey: String { string("privateKey") ?? "" }
    var publicKey: String? { string("publicKey") }
    var passphrase: String? {
        get { string("passphrase") }
        set { set("passphrase", newValue) }
    }
    var category: String { string("category") ?? "key" }
    var order: Double { raw["order"]?.doubleValue ?? .greatestFiniteMagnitude }
}

struct Identity: JSONRecord {
    var raw: JSONObject

    static func new() -> Identity {
        Identity(raw: [
            "id": .string(UUID().uuidString.lowercased()),
            "label": .string(""),
            "username": .string(""),
            "authMethod": .string("password"),
            "created": .number(Date().timeIntervalSince1970 * 1000),
        ])
    }

    var label: String {
        get { string("label") ?? "" }
        set { raw["label"] = .string(newValue) }
    }
    var username: String {
        get { string("username") ?? "" }
        set { raw["username"] = .string(newValue) }
    }
    /// 'password' | 'key' | 'certificate'
    var authMethod: String {
        get { string("authMethod") ?? "password" }
        set { raw["authMethod"] = .string(newValue) }
    }
    var password: String? {
        get { string("password") }
        set { set("password", newValue) }
    }
    var keyId: String? {
        get { string("keyId") }
        set { set("keyId", newValue) }
    }
}

struct KnownHost: JSONRecord {
    var raw: JSONObject

    static func new(hostname: String, port: Int, keyType: String, publicKey: String, fingerprint: String) -> KnownHost {
        let now = Date().timeIntervalSince1970 * 1000
        let suffix = String(UUID().uuidString.lowercased().prefix(9))
        return KnownHost(raw: [
            "id": .string("kh-\(Int64(now))-\(suffix)"),
            "hostname": .string(hostname),
            "port": .number(Double(port)),
            "keyType": .string(keyType),
            "publicKey": .string(publicKey),
            "fingerprint": .string(fingerprint),
            "discoveredAt": .number(now),
        ])
    }

    var hostname: String { string("hostname") ?? "" }
    var port: Int { int("port") ?? 22 }
    var keyType: String { string("keyType") ?? "" }
    var publicKey: String { string("publicKey") ?? "" }
    var fingerprint: String { string("fingerprint") ?? "" }
    var discoveredAt: Double { raw["discoveredAt"]?.doubleValue ?? 0 }
}

struct Snippet: JSONRecord {
    var raw: JSONObject
    var label: String { string("label") ?? "" }
    var command: String { string("command") ?? "" }
}
