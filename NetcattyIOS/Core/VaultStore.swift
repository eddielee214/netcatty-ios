import Foundation
import Observation

/// 本机的数据仓库：整份就是桌面版同步格式的 SyncPayload(去掉 convergentSync 信封)。
/// iOS 不认识的集合(snippets、notes、settings、portForwardingRules……)原样保留，同步时一起交给合并代码。
@Observable
final class VaultStore {
    static let fileName = "vault.json.enc"

    private(set) var payload: JSONObject
    /// 有尚未同步出去的本地改动
    private(set) var dirty = false
    /// 每次本地改动后回调(用于触发自动同步)
    @ObservationIgnored var onLocalChange: (() -> Void)?

    init() {
        if let data = SecureFile.read(Self.fileName),
           let value = try? JSONValue.from(data: data), let obj = value.objectValue {
            payload = obj["payload"]?.objectValue ?? obj
            dirty = obj["dirty"]?.boolValue ?? false
        } else {
            payload = ["hosts": .array([]), "keys": .array([]), "identities": .array([]),
                       "snippets": .array([]), "customGroups": .array([])]
        }
    }

    // MARK: 读

    private func records<T: JSONRecord>(_ key: String) -> [T] {
        (payload[key]?.arrayValue ?? []).compactMap { $0.objectValue.map(T.init(raw:)) }
    }

    var hosts: [Host] { records("hosts") }
    var keys: [SSHKey] { records("keys") }
    var identities: [Identity] { records("identities") }
    var knownHosts: [KnownHost] { records("knownHosts") }
    var snippets: [Snippet] { records("snippets") }
    /// 桌面版同步过来的设置(主题、字体等)
    var settings: JSONObject? { payload["settings"]?.objectValue }
    /// 原始数组(交给桌面版逻辑用)
    func rawArray(_ key: String) -> [JSONValue] { payload[key]?.arrayValue ?? [] }
    var groupConfigs: [JSONValue] { rawArray("groupConfigs") }
    var proxyProfileIds: [String] { rawArray("proxyProfiles").compactMap { $0["id"]?.stringValue } }
    var customGroups: [String] { payload["customGroups"]?.arrayValue?.compactMap(\.stringValue) ?? [] }

    func host(id: String) -> Host? { hosts.first { $0.id == id } }
    func key(id: String?) -> SSHKey? { id.flatMap { id in keys.first { $0.id == id } } }
    func identity(id: String?) -> Identity? { id.flatMap { id in identities.first { $0.id == id } } }

    /// 所有分组路径(含 customGroups 里的空分组)，按路径排序
    var allGroups: [String] {
        var set = Set(customGroups)
        for h in hosts { if let g = h.group, !g.isEmpty { set.insert(g) } }
        return set.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: 写

    private func upsert<T: JSONRecord>(_ record: T, in key: String) {
        var list = payload[key]?.arrayValue ?? []
        if let i = list.firstIndex(where: { $0["id"]?.stringValue == record.id }) {
            list[i] = .object(record.raw)
        } else {
            list.append(.object(record.raw))
        }
        payload[key] = .array(list)
        commitLocalChange()
    }

    private func remove(id: String, from key: String) {
        let list = (payload[key]?.arrayValue ?? []).filter { $0["id"]?.stringValue != id }
        payload[key] = .array(list)
        commitLocalChange()
    }

    func save(_ host: Host) {
        if let g = host.group, !g.isEmpty, !customGroups.contains(g) {
            payload["customGroups"] = .array((customGroups + [g]).map { .string($0) })
        }
        upsert(host, in: "hosts")
    }
    func delete(host: Host) { remove(id: host.id, from: "hosts") }
    func save(_ key: SSHKey) { upsert(key, in: "keys") }
    func delete(key: SSHKey) { remove(id: key.id, from: "keys") }
    func save(_ identity: Identity) { upsert(identity, in: "identities") }
    func delete(identity: Identity) { remove(id: identity.id, from: "identities") }
    func save(_ knownHost: KnownHost) { upsert(knownHost, in: "knownHosts") }
    func delete(knownHost: KnownHost) { remove(id: knownHost.id, from: "knownHosts") }

    /// 一次替换多个集合(桌面版逻辑算出的新 hosts / groupConfigs / customGroups / snippets)，只提交一次
    func commit(_ changes: JSONObject) {
        for (k, v) in changes { payload[k] = v }
        commitLocalChange()
    }

    /// 改设置里的字段(主题、强调色等)，和桌面版同一份 settings，同步后桌面版也会变
    func updateSettings(_ changes: JSONObject) {
        var s = settings ?? [:]
        for (k, v) in changes { s[k] = v }
        payload["settings"] = .object(s)
        commitLocalChange()
    }

    private func commitLocalChange() {
        dirty = true
        persist()
        onLocalChange?()
    }

    /// 同步开始时取的快照
    func snapshotForSync() -> (payload: JSONObject, token: Int) {
        (payload, changeToken)
    }
    @ObservationIgnored private var changeToken = 0

    /// 用同步结果更新本地。同步期间如果用户又改了数据，就做一次三方合并：
    /// 以同步结果为准，再把"快照 → 现在"之间改动过的记录叠上去，并保持 dirty，下一轮同步再推上去。
    /// 返回 true 表示还有未同步的改动。
    @discardableResult
    func applySyncResult(_ synced: JSONObject, base: (payload: JSONObject, token: Int)) -> Bool {
        if changeToken == base.token {
            payload = synced
            dirty = false
            persist()
            return false
        }
        var merged = synced
        for key in Set(payload.keys).union(base.payload.keys) {
            let mine = payload[key], old = base.payload[key]
            guard mine != old else { continue }
            if let mineList = mine?.arrayValue, mineList.allSatisfy({ $0["id"]?.stringValue != nil }) {
                merged[key] = .array(Self.rebase(mine: mineList, base: old?.arrayValue ?? [], theirs: synced[key]?.arrayValue ?? []))
            } else {
                merged[key] = mine
            }
        }
        payload = merged
        dirty = true
        persist()
        return true
    }

    private static func rebase(mine: [JSONValue], base: [JSONValue], theirs: [JSONValue]) -> [JSONValue] {
        func id(_ v: JSONValue) -> String { v["id"]?.stringValue ?? "" }
        let baseById = Dictionary(base.map { (id($0), $0) }, uniquingKeysWith: { a, _ in a })
        let mineById = Dictionary(mine.map { (id($0), $0) }, uniquingKeysWith: { a, _ in a })
        var out: [JSONValue] = []
        var seen = Set<String>()
        for item in theirs {
            let i = id(item)
            seen.insert(i)
            if baseById[i] != nil && mineById[i] == nil { continue }          // 我在同步期间删了
            if let m = mineById[i], m != baseById[i] { out.append(m) }         // 我在同步期间改了
            else { out.append(item) }
        }
        for item in mine where !seen.contains(id(item)) && baseById[id(item)] == nil {
            out.append(item)                                                   // 我在同步期间新增的
        }
        return out
    }

    func wipe() {
        payload = ["hosts": .array([]), "keys": .array([]), "identities": .array([]),
                   "snippets": .array([]), "customGroups": .array([])]
        dirty = false
        persist()
    }

    private func persist() {
        changeToken += 1
        let doc: JSONValue = .object(["payload": .object(payload), "dirty": .bool(dirty)])
        do { try SecureFile.write(try doc.data(), to: Self.fileName) }
        catch { print("[Vault] 保存失败: \(error)") }
    }
}
