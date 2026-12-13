import SwiftUI
import UniformTypeIdentifiers

/// 钥匙串页，照桌面版 KeychainManager：页头(菜单、搜索、新建密钥、新建身份)，密钥/身份卡片网格。
struct KeychainView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.ui) private var ui
    @Environment(\.openVaultMenu) private var openMenu
    @State private var search = ""
    @State private var addingKey = false
    @State private var editingKey: SSHKey?
    @State private var editingIdentity: Identity?

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 12)]
    private var q: String { search.trimmingCharacters(in: .whitespaces).lowercased() }
    private var keys: [SSHKey] {
        vault.keys.filter { q.isEmpty || $0.label.lowercased().contains(q) || $0.type.lowercased().contains(q) }
    }
    private var identities: [Identity] {
        vault.identities.filter { q.isEmpty || $0.label.lowercased().contains(q) || $0.username.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    HeaderIconButton(systemImage: "menu", action: openMenu)
                    VaultSearchField(placeholder: "搜索密钥和身份", text: $search)
                }
                HStack(spacing: 8) {
                    SubtleButton(title: "新建身份", systemImage: "user-plus") { editingIdentity = Identity.new() }
                    Spacer()
                    PrimaryButton(title: "新建密钥") { addingKey = true }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .overlay(alignment: .bottom) { Rectangle().fill(ui.border.opacity(0.4)).frame(height: 0.5) }

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if vault.keys.isEmpty && vault.identities.isEmpty {
                        empty
                    }
                    if !keys.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            title("密钥", keys.count)
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(keys) { key in
                                    card(icon: key.category == "certificate" ? "badge-check" : "key",
                                         tint: Color(hex: key.category == "certificate" ? "#2DD4BF" : "#22D3EE"),
                                         title: key.label, subtitle: "Type \(key.type)") { editingKey = key }
                                        .contextMenu {
                                            if let pub = key.publicKey, !pub.isEmpty {
                                                Button { UIPasteboard.general.string = pub } label: { Label("复制公钥", systemImage: "doc.on.doc") }
                                            }
                                            Button(role: .destructive) { vault.delete(key: key) } label: { Label("删除", systemImage: "trash") }
                                        }
                                }
                            }
                        }
                    }
                    if !identities.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            title("身份", identities.count)
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(identities) { identity in
                                    card(icon: "user-round", tint: ui.primary,
                                         title: identity.label.isEmpty ? identity.username : identity.label,
                                         subtitle: "\(identity.username) · \(identity.authMethod == "password" ? "密码" : "密钥")") { editingIdentity = identity }
                                        .contextMenu {
                                            Button(role: .destructive) { vault.delete(identity: identity) } label: { Label("删除", systemImage: "trash") }
                                        }
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(ui.background)
        .sheet(isPresented: $addingKey) { AddKeyView() }
        .sheet(item: $editingKey) { KeyDetailView(key: $0) }
        .sheet(item: $editingIdentity) { IdentityEditView(identity: $0) }
    }

    private func title(_ text: String, _ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).font(.ui(16, .semibold)).foregroundStyle(ui.mutedForeground)
            Text("\(count)").font(.ui(12)).foregroundStyle(ui.mutedForeground)
        }
    }

    private func card(icon: String, tint: Color, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Lucide(icon, size: 16)
                    .foregroundStyle(ui.isDark ? Color(hex: "#020617") : .white)
                    .frame(width: 44, height: 44)
                    .background(tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.ui(14, .semibold)).foregroundStyle(ui.foreground).lineLimit(1)
                    Text(subtitle).font(.mono(11)).foregroundStyle(ui.mutedForeground).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 68)
            .softCard()
        }
        .buttonStyle(PressableStyle())
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Lucide("shield", size: 32).foregroundStyle(ui.mutedForeground)
                .frame(width: 64, height: 64)
                .background(ui.secondary.opacity(0.8), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text("还没有密钥").font(.ui(16, .semibold)).foregroundStyle(ui.foreground)
            Text("生成一个 ed25519 密钥，或导入已有的私钥。身份 = 用户名 + 密码或密钥，多台主机可以共用。")
                .font(.ui(13)).foregroundStyle(ui.mutedForeground).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 48)
    }
}

