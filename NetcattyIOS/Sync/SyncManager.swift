import Foundation
import Observation
import UIKit

/// 和桌面版通过 Google Drive 同步。一次同步：
/// 下载云端文件 → 用主密码解密 → 交给桌面版的 CRDT 合并代码(本地改动 + 云端状态) → 有变化就加密上传 → 更新本地数据。
@MainActor @Observable
final class SyncManager {
    enum Phase: Equatable { case idle, syncing, failed(String) }

    let oauth = GoogleOAuth()
    private let vault: VaultStore

    private(set) var phase: Phase = .idle
    private(set) var lastSync: Date? = UserDefaults.standard.object(forKey: "lastSync") as? Date {
        didSet { UserDefaults.standard.set(lastSync, forKey: "lastSync") }
    }
    private(set) var lastSummary: String?
    private(set) var signedIn = false
    private(set) var email: String?

    /// 桌面版设置里的"主密码"(加密云端数据用)，存在钥匙串
    var hasMasterPassword: Bool { masterPassword != nil }
    private var masterPassword: String? {
        get { Keychain.string("master-password") }
        set { Keychain.set(newValue, for: "master-password") }
    }

    @ObservationIgnored private var autoSyncTask: Task<Void, Never>?
    private static let replicaFile = "replica.json.enc"
    /// 旧格式同步的 base：上次同步后云端的内容
    private static let baseFile = "legacy-base.json.enc"
    /// 上次同步因"删除过多"被拦下，设置页显示"强制同步"
    private(set) var shrinkBlocked = false
    private(set) var cloudFormat: String?
    private static let appVersion = "ios-" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")

    /// 本机在 CRDT 里的设备 ID
    private var deviceId: String {
        if let id = Keychain.string("device-id") { return id }
        let id = UUID().uuidString.lowercased()
        Keychain.set(id, for: "device-id")
        return id
    }
    private var fileId: String? {
        get { UserDefaults.standard.string(forKey: "driveFileId") }
        set { UserDefaults.standard.set(newValue, forKey: "driveFileId") }
    }

    init(vault: VaultStore) {
        self.vault = vault
        cloudFormat = UserDefaults.standard.string(forKey: "cloudFormat")
        refreshAccount()
        vault.onLocalChange = { [weak self] in self?.scheduleAutoSync() }
    }

    var isConfigured: Bool { signedIn && hasMasterPassword }

    private func refreshAccount() {
        signedIn = oauth.isSignedIn
        email = oauth.email
    }

    func signIn() async {
        do {
            try await oauth.signIn()
            phase = .idle
        } catch GoogleOAuth.Failure.cancelled {
        } catch {
            phase = .failed(error.localizedDescription)
        }
        refreshAccount()
    }

    func signOut() {
        oauth.signOut()
        fileId = nil
        refreshAccount()
    }

    func setMasterPassword(_ password: String) {
        masterPassword = password.isEmpty ? nil : password
        phase = .idle
    }

    /// 断开同步并清掉同步状态(本地数据保留)
    func resetSyncState() {
        SecureFile.remove(Self.replicaFile)
        SecureFile.remove(Self.baseFile)
        fileId = nil
        lastSync = nil
    }

