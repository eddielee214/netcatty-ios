import SwiftUI

/// 新建 / 编辑主机：照桌面版 components/HostDetailsPanel.tsx(+ HostDetailsConnectionSections / HostDetailsAdvancedSections)。
/// 桌面版是右侧 420 宽的 AsidePanel，手机上改成整屏面板；分区卡片(HostDetailsSection：p-3.5 rounded-xl)、
/// 设置行(HostDetailsSettingRow：h-10)、文案都照搬。iOS 不支持的协议(RDP/VNC/Telnet)在协议切换里置灰。
struct HostEditView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ui) private var ui
    @State var host: Host
    @State private var portText = ""
    @State private var showPassword = false
    @State private var showNotesEditor = false
    @State private var newTag = ""
    @State private var newGroup = ""
    @State private var groupPickerOpen = false
    @State private var keyPickerOpen = false

    private var isNew: Bool { vault.host(id: host.id) == nil }
    private var authMethod: String { host.authMethod ?? "auto" }
    private var selectedIdentity: Identity? { host.identityId.flatMap { id in vault.identities.first { $0.id == id } } }
    private var canSave: Bool { !host.hostname.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 16) {
                    general
                    address
                    portCredentials
                    notes
                    deviceType
                    keepalive
                    startupCommand
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            footer
        }
        .background(ui.background)
        .onAppear {
            portText = host.raw["port"] == nil ? "" : String(host.port)
            showNotesEditor = !(host.notes ?? "").isEmpty
        }
        .sheet(isPresented: $keyPickerOpen) { keyPicker.presentationDetents([.medium, .large]) }
    }

    // MARK: AsidePanel 头尾

    private var header: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Lucide("x", size: 16).foregroundStyle(ui.foreground).frame(width: 32, height: 32)
            }
            Text(isNew ? t("hostDetails.title.new") : t("hostDetails.title.details"))
                .font(.ui(14, .semibold)).foregroundStyle(ui.foreground).lineLimit(1)
            Spacer()
            Button(action: save) {
                Lucide("check", size: 16).foregroundStyle(ui.foreground).frame(width: 32, height: 32)
            }
            .disabled(!canSave).opacity(canSave ? 1 : 0.4)
            .accessibilityLabel(t("hostDetails.saveAria"))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(ui.border.opacity(0.6)).frame(height: 0.5) }
    }

    private var footer: some View {
        Button(action: save) {
            Text(t("common.save")).font(.ui(14, .medium)).foregroundStyle(ui.primaryForeground)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(ui.primary, in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .disabled(!canSave).opacity(canSave ? 1 : 0.5)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(ui.border.opacity(0.6)).frame(height: 0.5) }
    }

    // MARK: 通用

    private var general: some View {
        Section_(icon: "settings-2", title: t("hostDetails.section.general")) {
            Field_(placeholder: t("hostDetails.label.placeholder"), text: $host.label)
            HStack(spacing: 8) {
                iconBox("folder-plus")
                Menu {
                    Button(t("vault.hosts.allHosts")) { host.group = nil }
                    ForEach(vault.allGroups, id: \.self) { g in Button(g) { host.group = g } }
                    Divider()
                    Button { groupPickerOpen = true } label: { Label("Create Group", systemImage: "plus") }
                } label: {
                    let g = host.group ?? ""
                    selectTrigger(g.isEmpty ? t("hostDetails.group.placeholder") : g, placeholder: g.isEmpty)
                }
            }
            HStack(alignment: .top, spacing: 8) {
                iconBox("tag")
                VStack(alignment: .leading, spacing: 6) {
                    if !host.tags.isEmpty {
                        FlowTags(tags: host.tags) { tag in host.tags.removeAll { $0 == tag } }
                    }
                    HStack(spacing: 6) {
                        TextField("", text: $newTag, prompt: Text("Add tags...").foregroundStyle(ui.mutedForeground))
                            .font(.ui(14)).foregroundStyle(ui.foreground)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .onSubmit(addTag)
                        if !newTag.isEmpty {
                            Button(action: addTag) { Lucide("plus", size: 14).foregroundStyle(ui.primary) }
                        }
                    }
                    .padding(.horizontal, 12).frame(height: 40)
                    .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border, lineWidth: 1))
                }
            }
        }
        .alert("Create Group", isPresented: $groupPickerOpen) {
            TextField(t("vault.groups.placeholder.example"), text: $newGroup)
            Button(t("common.cancel"), role: .cancel) { newGroup = "" }
            Button(t("common.create")) {
                let g = newGroup.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if !g.isEmpty { host.group = g }
                newGroup = ""
            }
        }
    }

    private func addTag() {
        let tag = newTag.trimmingCharacters(in: .whitespaces)
        if !tag.isEmpty, !host.tags.contains(tag) { host.tags.append(tag) }
        newTag = ""
    }

    // MARK: 地址、端口与凭据

    private var address: some View {
        Section_(icon: "map-pin", title: t("hostDetails.section.address")) {
            Field_(placeholder: t("hostDetails.hostname.placeholder"), text: $host.hostname, keyboard: .URL)
        }
    }

    private static let authChoices: [(String, String)] = [
        ("auto", "hostDetails.auth.auto"), ("password", "hostDetails.auth.passwordOnly"),
        ("key", "hostDetails.auth.key"), ("certificate", "hostDetails.auth.certificate"),
    ]

    private var portCredentials: some View {
        Section_(icon: "key-round", title: t("hostDetails.section.portCredentials")) {
            protocolTabs
            HStack(spacing: 8) {
                Lucide("plug", size: 14).foregroundStyle(ui.mutedForeground)
                Text("SSH on").font(.ui(14, .medium)).foregroundStyle(ui.foreground)
                Spacer()
                TextField("", text: $portText, prompt: Text("22").foregroundStyle(ui.mutedForeground))
                    .keyboardType(.numberPad).multilineTextAlignment(.center)
                    .font(.ui(14)).foregroundStyle(ui.foreground)
                    .frame(width: 90, height: 32)
                    .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border, lineWidth: 1))
                Text(t("hostDetails.port")).font(.ui(12)).foregroundStyle(ui.mutedForeground)
            }
            .padding(.horizontal, 4).frame(height: 40)

            SettingRow_(label: t("hostDetails.auth.method"),
                        hint: t(authMethod == "password" ? "hostDetails.auth.password.desc" : "hostDetails.auth.\(authMethod).desc")) {
                Menu {
                    ForEach(Self.authChoices, id: \.0) { m in
                        Button(t(m.1)) {
                            host.authMethod = m.0
                            if m.0 == "key" || m.0 == "certificate", host.identityFileId == nil { keyPickerOpen = true }
                        }
                    }
                } label: {
                    selectTrigger(t(Self.authChoices.first { $0.0 == authMethod }?.1 ?? "hostDetails.auth.auto"), width: 128, height: 32)
                }
            }

            if let identity = selectedIdentity {
                chip(icon: "user", text: identity.label.isEmpty ? identity.username : identity.label) { host.identityId = nil }
            } else if host.identityId != nil {
                chip(icon: "user", text: t("hostDetails.identity.missing")) { host.identityId = nil }
            } else {
                Field_(placeholder: t("hostDetails.username.placeholder"), text: $host.username)
                if !vault.identities.isEmpty {
                    Menu {
                        ForEach(vault.identities) { i in
                            Button(i.label.isEmpty ? i.username : "\(i.label) (\(i.username))") { host.identityId = i.id }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Lucide("user", size: 14)
                            Text(t("hostDetails.identity.suggestions")).font(.ui(12))
                        }
                        .foregroundStyle(ui.mutedForeground).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    }
                }
                passwordField
                if !(host.password ?? "").isEmpty {
                    HStack {
                        Text(t("hostDetails.password.save")).font(.ui(12)).foregroundStyle(ui.mutedForeground)
                        Spacer()
                        Toggle("", isOn: Binding(get: { host.raw["savePassword"]?.boolValue ?? true },
                                                 set: { host.raw["savePassword"] = .bool($0) })).labelsHidden()
                    }
                    .padding(.vertical, 4)
                }
                if let keyId = host.identityFileId {
                    chip(icon: authMethod == "certificate" ? "shield" : "key",
                         text: vault.keys.first { $0.id == keyId }?.label ?? t("hostDetails.credential.missing"), tint: ui.primary) {
                        host.identityFileId = nil
                    }
                } else {
                    Button { keyPickerOpen = true } label: {
                        HStack(spacing: 8) {
                            Lucide("key", size: 14)
                            Text(t("hostDetails.credential.keyCertificate")).font(.ui(14))
                            Spacer()
                        }
                        .foregroundStyle(ui.foreground).padding(.horizontal, 12).frame(height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
    }

    /// 协议切换(grid-cols-4，bg-secondary/60 p-1)；iOS 只支持 SSH
    private var protocolTabs: some View {
        HStack(spacing: 4) {
            ForEach([("SSH", "shield", "#0EA5E9"), ("RDP", "monitor", "#3B82F6"), ("VNC", "monitor", "#14B8A6"), ("Telnet", "terminal", "#F59E0B")], id: \.0) { p in
                let active = p.0 == "SSH"
                HStack(spacing: 6) {
                    Lucide(p.1, size: 13).foregroundStyle(active ? Color(hex: p.2) : ui.mutedForeground)
                    Text(p.0).font(.ui(12, .medium)).foregroundStyle(active ? ui.foreground : ui.mutedForeground)
                }
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(active ? ui.background : .clear, in: RoundedRectangle(cornerRadius: 6.4, style: .continuous))
                .opacity(active ? 1 : 0.45)
            }
        }
        .padding(4)
        .background(ui.secondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
        .accessibilityLabel(t("hostDetails.protocol.label"))
    }

    private var passwordField: some View {
        let binding = Binding(get: { host.password ?? "" }, set: { host.password = $0 })
        let prompt = Text(t("hostDetails.password.placeholder")).foregroundStyle(ui.mutedForeground)
        return HStack(spacing: 8) {
            Group {
                if showPassword {
                    TextField("", text: binding, prompt: prompt)
                } else {
                    SecureField("", text: binding, prompt: prompt)
                }
            }
            .font(.ui(14)).foregroundStyle(ui.foreground)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button { showPassword.toggle() } label: {
                Lucide(showPassword ? "eye-off" : "eye", size: 16).foregroundStyle(ui.mutedForeground)
            }
            .accessibilityLabel(showPassword ? t("hostDetails.password.hide") : t("hostDetails.password.show"))
        }
        .padding(.horizontal, 12).frame(height: 40)
        .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border, lineWidth: 1))
    }

    private var keyPicker: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t("hostDetails.credential.keyCertificate")).font(.ui(14, .semibold)).foregroundStyle(ui.foreground)
                .padding(16)
            ScrollView {
                VStack(spacing: 2) {
                    if vault.keys.isEmpty {
                        Text(t("common.noResultsFound")).font(.ui(14)).foregroundStyle(ui.mutedForeground).padding(24)
                    }
                    ForEach(vault.keys) { k in
                        Button {
                            host.identityFileId = k.id
                            if authMethod != "certificate" { host.authMethod = "key" }
                            host.raw["identityFilePaths"] = nil
                            keyPickerOpen = false
                        } label: {
                            HStack(spacing: 10) {
                                Lucide("key", size: 14).foregroundStyle(ui.primary)
                                Text(k.label).font(.ui(14)).foregroundStyle(ui.foreground)
                                Spacer()
                                if host.identityFileId == k.id { Lucide("check", size: 14).foregroundStyle(ui.primary) }
                            }
                            .padding(.horizontal, 12).frame(height: 40).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .background(ui.background)
    }

    // MARK: 备注 / 设备类型 / 保活 / 启动命令

    private var notes: some View {
        Section_(icon: "file-text", title: t("hostDetails.notes.label"), hint: t("hostDetails.notes.help"),
                 action: AnyView(Toggle("", isOn: $showNotesEditor).labelsHidden())) {
            if showNotesEditor {
                TextEditor_(text: Binding(get: { host.notes ?? "" }, set: { host.notes = $0.isEmpty ? nil : $0 }),
                            placeholder: t("hostDetails.notes.placeholder"), mono: false)
            }
        }
    }

    private var deviceType: some View {
        Section_(icon: "router", title: t("hostDetails.section.deviceType")) {
            SettingRow_(label: t("hostDetails.deviceType"), hint: t("hostDetails.deviceType.desc")) {
                Toggle("", isOn: Binding(get: { host.raw["deviceType"]?.stringValue == "network" },
                                         set: { host.raw["deviceType"] = .string($0 ? "network" : "general") })).labelsHidden()
            }
            if host.raw["deviceType"]?.stringValue == "network" {
                HStack(alignment: .top, spacing: 8) {
                    Lucide("triangle-alert", size: 14).foregroundStyle(Color(hex: "#EAB308"))
                    Text(t("hostDetails.deviceType.warning")).font(.ui(12)).foregroundStyle(Color(hex: "#CA8A04"))
                }
                .padding(8)
                .background(Color(hex: "#EAB308").opacity(0.1), in: RoundedRectangle(cornerRadius: 6.4))
                .overlay(RoundedRectangle(cornerRadius: 6.4).stroke(Color(hex: "#EAB308").opacity(0.2), lineWidth: 1))
            }
        }
    }

    private var keepalive: some View {
        Section_(icon: "heart-pulse", title: t("hostDetails.section.keepalive")) {
            SettingRow_(label: t("hostDetails.keepalive.override"), hint: t("hostDetails.keepalive.desc")) {
                Toggle("", isOn: Binding(get: { host.raw["keepaliveOverride"]?.boolValue ?? false }, set: { on in
                    host.raw["keepaliveOverride"] = .bool(on)
                    if on {
                        if host.raw["keepaliveInterval"] == nil { host.raw["keepaliveInterval"] = .number(0) }
                        if host.raw["keepaliveCountMax"] == nil { host.raw["keepaliveCountMax"] = .number(3) }
                    }
                })).labelsHidden()
            }
            if host.raw["keepaliveOverride"]?.boolValue == true {
                SettingRow_(label: t("hostDetails.keepalive.interval")) { numberField("keepaliveInterval", range: 0...3600, fallback: 0) }
                SettingRow_(label: t("hostDetails.keepalive.countMax")) { numberField("keepaliveCountMax", range: 1...100, fallback: 3) }
                if (host.raw["keepaliveInterval"]?.intValue ?? 0) == 0 {
                    Text(t("hostDetails.keepalive.disabledHint")).font(.ui(12)).foregroundStyle(ui.mutedForeground).padding(.leading, 4)
                }
            }
        }
    }

    private var startupCommand: some View {
        let mode = host.raw["startupCommandRunMode"]?.stringValue ?? "paste"
        return Section_(icon: "square-terminal", title: t("hostDetails.startupCommand"), hint: t("hostDetails.startupCommand.help")) {
            TextEditor_(text: Binding(get: { host.startupCommand ?? "" }, set: { host.startupCommand = $0.isEmpty ? nil : $0 }),
                        placeholder: t("hostDetails.startupCommand.placeholder"), mono: true)
            SettingRow_(label: t("hostDetails.startupCommand.runMode"), hint: t("hostDetails.startupCommand.runMode.help")) {
                Menu {
                    Button(t("hostDetails.startupCommand.runMode.lineDelay")) { host.raw["startupCommandRunMode"] = .string("lineDelay") }
                    Button(t("hostDetails.startupCommand.runMode.paste")) { host.raw["startupCommandRunMode"] = nil }
                } label: {
                    selectTrigger(t("hostDetails.startupCommand.runMode.\(mode)"), width: 140, height: 32)
                }
            }
        }
    }

    // MARK: 小控件

    private func numberField(_ key: String, range: ClosedRange<Int>, fallback: Int) -> some View {
        TextField("", text: Binding(get: { String(host.raw[key]?.intValue ?? fallback) }, set: { s in
            if let v = Int(s), range.contains(v) { host.raw[key] = .number(Double(v)) }
        }))
        .keyboardType(.numberPad).multilineTextAlignment(.center)
        .font(.ui(12)).foregroundStyle(ui.foreground)
        .frame(width: 96, height: 32)
        .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border, lineWidth: 1))
    }

    private func iconBox(_ icon: String) -> some View {
        Lucide(icon, size: 16).foregroundStyle(ui.mutedForeground)
            .frame(width: 40, height: 40)
            .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border.opacity(0.6), lineWidth: 1))
    }

    private func selectTrigger(_ text: String, placeholder: Bool = false, width: CGFloat? = nil, height: CGFloat = 40) -> some View {
        HStack(spacing: 8) {
            Text(text).font(.ui(14)).foregroundStyle(placeholder ? ui.mutedForeground : ui.foreground).lineLimit(1)
            Spacer(minLength: 0)
            Lucide("chevron-down", size: 14).foregroundStyle(ui.mutedForeground).opacity(0.5)
        }
        .padding(.horizontal, 12)
        .frame(width: width, height: height)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private func chip(icon: String, text: String, tint: Color? = nil, onClear: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Lucide(icon, size: 16).foregroundStyle(tint ?? ui.mutedForeground)
            Text(text).font(.ui(14, .medium)).foregroundStyle(ui.foreground).lineLimit(1)
            Spacer(minLength: 0)
            Button(action: onClear) { Lucide("x", size: 14).foregroundStyle(ui.mutedForeground).frame(width: 32, height: 32) }
                .accessibilityLabel(t("common.clear"))
        }
        .padding(.leading, 12).padding(.trailing, 4).frame(height: 40)
        .background(ui.secondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8.4))
        .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border.opacity(0.7), lineWidth: 1))
    }

    // MARK: 保存(handleSubmit 里和 SSH 相关的部分)

    private func save() {
        let hostname = host.hostname.trimmingCharacters(in: .whitespaces)
        guard !hostname.isEmpty else { return }
        if authMethod == "key" || authMethod == "certificate", host.identityFileId == nil, selectedIdentity == nil {
            toast.error(t("hostDetails.auth.credentialRequired"))
            return
        }
        host.hostname = hostname
        if let p = Int(portText), p > 0 { host.port = p } else { host.raw["port"] = nil }
        let label = host.label.trimmingCharacters(in: .whitespaces)
        host.label = label.isEmpty ? hostname : label
        if host.raw["savePassword"]?.boolValue == false { host.password = nil }
        if host.authMethod != nil, host.raw["authPolicyVersion"] == nil { host.raw["authPolicyVersion"] = .number(1) }
        if host.raw["createdAt"] == nil { host.raw["createdAt"] = .number((Date().timeIntervalSince1970 * 1000).rounded()) }
        vault.save(host)
        dismiss()
    }
}

