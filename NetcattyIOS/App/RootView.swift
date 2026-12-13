import SwiftUI

/// 桌面版 Vault 的分区 id(domain/vaultNavConfig.ts 的 BuiltinVaultNavId)+ 设置
enum VaultPage: String, Hashable, CaseIterable {
    case hosts, keys, proxies, port, snippets, notes, knownhosts, logs, settings
    /// VaultViewLayout navDescriptorById 的文案和图标
    var title: String {
        switch self {
        case .hosts: t("vault.nav.hosts"); case .keys: t("vault.nav.keychain"); case .proxies: t("vault.nav.proxies")
        case .port: t("vault.nav.portForwarding"); case .snippets: t("vault.nav.scripts"); case .notes: t("vault.nav.notes")
        case .knownhosts: t("vault.nav.knownHosts"); case .logs: t("vault.nav.logs"); case .settings: t("common.settings")
        }
    }
    var icon: String {
        switch self {
        case .hosts: "layout-grid"; case .keys: "key"; case .proxies: "globe"; case .port: "plug"; case .snippets: "file-code"
        case .notes: "notebook-text"; case .knownhosts: "book-marked"; case .logs: "activity"; case .settings: "settings"
        }
    }
}

/// 侧边栏顺序/隐藏配置：桌面版 useVaultNavConfig，逻辑跑 domain/vaultNavConfig.ts(ui-core.js)，存同名键
@MainActor @Observable
final class VaultNavConfig {
    static let storageKey = "netcatty_vault_nav_config_v1"
    private(set) var json: String

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.storageKey) ?? ""
        json = DesktopUI.shared.call("navNormalize", [saved])?.toString() ?? "{}"
    }

    private func ids(_ fn: String) -> [VaultPage] {
        let list = (try? JSONDecoder().decode([String].self, from: Data((DesktopUI.shared.call(fn, [json])?.toString() ?? "[]").utf8))) ?? []
        return list.compactMap(VaultPage.init(rawValue:))
    }
    var visible: [VaultPage] { ids("navVisible") }
    var manageable: [VaultPage] { ids("navManageable") }
    var isCustomized: Bool { DesktopUI.shared.call("navIsCustom", [json])?.toBool() ?? false }
    func canHide(_ p: VaultPage) -> Bool { DesktopUI.shared.call("navCanHide", [json, p.rawValue])?.toBool() ?? false }
    func isLocked(_ p: VaultPage) -> Bool { p == .hosts }

    func toggle(_ p: VaultPage) { save(DesktopUI.shared.call("navToggle", [json, p.rawValue])?.toString()) }
    func move(_ p: VaultPage, _ dir: String, scope: [VaultPage]) {
        save(DesktopUI.shared.call("navMove", [json, p.rawValue, dir, DesktopUI.json(scope.map { JSONValue.string($0.rawValue) })])?.toString())
    }
    func reset() { save(DesktopUI.shared.call("navReset", [])?.toString()) }

    private func save(_ next: String?) {
        guard let next else { return }
        json = next
        UserDefaults.standard.set(next, forKey: Self.storageKey)
    }
}

extension EnvironmentValues {
    @Entry var openVaultMenu: () -> Void = {}
}

