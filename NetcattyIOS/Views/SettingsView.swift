import SwiftUI

/// 设置页：结构照桌面版 SettingsPage(应用 / 外观 / 终端 / 同步与云)。
/// 外观改的是 vault 里的 settings，和桌面版同一份，同步后两边一致。
struct SettingsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case app, appearance, terminal, sync
        var id: String { rawValue }
        var title: String {
            switch self { case .app: "应用"; case .appearance: "外观"; case .terminal: "终端"; case .sync: "同步与云" }
        }
        var icon: String {
            switch self { case .app: "app-window"; case .appearance: "palette"; case .terminal: "square-terminal"; case .sync: "cloud" }
        }
    }

    @Environment(\.ui) private var ui
    @Environment(\.openVaultMenu) private var openMenu
    @State private var tab: Tab = .appearance

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HeaderIconButton(systemImage: "menu", action: openMenu)
                Text("设置").font(.ui(18, .semibold)).foregroundStyle(ui.foreground)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Tab.allCases) { t in
                        Button { tab = t } label: {
                            HStack(spacing: 6) {
                                Lucide(t.icon, size: 14)
                                Text(t.title).font(.ui(14, .medium))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .foregroundStyle(tab == t ? ui.foreground : ui.mutedForeground)
                            .background(tab == t ? ui.secondary : .clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 8)

            Rectangle().fill(ui.border).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch tab {
                    case .app: AppSettingsTab()
                    case .appearance: AppearanceSettingsTab()
                    case .terminal: TerminalSettingsTab()
                    case .sync: SyncSettingsTab()
                    }
                }
                .padding(16)
                .padding(.bottom, 24)
            }
        }
        .background(ui.background)
    }
}

// MARK: - 桌面版 settings-ui 组件

/// SectionHeader：text-sm font-semibold mb-3
private struct SettingsHeader: View {
    @Environment(\.ui) private var ui
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.ui(14, .semibold)).foregroundStyle(ui.foreground).padding(.bottom, -12)
    }
}

/// SettingCard divided：rounded-lg border bg-card px-4，行间 divide-y
private struct SettingsCard<Content: View>: View {
    @Environment(\.ui) private var ui
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(Array(subviews.enumerated()), id: \.offset) { i, v in
                    if i > 0 { Rectangle().fill(ui.border).frame(height: 1) }
                    v
                }
            }
        }
        .padding(.horizontal, 16)
        .background(ui.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ui.border))
    }
}

/// SettingRow：py-3 gap-4，标题 text-sm font-medium，说明 text-xs muted
private struct SettingsRow<Trailing: View>: View {
    @Environment(\.ui) private var ui
    let label: String
    var description: String?
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.ui(14, .medium)).foregroundStyle(ui.foreground)
                if let description {
                    Text(description).font(.ui(12)).foregroundStyle(ui.mutedForeground).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, 12)
    }
}

/// 桌面版 Toggle：h-5 w-9，开 bg-primary，关 bg-input，圆点 bg-background
struct DesktopToggle: View {
    @Environment(\.ui) private var ui
    @Binding var isOn: Bool
    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? ui.primary : ui.border)
                Circle().fill(ui.background).frame(width: 16, height: 16).shadow(color: .black.opacity(0.25), radius: 2, y: 1).padding(2)
            }
            .frame(width: 36, height: 20)
        }
        .buttonStyle(.plain)
    }
}

