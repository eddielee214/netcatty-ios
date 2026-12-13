import Citadel
import Foundation
import NIOCore
import Observation

struct RemoteFile: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool
    let isSymlink: Bool
    let size: UInt64?
    let modified: Date?
    let permissions: UInt32?

    var permissionString: String {
        guard let p = permissions else { return "" }
        let chars = Array("rwxrwxrwx")
        return String((0..<9).map { p & (1 << (8 - $0)) != 0 ? chars[$0] : "-" })
    }
}

/// 一台主机的 SFTP 浏览状态(独立的 SSH 连接，不占用终端会话)。
@MainActor @Observable
final class SFTPBrowser {
    enum State: Equatable { case connecting, ready, failed(String) }

    let host: Host
    private(set) var state: State = .connecting
    private(set) var path = "/"
    private(set) var files: [RemoteFile] = []
    private(set) var loading = false
    var showHidden = false
    /// 正在进行的传输：文件名 → 进度(0...1)
    private(set) var transfers: [String: Double] = [:]
    var lastError: String?

    @ObservationIgnored private var client: SSHClient?
    @ObservationIgnored private var sftp: SFTPClient?
    @ObservationIgnored private let connector: SSHConnector

    init(host: Host, connector: SSHConnector) {
        self.host = host
        self.connector = connector
    }

    var visibleFiles: [RemoteFile] {
        files.filter { showHidden || !$0.name.hasPrefix(".") }
    }

    func start() async {
        state = .connecting
        do {
            let client = try await connector.connect(host)
            self.client = client
            let sftp = try await client.openSFTP()
            self.sftp = sftp
            let home = (try? await sftp.getRealPath(atPath: ".")) ?? "/"
            state = .ready
            await open(home)
        } catch {
            state = .failed(SSHConnector.describe(error))
        }
    }

    func stop() {
        let s = sftp, c = client
        sftp = nil; client = nil
        Task { try? await s?.close(); try? await c?.close() }
    }

    func join(_ name: String) -> String {
        path == "/" ? "/" + name : path + "/" + name
    }

    var parentPath: String? {
        guard path != "/" else { return nil }
        let p = (path as NSString).deletingLastPathComponent
        return p.isEmpty ? "/" : p
    }

    func open(_ newPath: String) async {
        guard let sftp else { return }
        loading = true
        defer { loading = false }
        do {
            let names = try await sftp.listDirectory(atPath: newPath)
            let real = (try? await sftp.getRealPath(atPath: newPath)) ?? newPath
            var list: [RemoteFile] = []
            for comp in names.flatMap(\.components) where comp.filename != "." && comp.filename != ".." {
                let perm = comp.attributes.permissions
                let type = perm.map { $0 & 0o170000 }
                let isLink = type == 0o120000 || comp.longname.hasPrefix("l")
                var isDir = type == 0o040000 || comp.longname.hasPrefix("d")
                let full = real == "/" ? "/" + comp.filename : real + "/" + comp.filename
                if isLink, let target = try? await sftp.getAttributes(at: full), let tp = target.permissions {
                    isDir = tp & 0o170000 == 0o040000
                }
                list.append(RemoteFile(name: comp.filename, path: full, isDirectory: isDir, isSymlink: isLink,
                                       size: comp.attributes.size,
                                       modified: comp.attributes.accessModificationTime?.modificationTime,
                                       permissions: perm))
            }
            files = list.sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            path = real
            lastError = nil
        } catch {
            lastError = "打开 \(newPath) 失败：\(SSHConnector.describe(error))"
        }
    }

    func refresh() async { await open(path) }

    func mkdir(_ name: String) async {
        await run { try await $0.createDirectory(atPath: self.join(name)) }
    }

    func rename(_ file: RemoteFile, to name: String) async {
        await run { try await $0.rename(at: file.path, to: self.join(name)) }
    }

    func delete(_ file: RemoteFile) async {
        await run { sftp in
            if file.isDirectory && !file.isSymlink { try await self.removeTree(sftp, file.path) }
            else { try await sftp.remove(at: file.path) }
        }
    }

    private func removeTree(_ sftp: SFTPClient, _ dir: String) async throws {
        for comp in try await sftp.listDirectory(atPath: dir).flatMap(\.components) where comp.filename != "." && comp.filename != ".." {
            let p = dir + "/" + comp.filename
            if (comp.attributes.permissions ?? 0) & 0o170000 == 0o040000 { try await removeTree(sftp, p) }
            else { try await sftp.remove(at: p) }
        }
        try await sftp.rmdir(at: dir)
    }

    private func run(_ op: @escaping (SFTPClient) async throws -> Void) async {
        guard let sftp else { return }
        do { try await op(sftp) } catch { lastError = SSHConnector.describe(error) }
        await refresh()
    }

    /// 下载到 App 临时目录，返回本地文件 URL
    func download(_ file: RemoteFile) async -> URL? {
        guard let sftp else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sftp-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let local = dir.appendingPathComponent(file.name)
        transfers[file.name] = 0
        defer { transfers[file.name] = nil }
        do {
            FileManager.default.createFile(atPath: local.path, contents: nil)
            let handle = try FileHandle(forWritingTo: local)
            defer { try? handle.close() }
            try await sftp.withFile(filePath: file.path, flags: .read) { f in
                let total = file.size ?? 0
                var offset: UInt64 = 0
                while true {
                    let chunk = try await f.read(from: offset, length: 256 * 1024)
                    if chunk.readableBytes == 0 { break }
                    try handle.write(contentsOf: Data(chunk.readableBytesView))
                    offset += UInt64(chunk.readableBytes)
                    if total > 0 { await MainActor.run { self.transfers[file.name] = Double(offset) / Double(total) } }
                }
            }
            return local
        } catch {
            lastError = "下载失败：\(SSHConnector.describe(error))"
            return nil
        }
    }

    /// 上传本地文件到当前目录
    func upload(_ url: URL) async {
        guard let sftp else { return }
        let name = url.lastPathComponent
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        transfers[name] = 0
        defer { transfers[name] = nil }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let total = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
            try await sftp.withFile(filePath: join(name), flags: [.write, .create, .truncate]) { f in
                var offset: UInt64 = 0
                while let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty {
                    try await f.write(ByteBuffer(bytes: data), at: offset)
                    offset += UInt64(data.count)
                    if total > 0 { await MainActor.run { self.transfers[name] = Double(offset) / Double(total) } }
                }
            }
        } catch {
            lastError = "上传 \(name) 失败：\(SSHConnector.describe(error))"
        }
        await refresh()
    }

    /// 读小文本文件(编辑用，上限 2MB)
    func readText(_ file: RemoteFile) async -> String? {
        guard let sftp else { return nil }
        if (file.size ?? 0) > 2_000_000 { lastError = "文件太大(超过 2MB)，不能直接编辑"; return nil }
        do {
            let buf = try await sftp.withFile(filePath: file.path, flags: .read) { try await $0.readAll() }
            guard let s = String(data: Data(buf.readableBytesView), encoding: .utf8) else {
                lastError = "不是 UTF-8 文本文件"
                return nil
            }
            return s
        } catch {
            lastError = "读取失败：\(SSHConnector.describe(error))"
            return nil
        }
    }

    func writeText(_ file: RemoteFile, _ text: String) async -> Bool {
        guard let sftp else { return false }
        do {
            try await sftp.withFile(filePath: file.path, flags: [.write, .create, .truncate]) {
                try await $0.write(ByteBuffer(string: text), at: 0)
            }
            await refresh()
            return true
        } catch {
            lastError = "保存失败：\(SSHConnector.describe(error))"
            return false
        }
    }
}