/// 整体布局照桌面版：顶部标签栏(Vaults + 每个终端会话一个标签)，Vaults 里是左侧栏 + 页面。
/// 手机上左侧栏收进左上角的菜单按钮，点开从左边滑出。
struct RootView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Prompter.self) private var prompter
    @Environment(SessionManager.self) private var sessions
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingVault = true
    @State private var page: VaultPage = .hosts
    @State private var menuOpen = false
    @State private var typedPassword = ""

    var body: some View {
        let theme = AppTheme.resolve(settings: vault.settings, systemDark: colorScheme == .dark)
        content
            .toastHost()
            .environment(\.ui, theme)
            .tint(theme.primary)
            .preferredColorScheme(AppTheme.forcedScheme(settings: vault.settings))
    }

    @ViewBuilder private var content: some View {
        @Bindable var prompter = prompter
        Shell(showingVault: $showingVault, page: $page, menuOpen: $menuOpen)
        #if DEBUG
        .task { debugAutoConnect() }
        #endif
        .alert(hostKeyTitle, isPresented: Binding(get: { prompter.hostKey != nil }, set: { if !$0 { prompter.hostKey = nil } }),
               presenting: prompter.hostKey) { p in
            Button("信任并保存") { p.respond(.trustAndSave); prompter.hostKey = nil }
            Button("仅这一次") { p.respond(.trustOnce); prompter.hostKey = nil }
            Button("取消连接", role: .cancel) { p.respond(.reject); prompter.hostKey = nil }
        } message: { p in
            if let old = p.previousFingerprint {
                Text("⚠️ \(p.hostname):\(p.port) 的主机指纹和之前保存的不一样，可能有人在劫持连接。\n\n旧：SHA256:\(old)\n新：SHA256:\(p.fingerprint)\n(\(p.keyType))")
            } else {
                Text("第一次连接 \(p.hostname):\(p.port)\n\n\(p.keyType)\nSHA256:\(p.fingerprint)")
            }
        }
        .alert(prompter.password?.title ?? "", isPresented: Binding(get: { prompter.password != nil }, set: { if !$0 { prompter.password = nil } }),
               presenting: prompter.password) { p in
            SecureField("密码", text: $typedPassword)
            Button("连接") { p.respond(typedPassword); typedPassword = ""; prompter.password = nil }
            Button("取消", role: .cancel) { p.respond(nil); typedPassword = ""; prompter.password = nil }
        } message: { p in
            Text(p.message)
        }
    }

    #if DEBUG
    /// 开发用：模拟器里通过环境变量自动连一台测试主机(NETCATTY_DEBUG_HOST=host:port:user，NETCATTY_DEBUG_KEY=私钥文件)
    private func debugAutoConnect() {
        let env = ProcessInfo.processInfo.environment
        if env["NETCATTY_DEBUG_DEMO"] != nil, vault.hosts.isEmpty {
            // (名称, 地址, 发行版, 最近连接, 分组, 置顶)
            let demo: [(String, String, String?, Bool, String?, Bool)] = [
                ("Evoxt-日本", "203.0.113.10", "debian", true, "生产/日本", true),
                ("Bage-新加坡", "203.0.113.24", "debian", true, "生产/新加坡", false),
                ("Amazon-香港", "198.51.100.7", nil, false, "生产", false),
                ("Evoxt-韩国", "198.51.100.42", "ubuntu", false, "测试", false),
                ("DMIT-美国", "192.0.2.88", "debian", false, nil, false),
                ("Oracle-首尔", "192.0.2.120", "ubuntu", false, "测试", false),
                ("NAS", "192.168.1.20", "arch", true, nil, false),
            ]
            for (i, d) in demo.enumerated() {
                var h = Host.new(); h.label = d.0; h.hostname = d.1; h.username = "root"
                if let distro = d.2 { h.raw["distro"] = .string(distro) }
                if d.3 { h.raw["lastConnectedAt"] = .number(Double(1_765_000_000_000 - i)) }
                h.group = d.4
                h.pinned = d.5
                vault.save(h)
            }
        }
        if env["NETCATTY_DEBUG_PAGE"] == "keys" { page = .keys }
        if env["NETCATTY_DEBUG_MENU"] != nil { menuOpen = true }
        if env["NETCATTY_DEBUG_PAGE"] == "settings" { page = .settings }
        guard let spec = env["NETCATTY_DEBUG_HOST"], let keyPath = env["NETCATTY_DEBUG_KEY"],
              let keyText = try? String(contentsOfFile: keyPath, encoding: .utf8) else { return }
        let parts = spec.split(separator: ":").map(String.init)
        guard parts.count == 3 else { return }
        let key = SSHKey.new(label: "debug", type: "ED25519", privateKey: keyText, publicKey: nil)
        vault.save(key)
        var host = Host.new()
        host.label = env["NETCATTY_DEBUG_LABEL"] ?? "debug"; host.hostname = parts[0]; host.port = Int(parts[1]) ?? 22; host.username = parts[2]
        host.authMethod = "key"; host.identityFileId = key.id
        if let distro = env["NETCATTY_DEBUG_DISTRO"] { host.raw["distro"] = .string(distro) }
        vault.save(host)
        prompter.autoTrustHostKeys = true
        let session = sessions.open(host)
        session.displayAddressOverride = env["NETCATTY_DEBUG_SHOWAS"]
        showingVault = false
        if let typed = env["NETCATTY_DEBUG_TYPE"] {
            Task {
                try? await Task.sleep(for: .seconds(4))
                let ms = Int(env["NETCATTY_DEBUG_TYPE_MS"] ?? "") ?? 150
                // ⏸ = 停 1.5 秒(等命令执行完)
                for ch in typed {
                    if ch == "⏸" { try? await Task.sleep(for: .seconds(1.5)); continue }
                    session.userInput(Data(String(ch).utf8)); try? await Task.sleep(for: .milliseconds(ms))
                }
            }
        }
    }
    #endif

    private var hostKeyTitle: String {
        prompter.hostKey?.previousFingerprint != nil ? "主机指纹已改变" : "确认主机指纹"
    }
}