// MARK: - HostDetailsSection / HostDetailsSettingRow / Input

/// HostDetailsSection：Card p-3.5 space-y-2.5 bg-card border-border/60 rounded-xl，标题 text-xs font-semibold
private struct Section_<Content: View>: View {
    @Environment(\.ui) private var ui
    let icon: String
    let title: String
    var hint: String?
    var action: AnyView?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Lucide(icon, size: 16).foregroundStyle(ui.mutedForeground).frame(width: 16)
                Text(title).font(.ui(12, .semibold)).foregroundStyle(ui.foreground)
                if let hint { HintButton(text: hint) }
                Spacer(minLength: 0)
                if let action { action }
            }
            .frame(minHeight: 20)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ui.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(ui.border.opacity(0.6), lineWidth: 1))
    }
}

/// HostDetailsHelp：桌面版悬停出提示，手机点一下弹出
private struct HintButton: View {
    @Environment(\.ui) private var ui
    let text: String
    @State private var shown = false
    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "questionmark.circle").font(.system(size: 12)).foregroundStyle(ui.mutedForeground)
                .frame(width: 20, height: 20)
        }
        .popover(isPresented: $shown) {
            Text(text).font(.ui(13)).foregroundStyle(ui.foreground).padding(12).frame(maxWidth: 260)
                .presentationCompactAdaptation(.popover)
        }
    }
}