/// 外观页的「浅色 / 系统 / 深色」分段按钮
private struct ModeSegment: View {
    @Environment(\.ui) private var ui
    let value: String
    let onChange: (String) -> Void
    private let options: [(String, String, String)] = [("light", "sun", "浅色"), ("system", "monitor", "系统"), ("dark", "moon", "深色")]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { opt in
                Button { onChange(opt.0) } label: {
                    HStack(spacing: 6) {
                        Lucide(opt.1, size: 14)
                        Text(opt.2).font(.ui(12, .medium))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .foregroundStyle(value == opt.0 ? ui.foreground : ui.mutedForeground)
                    .background(value == opt.0 ? ui.background : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .shadow(color: value == opt.0 ? .black.opacity(0.15) : .clear, radius: 1, y: 1)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .fixedSize()
        .background(ui.muted.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ui.border))
    }
}

/// 桌面版色块：w-6 h-6 rounded-full，选中 ring-2 ring-offset-2 ring-foreground scale-110 + 白色勾
private struct Swatch: View {
    @Environment(\.ui) private var ui
    let color: Color
    let selected: Bool
    var bordered = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .overlay(Circle().strokeBorder(bordered ? ui.border.opacity(0.7) : .clear))
                .overlay {
                    if selected { Lucide("check", size: 10).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 1) }
                }
                .frame(width: 24, height: 24)
                .padding(2)
                .overlay {
                    if selected { Circle().strokeBorder(ui.foreground, lineWidth: 2).padding(-2) }
                }
                .scaleEffect(selected ? 1.1 : 1)
                .frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 应用

private struct AppSettingsTab: View {
    @Environment(\.ui) private var ui
    @Environment(\.openURL) private var openURL
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    var body: some View {
        HStack(spacing: 16) {
            AppLogo(size: 64)
            VStack(alignment: .leading, spacing: 4) {
                AppWordmark(height: 30)
                Text(version).font(.ui(14)).foregroundStyle(ui.mutedForeground)
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            link("bug", "反馈问题", "在 GitHub 提交 issue", "https://github.com/binaricat/Netcatty/issues/new")
            link("message-circle", "社区", "GitHub Discussions", "https://github.com/binaricat/Netcatty/discussions")
            link("github", "GitHub", "源代码", "https://github.com/binaricat/Netcatty")
            link("newspaper", "更新内容", "查看发布说明", "https://github.com/binaricat/Netcatty/releases")
        }
        Text("Netcatty iOS 基于 Netcatty(GPL-3.0)，同步合并直接使用桌面版的代码。")
            .font(.ui(12)).foregroundStyle(ui.mutedForeground)
    }

    private func link(_ icon: String, _ title: String, _ sub: String, _ url: String) -> some View {
        Button { if let u = URL(string: url) { openURL(u) } } label: {
            HStack(spacing: 14) {
                Lucide(icon, size: 20).foregroundStyle(ui.foreground).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ui(15, .medium)).foregroundStyle(ui.foreground)
                    Text(sub).font(.ui(13)).foregroundStyle(ui.mutedForeground)
                }
                Spacer()
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 外观

private struct AppearanceSettingsTab: View {
    @Environment(\.ui) private var ui
    @Environment(VaultStore.self) private var vault

    static let accentColors: [(String, String)] = [
        ("Sky", "199 89% 48%"), ("Blue", "221.2 83.2% 53.3%"), ("Indigo", "234 89% 62%"),
        ("Violet", "262.1 83.3% 57.8%"), ("Purple", "271 81% 56%"), ("Fuchsia", "292 84% 61%"),
        ("Pink", "330 81% 60%"), ("Rose", "346.8 77.2% 49.8%"), ("Red", "0 84.2% 60.2%"),
        ("Orange", "24.6 95% 53.1%"), ("Amber", "38 92% 50%"), ("Yellow", "48 96% 53%"),
        ("Lime", "84 81% 44%"), ("Green", "142.1 76.2% 36.3%"), ("Emerald", "160 84% 39%"),
        ("Teal", "173 80% 40%"), ("Cyan", "189 94% 43%"), ("Slate", "215 16% 47%"),
    ]

    private var s: JSONObject { vault.settings ?? [:] }
    private var mode: String { s["theme"]?.stringValue ?? "system" }
    private var themeKey: String { ui.isDark ? "darkUiThemeId" : "lightUiThemeId" }
    private var themeID: String { s[themeKey]?.stringValue ?? (ui.isDark ? "midnight" : "snow") }
    private var customOn: Bool { s["accentMode"]?.stringValue == "custom" }
    private var customAccent: String { s["customAccent"]?.stringValue ?? "221.2 83.2% 53.3%" }

    var body: some View {
        SettingsHeader("界面主题")
        SettingsCard {
            SettingsRow(label: "主题") {
                ModeSegment(value: mode) { vault.updateSettings(["theme": .string($0)]) }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(ui.isDark ? "深色主题" : "浅色主题").font(.ui(14, .medium)).foregroundStyle(ui.foreground)
                let presets = ui.isDark ? UiThemes.all.dark : UiThemes.all.light
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 32, maximum: 32), spacing: 4)], spacing: 4) {
                    ForEach(presets) { p in
                        Swatch(color: Color(hsl: p.tokens["background"] ?? "") ?? .gray, selected: p.id == themeID) {
                            vault.updateSettings([themeKey: .string(p.id)])
                        }
                    }
                }
                if let name = presets.first(where: { $0.id == themeID })?.name {
                    Text(name).font(.ui(12)).foregroundStyle(ui.mutedForeground)
                }
            }
            .padding(.vertical, 12)
            SettingsRow(label: "使用自定义强调色", description: "覆盖主题自带的强调色") {
                DesktopToggle(isOn: Binding(get: { customOn }, set: { on in
                    var c: JSONObject = ["accentMode": .string(on ? "custom" : "theme")]
                    if on, s["customAccent"] == nil { c["customAccent"] = .string(customAccent) }
                    vault.updateSettings(c)
                }))
            }
            if customOn {
                VStack(alignment: .leading, spacing: 8) {
                    Text("自定义强调色").font(.ui(14, .medium)).foregroundStyle(ui.foreground)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 32, maximum: 32), spacing: 4)], spacing: 4) {
                        ForEach(Self.accentColors, id: \.0) { c in
                            Swatch(color: Color(hsl: c.1) ?? .gray, selected: customAccent == c.1, bordered: false) {
                                vault.updateSettings(["customAccent": .string(c.1)])
                            }
                        }
                        if !Self.accentColors.contains(where: { $0.1 == customAccent }) {
                            Swatch(color: Color(hsl: customAccent) ?? .gray, selected: true, bordered: false) {}
                        }
                    }
                }
                .padding(.vertical, 12)
            }
        }
        Text("和桌面版「设置 → 外观」是同一份设置，改动会同步到电脑。")
            .font(.ui(12)).foregroundStyle(ui.mutedForeground)
    }
}