private struct Shell: View {
    @Environment(SessionManager.self) private var sessions
    @Environment(\.ui) private var ui
    @Binding var showingVault: Bool
    @Binding var page: VaultPage
    @Binding var menuOpen: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                TopTabs(showingVault: $showingVault)
                Group {
                    if !showingVault, let active = sessions.active {
                        TerminalPage(session: active)
                            .transition(.opacity)
                    } else {
                        vaultPage
                            .background(ui.background)
                            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous))
                            .ignoresSafeArea(.container, edges: .bottom)
                            .environment(\.openVaultMenu, { withAnimation(.snappy(duration: 0.25)) { menuOpen = true } })
                            .ignoresSafeArea(.keyboard)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(ui.secondary.ignoresSafeArea())

            if menuOpen {
                Color.black.opacity(0.45).ignoresSafeArea()
                    .onTapGesture { withAnimation(.snappy(duration: 0.25)) { menuOpen = false } }
                    .transition(.opacity)
                VaultSidebar(page: $page) { p in
                    page = p
                    withAnimation(.snappy(duration: 0.25)) { menuOpen = false }
                }
                .transition(.move(edge: .leading))
                .gesture(DragGesture().onEnded { v in
                    if v.translation.width < -40 { withAnimation(.snappy(duration: 0.25)) { menuOpen = false } }
                })
            }
        }
        .onChange(of: sessions.sessions.count) { old, new in
            if new == 0 { withAnimation(.snappy(duration: 0.28)) { showingVault = true } }
        }
        .onChange(of: showingVault, initial: true) { _, v in sessions.terminalShown = !v }
        .onChange(of: sessions.showTerminalRequest) { _, _ in showingVault = false }
    }

    @ViewBuilder private var vaultPage: some View {
        switch page {
        case .hosts: HostListView(onConnect: { showingVault = false })
        case .keys: KeychainView()
        case .knownhosts: KnownHostsView()
        case .settings: SettingsView()
        case .proxies, .port, .snippets, .notes, .logs: PendingPortView(page: page)
        }
    }
}

/// 桌面版 VaultNavSidebar + VaultViewLayout 侧栏：logo + 字标(pt-5 pb-6 px-4)，导航项 h-10 gap-3、16px 图标，
/// 选中项 bg-foreground/10，右键菜单(这里长按)：隐藏 / 上移 / 下移 / 自定义侧边栏 / 恢复默认；设置固定在底部。
private struct VaultSidebar: View {
    @Environment(\.ui) private var ui
    @Binding var page: VaultPage
    var select: (VaultPage) -> Void
    @State private var nav = VaultNavConfig()
    @State private var customizeOpen = false

