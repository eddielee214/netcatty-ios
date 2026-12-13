import Foundation

/// 任意 JSON 值。桌面版的数据有上百个字段，iOS 只认识其中一部分；
/// 用它原样保存整条记录，改动时只动认识的字段，同步回去不会丢掉桌面版的设置。
enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            // 整数按整数写出，避免 22 变成 22.0
            if n.rounded() == n, abs(n) < 9.0e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    var doubleValue: Double? { if case .number(let n) = self { return n }; return nil }
    var intValue: Int? { doubleValue.map { Int($0) } }
    var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
    var arrayValue: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    var objectValue: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }

    subscript(key: String) -> JSONValue? {
        get { objectValue?[key] }
        set {
            guard case .object(var o) = self else { return }
            o[key] = newValue
            self = .object(o)
        }
    }
}

typealias JSONObject = [String: JSONValue]

extension JSONValue {
    static func from(data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    func data(pretty: Bool = false) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted] : [.sortedKeys]
        return try e.encode(self)
    }

    func jsonString() throws -> String {
        String(decoding: try data(), as: UTF8.self)
    }
}

/// 一条记录(主机 / 密钥 / 身份……)的通用包装：底层是原始 JSON 对象。
protocol JSONRecord: Identifiable, Hashable {
    var raw: JSONObject { get set }
    init(raw: JSONObject)
}

extension JSONRecord {
    var id: String { raw["id"]?.stringValue ?? "" }

    func string(_ key: String) -> String? { raw[key]?.stringValue }
    func int(_ key: String) -> Int? { raw[key]?.intValue }
    func bool(_ key: String) -> Bool? { raw[key]?.boolValue }

    mutating func set(_ key: String, _ value: String?) {
        if let value, !value.isEmpty { raw[key] = .string(value) } else { raw.removeValue(forKey: key) }
    }
    mutating func set(_ key: String, _ value: Int?) {
        if let value { raw[key] = .number(Double(value)) } else { raw.removeValue(forKey: key) }
    }
    mutating func set(_ key: String, _ value: Bool?) {
        if let value { raw[key] = .bool(value) } else { raw.removeValue(forKey: key) }
    }
}