// MARK: - 终端

private struct TerminalSettingsTab: View {
    @Environment(\.ui) private var ui
    @Environment(VaultStore.self) private var vault
    @Environment(SessionManager.self) private var sessions
    @State private var fontSize = TerminalPrefs.fontSize
    @State private var themeID = TerminalTheme.iosOverride ?? ""
    @State private var notifyOn = TerminalNotifier.enabled
    @State private var keepAliveOn = BackgroundKeeper.enabled

    var body: some View {
        SettingsHeader("终端外观")
        SettingsCard {
            SettingsRow(label: "终端主题", description: "默认跟随桌面版的终端主题") {
                Menu {
                    Picker("终端主题", selection: $themeID) {
                        Text("跟随桌面版(\(TerminalTheme.current(settings: vault.settings).name))").tag("")
                        ForEach(TerminalTheme.builtins) { Text($0.name).tag($0.id) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(themeID.isEmpty ? "跟随桌面版" : (TerminalTheme.builtins.first { $0.id == themeID }?.name ?? themeID))
                            .font(.ui(14)).lineLimit(1)
                        Lucide("chevron-down", size: 14).opacity(0.5)
                    }
                    .foregroundStyle(ui.foreground)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ui.border))
                }
            }
            SettingsRow(label: "字体大小") {
                HStack(spacing: 0) {
                    stepButton(minus: true) { fontSize = max(8, fontSize - 1) }
                    Text("\(fontSize)").font(.mono(14)).foregroundStyle(ui.foreground).frame(width: 36)
                    stepButton(minus: false) { fontSize = min(24, fontSize + 1) }
                }
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ui.border))
            }
        }
        SettingsHeader("终端行为")
        SettingsCard {
            SettingsRow(label: "命令补全", description: "根据历史命令和服务器上的路径给出补全建议") {
                // 和桌面版同一个设置：settings.terminalSettings.autocompleteEnabled(会同步)
                DesktopToggle(isOn: Binding(
                    get: { vault.settings?["terminalSettings"]?.objectValue?["autocompleteEnabled"]?.boolValue ?? true },
                    set: { v in
                        var ts = vault.settings?["terminalSettings"]?.objectValue ?? [:]
                        ts["autocompleteEnabled"] = .bool(v)
                        vault.updateSettings(["terminalSettings": .object(ts)])
                        sessions.refreshAutocompleteSettings()
                    }))
            }
            SettingsRow(label: "终端通知", description: "Claude 回复完成、需要确认，或程序发出通知时提醒") {
                DesktopToggle(isOn: $notifyOn)
            }
            SettingsRow(label: "后台保持连接", description: "切到别的 App 后连接不断，Claude 回复完成也能通知。靠后台播放静音实现，会多耗一点电；关掉后只能在后台撑约 30 秒") {
                DesktopToggle(isOn: $keepAliveOn)
            }
        }
        .onChange(of: keepAliveOn) { _, v in BackgroundKeeper.enabled = v }
        .onChange(of: themeID) { _, v in
            TerminalTheme.iosOverride = v.isEmpty ? nil : v
            for s in sessions.sessions { s.applyTheme() }
        }
        .onChange(of: fontSize) { _, v in TerminalPrefs.fontSize = v; for s in sessions.sessions { s.applyTheme() } }
        .onChange(of: notifyOn) { _, v in TerminalNotifier.enabled = v; if v { TerminalNotifier.requestPermission() } }
    }

    private func stepButton(minus: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if minus { Rectangle().frame(width: 10, height: 2) } else { Lucide("plus", size: 14) }
            }
            .foregroundStyle(ui.foreground)
            .frame(width: 36, height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 同步与云

private struct SyncSettingsTab: View {
    @Environment(\.ui) private var ui
    @Environment(SyncManager.self) private var sync
    @Environment(VaultStore.self) private var vault
    @State private var enteringPassword = false
    @State private var password = ""
    @State private var confirmWipe = false

    var body: some View {
        SettingsHeader("Google Drive")
        SettingsCard {
            if sync.signedIn {
                SettingsRow(label: "Google 账号", description: sync.email ?? "已登录") {
                    SubtleButton(title: "退出") { sync.signOut() }
                }
            } else {
                SettingsRow(label: "Google 账号", description: "用和电脑上 Netcatty 同一个账号") {
                    PrimaryButton(title: "登录", systemImage: "log-in") { Task { await sync.signIn() } }
                }
            }
            SettingsRow(label: "同步主密码", description: sync.hasMasterPassword ? "已设置" : "填入桌面版「同步与云」里设置的主密码") {
                SubtleButton(title: sync.hasMasterPassword ? "修改" : "设置") {
                    password = ""
                    enteringPassword = true
                }
            }
            SettingsRow(label: "立即同步", description: status) {
                if sync.phase == .syncing {
                    ProgressView().frame(width: 36)
                } else {
                    SubtleButton(title: "同步", systemImage: "refresh-ccw") { Task { await sync.sync() } }
                        .disabled(!sync.isConfigured)
                        .opacity(sync.isConfigured ? 1 : 0.5)
                }
            }
            if sync.shrinkBlocked {
                SettingsRow(label: "云端数据比本地少很多", description: "为防止误删暂停了同步。确认要删除后再强制同步。") {
                    Button("强制同步") { Task { await sync.sync(overrideShrink: true) } }
                        .font(.ui(14, .medium)).foregroundStyle(ui.destructive)
                }
            }
        }
        if case .failed(let msg) = sync.phase {
            Text(msg).font(.ui(12)).foregroundStyle(ui.destructive)
        }
        Text("和电脑上的 Netcatty 用同一个 Google 账号、同一个主密码，数据端到端加密，合并规则与桌面版一致。改动会在几秒后自动同步，回到 App 时也会同步。")
            .font(.ui(12)).foregroundStyle(ui.mutedForeground)

        SettingsHeader("本机数据")
        SettingsCard {
            SettingsRow(label: "清空本机数据", description: "只删除这台 iPhone 上的数据和同步状态，不影响云端和电脑") {
                Button("清空") { confirmWipe = true }
                    .font(.ui(14, .medium)).foregroundStyle(ui.destructive)
            }
        }
        .alert("同步主密码", isPresented: $enteringPassword) {
            SecureField("桌面版设置的主密码", text: $password)
            Button("保存") { sync.setMasterPassword(password); Task { await sync.sync() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("在电脑上 Netcatty → 设置 → 同步与云里设置的那个主密码。")
        }
        .confirmationDialog("清空本机数据？", isPresented: $confirmWipe, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                vault.wipe()
                sync.resetSyncState()
            }
        }
    }

    private var status: String {
        if !sync.isConfigured { return sync.signedIn ? "还差同步主密码" : "先登录 Google 账号" }
        var parts: [String] = []
        if let last = sync.lastSync { parts.append("上次同步 " + last.formatted(.relative(presentation: .named))) }
        if let f = sync.cloudFormat { parts.append("云端格式 \(f)") }
        if vault.dirty { parts.append("有本地改动未同步") }
        return parts.isEmpty ? "尚未同步" : parts.joined(separator: " · ")
    }
}