    /// 本地改动后 3 秒自动同步一次(合并连续编辑)
    func scheduleAutoSync() {
        guard isConfigured else { return }
        autoSyncTask?.cancel()
        autoSyncTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await sync()
        }
    }

    func sync(overrideShrink: Bool = false) async {
        guard phase != .syncing else { return }
        guard signedIn else { phase = .failed("请先登录 Google 账号"); return }
        guard let password = masterPassword else { phase = .failed("请先输入桌面版的同步主密码"); return }
        phase = .syncing
        let background = UIApplication.shared.beginBackgroundTask(withName: "sync")
        defer { UIApplication.shared.endBackgroundTask(background) }
        do {
            let pending = try await syncOnce(password: password, overrideShrink: overrideShrink)
            lastSync = Date()
            shrinkBlocked = false
            phase = .idle
            if pending { scheduleAutoSync() }
        } catch {
            let msg = error.localizedDescription
            shrinkBlocked = msg.contains("SHRINK_BLOCKED")
            phase = .failed(msg.replacingOccurrences(of: "SHRINK_BLOCKED: ", with: ""))
        }
        refreshAccount()
    }

    /// 返回 true 表示同步期间本地又有改动，需要再同步一轮
    private func syncOnce(password: String, overrideShrink: Bool) async throws -> Bool {
        let drive = GoogleDrive(accessToken: try await oauth.accessToken())
        if fileId == nil { fileId = try await drive.findFile() }
        var remoteFile: JSONObject?
        if let id = fileId {
            remoteFile = try await drive.download(fileId: id)
            if remoteFile == nil { fileId = try await drive.findFile() }
            if let id = fileId, remoteFile == nil { remoteFile = try await drive.download(fileId: id) }
        }

        let snapshot = vault.snapshotForSync()
        let replicaData = SecureFile.read(Self.replicaFile)
        let baseData = SecureFile.read(Self.baseFile)
        let deviceId = self.deviceId
        let now = (Date().timeIntervalSince1970 * 1000).rounded()

        // 解密和合并都比较重(PBKDF2 60 万次)，放到后台线程
        let remoteMeta = remoteFile?["meta"]?.objectValue
        let output = try await Task.detached(priority: .userInitiated) { () throws -> SyncCore.Output in
            var remote: JSONValue = .null
            if let remoteFile {
                let plain = try SyncCrypto.decrypt(file: remoteFile, password: password)
                let payload = try JSONValue.from(data: plain)
                var meta: JSONObject = [:]
                if let v = remoteMeta?["syncSchemaVersion"] { meta["syncSchemaVersion"] = v }
                remote = .object(["meta": .object(meta), "payload": payload])
            }
            let replica = try replicaData.map { try JSONValue.from(data: $0) } ?? .null
            let base = try baseData.map { try JSONValue.from(data: $0) } ?? .null
            let input: JSONValue = .object([
                "base": base,
                "overrideShrink": .bool(overrideShrink),
                "deviceId": .string(deviceId),
                "now": .number(now),
                "replica": replica,
                "local": .object(snapshot.payload),
                "remote": remote,
            ])
            return try SyncCore.syncCycle(input)
        }.value

        if let upload = output.upload {
            let version = (remoteMeta?["version"]?.intValue ?? 0) + 1
            let schema = upload["convergentSync"]?["schemaVersion"]?.intValue
            let deviceName = UIDevice.current.name
            let file = try await Task.detached(priority: .userInitiated) {
                try SyncCrypto.encrypt(payload: try upload.data(), password: password, version: version,
                                       deviceId: deviceId, deviceName: deviceName,
                                       appVersion: Self.appVersion, schemaVersion: schema)
            }.value
            if let id = fileId {
                try await drive.update(fileId: id, file)
            } else {
                fileId = try await drive.create(file)
            }
        }

        if let replica = output.replica { try SecureFile.write(try replica.data(), to: Self.replicaFile) }
        if let base = output.base { try SecureFile.write(try base.data(), to: Self.baseFile) }
        cloudFormat = output.legacy ? "经典格式" : "v2 合并格式"
        UserDefaults.standard.set(cloudFormat, forKey: "cloudFormat")
        let before = vault.hosts.count
        let pending = vault.applySyncResult(output.local, base: snapshot)
        let after = vault.hosts.count
        lastSummary = "\(after) 台主机 · \(vault.keys.count) 个密钥" + (output.upload != nil ? " · 已上传" : "") +
            (output.conflicts > 0 ? " · \(output.conflicts) 处冲突已按最新修改处理" : "") +
            (after != before ? " (主机 \(before) → \(after))" : "")
        return pending
    }
}
