import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct SFTPView: View {
    let host: Host
    @Environment(\.dismiss) private var dismiss
    @Environment(SessionManager.self) private var sessions
    @State private var browser: SFTPBrowser?

    var body: some View {
        NavigationStack {
            Group {
                if let browser {
                    SFTPBrowserView(browser: browser)
                } else {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { browser?.stop(); dismiss() }
                }
            }
        }
        .task {
            let b = SFTPBrowser(host: host, connector: sessions.connector)
            browser = b
            await b.start()
        }
    }
}

private struct SFTPBrowserView: View {
    @Bindable var browser: SFTPBrowser
    @State private var showImporter = false
    @State private var newFolder = false
    @State private var newName = ""
    @State private var renaming: RemoteFile?
    @State private var deleting: RemoteFile?
    @State private var previewURL: URL?
    @State private var shareURL: URL?
    @State private var editing: (file: RemoteFile, text: String)?

    var body: some View {
        content
            .navigationTitle(browser.host.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showImporter = true } label: { Label("上传文件", systemImage: "square.and.arrow.up") }
                        Button { newName = ""; newFolder = true } label: { Label("新建文件夹", systemImage: "folder.badge.plus") }
                        Toggle(isOn: $browser.showHidden) { Label("显示隐藏文件", systemImage: "eye") }
                        Button { Task { await browser.refresh() } } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    } label: { Image(systemName: "plus.circle") }
                    .disabled(browser.state != .ready)
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    Task { for url in urls { await browser.upload(url) } }
                }
            }
            .alert("新建文件夹", isPresented: $newFolder) {
                TextField("名称", text: $newName).textInputAutocapitalization(.never)
                Button("创建") { let n = newName; Task { await browser.mkdir(n) } }
                Button("取消", role: .cancel) {}
            }
            .alert("重命名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { file in
                TextField("新名称", text: $newName).textInputAutocapitalization(.never)
                Button("确定") { let n = newName; Task { await browser.rename(file, to: n) } }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("删除？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { file in
                Button("删除 \(file.name)", role: .destructive) { Task { await browser.delete(file) } }
            } message: { file in
                Text(file.isDirectory ? "会删除整个文件夹及里面的所有内容" : file.path)
            }
            .alert("出错了", isPresented: Binding(get: { browser.lastError != nil }, set: { if !$0 { browser.lastError = nil } })) {
                Button("好") { browser.lastError = nil }
            } message: { Text(browser.lastError ?? "") }
            .quickLookPreview($previewURL)
            .sheet(item: Binding(get: { shareURL.map(ShareItem.init) }, set: { shareURL = $0?.url })) { item in
                ShareSheet(items: [item.url])
            }
            .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                if let e = editing {
                    TextEditorSheet(file: e.file, text: e.text) { newText in
                        await browser.writeText(e.file, newText)
                    }
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch browser.state {
        case .connecting:
            ProgressView("正在连接 \(browser.host.hostname)…")
        case .failed(let msg):
            ContentUnavailableView {
                Label("连接失败", systemImage: "exclamationmark.triangle")
            } description: { Text(msg) } actions: {
                Button("重试") { Task { await browser.start() } }.buttonStyle(.borderedProminent)
            }
        case .ready:
            List {
                Section {
                    Text(browser.path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    ForEach(browser.transfers.sorted(by: { $0.key < $1.key }), id: \.key) { name, progress in
                        VStack(alignment: .leading) {
                            Text(name).font(.caption)
                            ProgressView(value: progress)
                        }
                    }
                }
                if let parent = browser.parentPath {
                    Button { Task { await browser.open(parent) } } label: {
                        Label("..", systemImage: "arrow.turn.left.up")
                    }
                }
                ForEach(browser.visibleFiles) { file in row(file) }
            }
            .listStyle(.plain)
            .overlay { if browser.loading { ProgressView() } }
            .refreshable { await browser.refresh() }
        }
    }

    private func row(_ file: RemoteFile) -> some View {
        Button {
            if file.isDirectory { Task { await browser.open(file.path) } }
            else { Task { previewURL = await browser.download(file) } }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: file.isDirectory ? "folder.fill" : icon(for: file.name))
                    .foregroundStyle(file.isDirectory ? Color.accentColor : .secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name + (file.isSymlink ? " →" : "")).foregroundStyle(.primary).lineLimit(1)
                    HStack(spacing: 8) {
                        if !file.isDirectory, let size = file.size {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                        }
                        if let d = file.modified { Text(d.formatted(date: .abbreviated, time: .shortened)) }
                        Text(file.permissionString).font(.caption2.monospaced())
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .contextMenu {
            if !file.isDirectory {
                Button { Task { previewURL = await browser.download(file) } } label: { Label("预览", systemImage: "eye") }
                Button { Task { shareURL = await browser.download(file) } } label: { Label("下载 / 分享", systemImage: "square.and.arrow.down") }
                Button {
                    Task { if let t = await browser.readText(file) { editing = (file, t) } }
                } label: { Label("编辑文本", systemImage: "square.and.pencil") }
            }
            Button { newName = file.name; renaming = file } label: { Label("重命名", systemImage: "pencil") }
            Button { UIPasteboard.general.string = file.path } label: { Label("复制路径", systemImage: "doc.on.doc") }
            Button(role: .destructive) { deleting = file } label: { Label("删除", systemImage: "trash") }
        }
        .swipeActions {
            Button(role: .destructive) { deleting = file } label: { Label("删除", systemImage: "trash") }
            if !file.isDirectory {
                Button { Task { shareURL = await browser.download(file) } } label: { Label("下载", systemImage: "square.and.arrow.down") }.tint(.blue)
            }
        }
    }

    private func icon(for name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "heic", "webp": return "photo"
        case "zip", "gz", "tgz", "xz", "bz2", "tar", "7z": return "archivebox"
        case "sh", "py", "js", "ts", "go", "rs", "swift", "c", "h", "json", "yml", "yaml", "toml", "conf", "ini": return "chevron.left.forwardslash.chevron.right"
        case "log", "txt", "md": return "doc.text"
        default: return "doc"
        }
    }
}

private struct ShareItem: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

private struct TextEditorSheet: View {
    let file: RemoteFile
    @State var text: String
    let save: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.system(.footnote, design: .monospaced))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 6)
                .navigationTitle(file.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            saving = true
                            Task { if await save(text) { dismiss() }; saving = false }
                        }
                        .disabled(saving)
                    }
                }
        }
    }
}