/// 已知主机页，照桌面版 KnownHostsManager：卡片(主色 Server 图标、主机名、密钥类型和指纹)
struct KnownHostsView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.ui) private var ui
    @Environment(\.openVaultMenu) private var openMenu
    @State private var search = ""
    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 12)]

    private var items: [KnownHost] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return vault.knownHosts.sorted { $0.discoveredAt > $1.discoveredAt }
            .filter { q.isEmpty || $0.hostname.lowercased().contains(q) || $0.fingerprint.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HeaderIconButton(systemImage: "menu", action: openMenu)
                VaultSearchField(placeholder: "搜索已知主机", text: $search)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .overlay(alignment: .bottom) { Rectangle().fill(ui.border.opacity(0.4)).frame(height: 0.5) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("SSH").font(.ui(16, .semibold)).foregroundStyle(ui.mutedForeground)
                        Text("\(vault.knownHosts.count)").font(.ui(12)).foregroundStyle(ui.mutedForeground)
                    }
                    if vault.knownHosts.isEmpty {
                        Text("连接过并选择「信任并保存」的服务器指纹会出现在这里，和桌面版同步。")
                            .font(.ui(13)).foregroundStyle(ui.mutedForeground).padding(.vertical, 24)
                    }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(items) { k in
                            HStack(spacing: 12) {
                                Lucide("server", size: 18)
                                    .foregroundStyle(ui.primaryForeground)
                                    .frame(width: 44, height: 44)
                                    .background(ui.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(k.port == 22 ? k.hostname : "\(k.hostname):\(k.port)")
                                        .font(.ui(14, .semibold)).foregroundStyle(ui.foreground).lineLimit(1)
                                    Text("\(k.keyType) · SHA256:\(k.fingerprint)")
                                        .font(.mono(11)).foregroundStyle(ui.mutedForeground)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 68)
                            .softCard()
                            .contextMenu {
                                Button { UIPasteboard.general.string = "SHA256:\(k.fingerprint)" } label: { Label("复制指纹", systemImage: "doc.on.doc") }
                                Button(role: .destructive) { vault.delete(knownHost: k) } label: { Label("删除", systemImage: "trash") }
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .background(ui.background)
    }
}

private func detectKeyType(_ text: String) -> String {
    if text.contains("BEGIN OPENSSH PRIVATE KEY") {
        let body = text.components(separatedBy: .newlines).filter { !$0.hasPrefix("-----") }.joined()
        if let data = Data(base64Encoded: body) {
            let s = String(decoding: data.prefix(200), as: UTF8.self)
            if s.contains("ssh-ed25519") { return "ED25519" }
            if s.contains("ecdsa-sha2") { return "ECDSA" }
            if s.contains("ssh-rsa") { return "RSA" }
        }
    }
    if text.contains("BEGIN EC PRIVATE KEY") { return "ECDSA" }
    if text.contains("BEGIN RSA PRIVATE KEY") { return "RSA" }
    return "ED25519"
}

private struct AddKeyView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var privateKey = ""
    @State private var passphrase = ""
    @State private var importing = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        let name = label.isEmpty ? "iPhone ed25519" : label
                        let k = KeyParsing.generateEd25519(comment: name)
                        var key = SSHKey.new(label: name, type: "ED25519", privateKey: k.privateKey, publicKey: k.publicKey)
                        key.raw["source"] = .string("generated")
                        vault.save(key)
                        UIPasteboard.general.string = k.publicKey
                        dismiss()
                    } label: { Label("生成新的 ed25519 密钥", systemImage: "wand.and.stars") }
                } footer: { Text("生成后公钥会复制到剪贴板，贴到服务器的 ~/.ssh/authorized_keys 里即可。") }

                Section("导入已有私钥") {
                    TextField("名称", text: $label)
                    TextEditor(text: $privateKey)
                        .font(.caption.monospaced()).frame(minHeight: 140)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .overlay(alignment: .topLeading) {
                            if privateKey.isEmpty { Text("粘贴私钥(-----BEGIN …)").foregroundStyle(.tertiary).padding(6).allowsHitTesting(false) }
                        }
                    SecureField("口令(没有就留空)", text: $passphrase)
                    Button { importing = true } label: { Label("从文件导入", systemImage: "doc") }
                }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            }
            .navigationTitle("添加密钥")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let s = try? String(contentsOf: url, encoding: .utf8) {
                    privateKey = s
                    if label.isEmpty { label = url.lastPathComponent }
                } else { error = "读不出这个文件" }
            }
        }
    }

    private func save() {
        let text = privateKey.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        do {
            _ = try KeyParsing.authMethod(username: "test", privateKey: text, passphrase: passphrase)
        } catch {
            self.error = error.localizedDescription
            return
        }
        var key = SSHKey.new(label: label.isEmpty ? "导入的密钥" : label, type: detectKeyType(text), privateKey: text, publicKey: nil)
        if !passphrase.isEmpty { key.passphrase = passphrase; key.raw["savePassphrase"] = .bool(true) }
        vault.save(key)
        dismiss()
    }
}

private struct KeyDetailView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss
    @State var key: SSHKey

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名称", text: $key.label)
                    LabeledContent("类型", value: key.type)
                    SecureField("口令", text: Binding(get: { key.passphrase ?? "" }, set: { key.passphrase = $0 }))
                }
                if let pub = key.publicKey, !pub.isEmpty {
                    Section("公钥") {
                        Text(pub).font(.caption2.monospaced()).textSelection(.enabled)
                        Button { UIPasteboard.general.string = pub } label: { Label("复制公钥", systemImage: "doc.on.doc") }
                    }
                }
                Section {
                    Button("删除密钥", role: .destructive) { vault.delete(key: key); dismiss() }
                }
            }
            .navigationTitle(key.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { vault.save(key); dismiss() } }
            }
        }
    }
}

private struct IdentityEditView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss
    @State var identity: Identity

    var body: some View {
        NavigationStack {
            Form {
                TextField("名称", text: $identity.label)
                TextField("用户名", text: $identity.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                Picker("登录方式", selection: $identity.authMethod) {
                    Text("密码").tag("password")
                    Text("密钥").tag("key")
                }
                if identity.authMethod == "password" {
                    SecureField("密码", text: Binding(get: { identity.password ?? "" }, set: { identity.password = $0 }))
                } else {
                    Picker("密钥", selection: Binding(get: { identity.keyId ?? "" }, set: { identity.keyId = $0.isEmpty ? nil : $0 })) {
                        Text("选择密钥").tag("")
                        ForEach(vault.keys) { Text($0.label).tag($0.id) }
                    }
                }
            }
            .navigationTitle(vault.identity(id: identity.id) == nil ? "新建身份" : "编辑身份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { vault.save(identity); dismiss() }.disabled(identity.username.isEmpty)
                }
            }
        }
    }
}