private struct SettingRow_<Trailing: View>: View {
    @Environment(\.ui) private var ui
    let label: String
    var hint: String?
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(label).font(.ui(14, .medium)).foregroundStyle(ui.foreground).lineLimit(1)
                if let hint { HintButton(text: hint) }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 4).frame(minHeight: 40)
    }
}

private struct Field_: View {
    @Environment(\.ui) private var ui
    let placeholder: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(ui.mutedForeground))
            .font(.ui(14)).foregroundStyle(ui.foreground)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(.horizontal, 12).frame(height: 40)
            .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border, lineWidth: 1))
    }
}

private struct TextEditor_: View {
    @Environment(\.ui) private var ui
    @Binding var text: String
    let placeholder: String
    let mono: Bool
    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder).font(mono ? .mono(13) : .ui(14)).foregroundStyle(ui.mutedForeground)
                    .padding(.horizontal, 12).padding(.vertical, 10)
            }
            TextEditor(text: $text)
                .font(mono ? .mono(13) : .ui(14)).foregroundStyle(ui.foreground)
                .scrollContentBackground(.hidden)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal, 7).padding(.vertical, 2)
        }
        .frame(minHeight: 80)
        .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border, lineWidth: 1))
    }
}

/// MultiCombobox 选中的标签(rounded bg-secondary text-xs，带 ×)
private struct FlowTags: View {
    @Environment(\.ui) private var ui
    let tags: [String]
    var onRemove: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    HStack(spacing: 4) {
                        Text(tag).font(.ui(12))
                        Button { onRemove(tag) } label: { Lucide("x", size: 10) }
                    }
                    .foregroundStyle(ui.secondaryForeground)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(ui.secondary, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }
}