    var body: some View {
        let items = nav.visible
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                AppLogo(size: 32)
                AppWordmark(height: 20)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 24)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.element) { i, p in
                        item(p)
                            .contextMenu { contextMenu(p, index: i, count: items.count) }
                    }
                }
                .padding(.horizontal, 10)
            }
            item(.settings)
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
        }
        .frame(width: 260)
        .frame(maxHeight: .infinity)
        .background(ui.secondary.ignoresSafeArea())
        .overlay(alignment: .trailing) { Rectangle().fill(ui.border.opacity(0.6)).frame(width: 0.5).ignoresSafeArea() }
        .sheet(isPresented: $customizeOpen) {
            NavCustomizeSheet(nav: nav, onHidden: fallbackIfHidden)
                .presentationDetents([.medium, .large])
        }
    }

    private func item(_ p: VaultPage) -> some View {
        Button { select(p) } label: {
            HStack(spacing: 12) {
                Lucide(p.icon, size: 16)
                Text(p.title).font(.ui(14, .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(ui.foreground)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(page == p ? ui.foreground.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8.4, style: .continuous).stroke(page == p ? ui.border.opacity(0.4) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    @ViewBuilder
    private func contextMenu(_ p: VaultPage, index: Int, count: Int) -> some View {
        if !nav.isLocked(p) {
            Button { nav.toggle(p); fallbackIfHidden() } label: {
                Label { Text(t("vault.nav.hideItem", ["label": p.title])) } icon: { Image("lucide-eye-off") }
            }
            .disabled(!nav.canHide(p))
        }
        Button { nav.move(p, "up", scope: nav.visible) } label: {
            Label { Text(t("vault.nav.moveUp")) } icon: { Image("lucide-chevron-up") }
        }
        .disabled(index == 0)
        Button { nav.move(p, "down", scope: nav.visible) } label: {
            Label { Text(t("vault.nav.moveDown")) } icon: { Image("lucide-chevron-down") }
        }
        .disabled(index == count - 1)
        Divider()
        Button { customizeOpen = true } label: {
            Label { Text(t("vault.nav.customize")) } icon: { Image("lucide-sliders-horizontal") }
        }
        Button { nav.reset() } label: {
            Label { Text(t("vault.nav.resetDefault")) } icon: { Image("lucide-rotate-ccw") }
        }
        .disabled(!nav.isCustomized)
    }

    /// resolveFallbackVaultSection：当前页被隐藏时回到第一个可见项
    private func fallbackIfHidden() {
        if page != .settings, !nav.visible.contains(page) { page = nav.visible.first ?? .hosts }
    }
}

/// VaultNavCustomizePopover：标题 + 已显示数/总数 + 提示，每项可上下移、开关显示(主机固定显示)，底部恢复默认。
/// 手机上没有拖动排序，用上下箭头。
private struct NavCustomizeSheet: View {
    @Environment(\.ui) private var ui
    let nav: VaultNavConfig
    var onHidden: () -> Void

    var body: some View {
        let items = nav.manageable
        let visible = Set(nav.visible)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(t("vault.nav.customize")).font(.ui(14, .semibold)).foregroundStyle(ui.foreground)
                    Spacer()
                    Text("\(items.filter { visible.contains($0) }.count)/\(items.count)").font(.ui(12)).monospacedDigit()
                        .foregroundStyle(ui.mutedForeground)
                }
                Text(t("vault.nav.customizeHint")).font(.ui(12)).foregroundStyle(ui.mutedForeground)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .overlay(alignment: .bottom) { Rectangle().fill(ui.border.opacity(0.6)).frame(height: 0.5) }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element) { i, p in
                        HStack(spacing: 10) {
                            Lucide(p.icon, size: 16).foregroundStyle(ui.mutedForeground)
                            Text(p.title).font(.ui(14, .medium)).foregroundStyle(ui.foreground.opacity(0.9))
                            Spacer()
                            Button { nav.move(p, "up", scope: nav.manageable) } label: {
                                Lucide("chevron-up", size: 14).frame(width: 30, height: 30)
                            }
                            .disabled(i == 0).opacity(i == 0 ? 0.3 : 1)
                            Button { nav.move(p, "down", scope: nav.manageable) } label: {
                                Lucide("chevron-down", size: 14).frame(width: 30, height: 30)
                            }
                            .disabled(i == items.count - 1).opacity(i == items.count - 1 ? 0.3 : 1)
                            if nav.isLocked(p) {
                                Lucide("pin", size: 12).foregroundStyle(ui.mutedForeground.opacity(0.7))
                                    .frame(width: 51).accessibilityLabel(t("vault.nav.alwaysVisible"))
                            } else {
                                Toggle("", isOn: Binding(get: { visible.contains(p) }, set: { _ in nav.toggle(p); onHidden() }))
                                    .labelsHidden()
                                    .disabled(visible.contains(p) && !nav.canHide(p))
                            }
                        }
                        .foregroundStyle(ui.mutedForeground)
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12).frame(height: 44)
                    }
                }
                .padding(6)
            }
            HStack {
                Spacer()
                Button { nav.reset() } label: {
                    HStack(spacing: 6) {
                        Lucide("rotate-ccw", size: 12)
                        Text(t("vault.nav.resetDefault")).font(.ui(12))
                    }
                    .foregroundStyle(ui.mutedForeground).padding(.horizontal, 8).frame(height: 28)
                }
                .disabled(!nav.isCustomized).opacity(nav.isCustomized ? 1 : 0.5)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(ui.border.opacity(0.6)).frame(height: 0.5) }
        }
        .background(ui.background)
    }
}

/// 桌面版有、iOS 还没移植完的分区(移植顺序见 docs/移植对照表.md)
private struct PendingPortView: View {
    @Environment(\.ui) private var ui
    @Environment(\.openVaultMenu) private var openMenu
    let page: VaultPage
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HeaderIconButton(systemImage: "menu", action: openMenu)
                Text(page.title).font(.ui(16, .semibold)).foregroundStyle(ui.foreground)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .overlay(alignment: .bottom) { Rectangle().fill(ui.border.opacity(0.4)).frame(height: 0.5) }
            VStack(spacing: 12) {
                Lucide(page.icon, size: 32).opacity(0.6)
                    .frame(width: 64, height: 64)
                    .background(ui.secondary.opacity(0.8), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text("「\(page.title)」正在按桌面版移植中").font(.ui(14)).foregroundStyle(ui.mutedForeground)
            }
            .foregroundStyle(ui.mutedForeground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(ui.background)
    }
}

/// 桌面版 TopTabs：固定的 Vaults 标签 + 会话标签(h-7、rounded-t-md、发行版小图标、状态点、关闭按钮)
private struct TopTabs: View {
    @Environment(SessionManager.self) private var sessions
    @Environment(\.ui) private var ui
    @Binding var showingVault: Bool

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 2) {
                        tab(active: showingVault || sessions.active == nil) {
                            HStack(spacing: 7) {
                                Lucide("folder-lock", size: 14)
                                Text("Vaults").font(.ui(13, .semibold))
                            }
                        } onTap: { showingVault = true }
                        ForEach(sessions.sessions) { s in
                            sessionTab(s).id(s.id)
                                .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
                        }
                        Button { showingVault = true } label: {
                            Lucide("plus", size: 14).foregroundStyle(ui.mutedForeground)
                                .frame(width: 32, height: 30)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                }
                .onChange(of: sessions.activeID) { _, id in
                    if let id { withAnimation { proxy.scrollTo(id) } }
                }
            }
        }
        .frame(height: 38, alignment: .bottom)
        .background(ui.secondary)
    }

    private func sessionTab(_ s: TerminalSession) -> some View {
        let active = !showingVault && sessions.active?.id == s.id
        return tab(active: active) {
            HStack(spacing: 8) {
                if s.codingCli == "claude" {
                    ClaudeTabIcon(phase: s.cliPhase, idleColor: active ? ui.foreground : ui.mutedForeground)
                } else {
                    DistroAvatar(host: s.host, size: .xs)
                }
                Text(s.title).font(.ui(12, .semibold)).lineLimit(1)
                    .frame(maxWidth: 150, alignment: .leading)
                Circle().fill(dot(s.state)).frame(width: 8, height: 8)
                    .overlay(Circle().stroke((active ? ui.background : ui.secondary).opacity(0.6), lineWidth: 2))
                Button { sessions.close(s) } label: {
                    Lucide("x", size: 12)
                        .frame(width: 20, height: 20).contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        } onTap: {
            sessions.activeID = s.id
            showingVault = false
        }
    }

    private func tab<Label: View>(active: Bool, @ViewBuilder label: () -> Label, onTap: @escaping () -> Void) -> some View {
        label()
            .foregroundStyle(active ? ui.foreground : ui.mutedForeground)
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(height: 30)
            .background(active ? ui.background : .clear,
                        in: UnevenRoundedRectangle(topLeadingRadius: 6.4, topTrailingRadius: 6.4, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
    }

    private func dot(_ state: TerminalSession.State) -> Color {
        switch state {
        case .connected: Color(hex: "#34D399")
        case .connecting: Color(hex: "#FBBF24")
        case .disconnected: Color(hex: "#F43F5E")
        }
    }
}

/// 桌面版 CodingCliProviderIcon：Claude 小机器人，空闲用前景色，工作中天蓝色呼吸闪烁，等确认时琥珀色
private struct ClaudeTabIcon: View {
    let phase: CodingCli.Phase
    let idleColor: Color
    var body: some View {
        let icon = Image("agent-claude").renderingMode(.template).resizable().scaledToFit().frame(width: 16, height: 16)
        switch phase {
        case .idle:
            icon.foregroundStyle(idleColor)
        case .busy:
            icon.foregroundStyle(Color(hex: "#0EA5E9"))
                .phaseAnimator([1.0, 0.35]) { v, o in v.opacity(o) } animation: { _ in .easeInOut(duration: 0.7) }
        case .waiting:
            icon.foregroundStyle(Color(hex: "#F59E0B"))
                .phaseAnimator([1.0, 0.5]) { v, o in v.opacity(o) } animation: { _ in .easeInOut(duration: 1.0) }
        }
    }
}
