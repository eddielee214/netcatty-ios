import SwiftUI

/// 主机页：照桌面版 components/VaultView.tsx + vault/VaultViewLayout.tsx(页头) + vault/VaultHostListSection.tsx(列表) +
/// vault/VaultHostCard.tsx(卡片) + HostTreeView.tsx(树形) 移植。
/// 筛选、排序、置顶/最近连接、分组树、树形可见行、快速连接解析、分组默认值、复制账密、删除都跑桌面版原代码(Resources/ui-core.js)。
/// 手机适配见 docs/移植对照表.md：页头按桌面版 flex-wrap 换成两行；右键菜单改长按；拖拽排序暂不支持。
struct HostListView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(SyncManager.self) private var sync
    @Environment(SessionManager.self) private var sessions
    @Environment(\.ui) private var ui
    @Environment(\.openVaultMenu) private var openMenu
    var onConnect: () -> Void

    // 桌面版 VaultView 的界面状态(视图模式、排序、树展开在桌面版存 localStorage，这里存 UserDefaults)
    @AppStorage("netcatty_vault_hosts_view_mode_v1") private var viewMode = "grid"
    @AppStorage("netcatty_vault_hosts_sort_mode_v1") private var sortMode = "manual"
    @AppStorage("netcatty_vault_hosts_tree_expanded_v1") private var treeExpandedJSON = "[]"
    @State private var search = ""
    @State private var selectedGroupPath: String?
    @State private var selectedTags: [String] = []
    @State private var isMultiSelectMode = false
    @State private var selectedHostIds = Set<String>()
    @State private var selectedGroupPaths = Set<String>()

    @State private var editing: Host?
    @State private var sftpHost: Host?
    @State private var deleteHostConfirm: Host?
    @State private var newFolder: NewFolderRequest?
    @State private var deleteGroups: DeleteGroupsRequest?
    @State private var moveHostsOpen = false

    struct NewFolderRequest: Identifiable { let id = UUID(); let parent: String? }
    struct DeleteGroupsRequest: Identifiable { let id = UUID(); let paths: [String]; let bulk: Bool }

    // MARK: 桌面版逻辑的结果(ui-core.js)

    struct Node: Decodable, Hashable {
        let name: String, path: String, totalHostCount: Int, hostIds: [String], children: [Node]
    }
    struct Collections: Decodable {
        var pinnedHosts: [String] = [], recentHosts: [String] = [], displayedHosts: [String] = [], visibleDisplayedHosts: [String] = []
        var treeViewHosts: [String] = []
        var groupedDisplayHosts: [GroupedHosts]?
        var displayedGroups: [Node] = []
        var allTags: [String] = [], allGroupPaths: [String] = []
        var shouldHideEmptyRootHostsSection = false
        struct GroupedHosts: Decodable, Hashable { let name: String; let hostIds: [String] }
    }
    struct TreeItem: Decodable, Identifiable {
        let kind: String, key: String, depth: Int
        var path: String?, name: String?, count: Int?, hasChildren: Bool?, expanded: Bool?, hostId: String?
        var id: String { key }
    }

    private var expandedPaths: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(treeExpandedJSON.utf8))) ?? []
    }

    private var showRecentHosts: Bool { vault.settings?["showRecentHosts"]?.boolValue ?? true }

    private var collectionInput: String {
        DesktopUI.json([
            "hosts": .array(vault.rawArray("hosts")),
            "customGroups": .array(vault.customGroups.map { .string($0) }),
            "groupConfigs": .array(vault.groupConfigs),
            "search": .string(search),
            "selectedGroupPath": selectedGroupPath.map { .string($0) } ?? .null,
            "selectedTags": .array(selectedTags.map { .string($0) }),
            "showOnlyUngroupedHostsInRoot": .bool(vault.settings?["showOnlyUngroupedHostsInRoot"]?.boolValue ?? false),
            "showRecentHosts": .bool(showRecentHosts),
            "sortMode": .string(sortMode),
            "viewMode": .string(viewMode),
            "expandedPaths": .array(expandedPaths.map { .string($0) }),
        ] as JSONObject)
    }

    var body: some View {
        let _ = DesktopUI.shared.pinyinVersion
        let input = collectionInput
        let c = DesktopUI.shared.callJSON("hostCollections", [input], as: Collections.self) ?? Collections()
        let byId = Dictionary(vault.hosts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        VStack(spacing: 0) {
            header(c)
            if isMultiSelectMode { multiSelectBar(c) }
            GeometryReader { geo in
                ScrollView {
                    list(c, byId: byId, input: input, width: geo.size.width - 32)
                        .padding(.horizontal, 16)
                        .padding(.top, viewMode == "tree" ? 6 : 0)
                        .padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.immediately)
                .refreshable { if sync.isConfigured { await sync.sync() } }
            }
        }
        .background(ui.background)
        #if DEBUG
        .task {
            if ProcessInfo.processInfo.environment["NETCATTY_DEBUG_NEWHOST"] != nil { try? await Task.sleep(for: .seconds(1)); newHost() }
        }
        #endif
        .sheet(item: $editing) { HostEditView(host: $0) }
        .fullScreenCover(item: $sftpHost) { SFTPView(host: $0) }
        .alert(deleteHostConfirm.map { t("confirm.deleteHost", ["name": $0.label.isEmpty ? $0.id : $0.label]) } ?? "",
               isPresented: Binding(get: { deleteHostConfirm != nil }, set: { if !$0 { deleteHostConfirm = nil } })) {
            Button(t("common.cancel"), role: .cancel) {}
            Button(t("action.delete"), role: .destructive) {
                if let h = deleteHostConfirm { deleteHosts([h.id]) }
            }
        }
        .sheet(item: $newFolder) { req in
            NewGroupDialog(parent: req.parent) { name in
                let full = req.parent.map { "\($0)/\(name)" } ?? name
                var groups = vault.customGroups
                if !groups.contains(full) { groups.append(full) }
                vault.commit(["customGroups": .array(groups.map { .string($0) })])
            }
            .presentationDetents([.height(260)])
        }
        .sheet(item: $deleteGroups) { req in
            DeleteGroupsDialog(paths: req.paths) { withHosts in
                let count = selectedHostIds.count + selectedGroupPaths.count
                performDeleteGroups(req.paths, withHosts: withHosts, extraHostIds: req.bulk ? selectedHostIds : [])
                if req.bulk {
                    clearHostSelection()
                    toast.success(t("vault.groups.deleteMultiple.success", ["count": count]))
                }
            }
            .presentationDetents([.height(320)])
        }
        .sheet(isPresented: $moveHostsOpen) {
            MoveHostsDialog(count: selectedHostIds.count, groups: movableGroupPaths(c)) { target in
                moveHostsToGroup(selectedHostIds, target)
                clearHostSelection()
            }
            .presentationDetents([.medium, .large])
        }
    }

    // MARK: 页头(VaultPageHeader：px-4 py-2，窄屏换行 gap-y-2)

    private func header(_ c: Collections) -> some View {
        let quick = DesktopUI.shared.call("isQuickConnectInput", [search])?.toBool() ?? false
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                HeaderIconButton(systemImage: "menu", action: openMenu)
                searchField(quick: quick)
                Button(action: connectClick) {
                    Text(t("vault.hosts.connect")).font(.ui(14, .medium))
                        .foregroundStyle(quick ? ui.primaryForeground : ui.foreground)
                        .padding(.horizontal, 16).frame(height: 40)
                        .background(quick ? ui.primary : ui.foreground.opacity(0.05), in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8.4, style: .continuous).stroke(quick ? .clear : ui.border.opacity(0.4), lineWidth: 1))
                }
                .buttonStyle(PressableStyle())
            }
            HStack(spacing: 2) {
                viewModeMenu
                tagFilterMenu(c.allTags)
                sortMenu
                Button {
                    if isMultiSelectMode { clearHostSelection() } else { isMultiSelectMode = true }
                } label: {
                    Lucide("check-square", size: 16).foregroundStyle(ui.foreground)
                        .frame(width: 40, height: 40)
                        .background(isMultiSelectMode ? ui.secondary : .clear, in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(t("vault.hosts.multiSelect"))
                Spacer(minLength: 8)
                SyncChip(compact: true)
                newHostButton
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(ui.background.opacity(0.95))
        .overlay(alignment: .bottom) { Rectangle().fill(ui.border.opacity(0.4)).frame(height: 0.5) }
    }

    private func searchField(quick: Bool) -> some View {
        HStack(spacing: 8) {
            Lucide("search", size: 14).foregroundStyle(ui.mutedForeground)
            TextField("", text: $search, prompt: Text(t("vault.hosts.search.placeholder")).foregroundStyle(ui.mutedForeground))
                .font(.ui(14)).foregroundStyle(ui.foreground)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { if quick { connectClick() } }
            if !search.isEmpty {
                if quick { Lucide("zap", size: 14).foregroundStyle(ui.primary) }
                Button { search = "" } label: {
                    Lucide("x", size: 14).foregroundStyle(ui.mutedForeground).frame(width: 24, height: 24)
                }
                .accessibilityLabel(t("common.clear"))
            }
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(height: 40)
        .background(ui.secondary, in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8.4, style: .continuous)
            .stroke(quick ? ui.primary.opacity(0.5) : ui.border.opacity(0.6), lineWidth: 1))
    }

    private func dropdownTrigger(_ icon: String, tint: Color? = nil) -> some View {
        HStack(spacing: 2) {
            Lucide(icon, size: 16)
            Lucide("chevron-down", size: 10)
        }
        .foregroundStyle(tint ?? ui.foreground)
        .frame(width: 40, height: 40)
        .contentShape(Rectangle())
    }

    private var viewModeMenu: some View {
        Menu {
            Picker("", selection: $viewMode) {
                Label { Text(t("vault.view.grid")) } icon: { Image("lucide-layout-grid") }.tag("grid")
                Label { Text(t("vault.view.list")) } icon: { Image("lucide-list") }.tag("list")
                Label { Text(t("vault.view.tree")) } icon: { Image("lucide-network") }.tag("tree")
            }
        } label: {
            dropdownTrigger(viewMode == "grid" ? "layout-grid" : viewMode == "list" ? "list" : "network")
        }
    }

    /// SortDropdown：文案 sort.*，图标同桌面版 SORT_OPTIONS
    static let sortOptions: [(mode: String, icon: String)] = [
        ("manual", "grip-vertical"), ("az", "sort-asc"), ("za", "sort-desc"), ("newest", "calendar"),
        ("oldest", "calendar-clock"), ("group", "folder-tree"), ("ip", "network"),
    ]

    private var sortMenu: some View {
        Menu {
            Picker("", selection: $sortMode) {
                ForEach(Self.sortOptions, id: \.mode) { o in
                    Label { Text(t("sort.\(o.mode)")) } icon: { Image("lucide-\(o.icon)") }.tag(o.mode)
                }
            }
        } label: {
            dropdownTrigger(Self.sortOptions.first { $0.mode == sortMode }?.icon ?? "grip-vertical")
        }
    }

    /// TagFilterDropdown(桌面版这里的文案本来就是英文)
    private func tagFilterMenu(_ allTags: [String]) -> some View {
        Menu {
            if allTags.isEmpty {
                Text("No tags available")
            } else {
                if !selectedTags.isEmpty {
                    Button("Clear selection") { selectedTags = [] }
                    Divider()
                }
                ForEach(allTags, id: \.self) { tag in
                    Button {
                        if let i = selectedTags.firstIndex(of: tag) { selectedTags.remove(at: i) } else { selectedTags.append(tag) }
                    } label: {
                        if selectedTags.contains(tag) { Label(tag, systemImage: "checkmark") } else { Text(tag) }
                    }
                }
            }
        } label: {
            dropdownTrigger("tag", tint: selectedTags.isEmpty ? nil : ui.primary)
        }
    }

    /// 新建主机分体按钮；下拉里 RDP / VNC / 本地终端 / 导入导出 iOS 暂不支持，只留「新建分组」
    private var newHostButton: some View {
        HStack(spacing: 0) {
            Button(action: newHost) {
                HStack(spacing: 6) {
                    Lucide("plus", size: 14)
                    Text(t("vault.hosts.newHost")).font(.ui(14, .medium))
                }
                .padding(.leading, 12).padding(.trailing, 8).frame(height: 40)
            }
            .buttonStyle(PressableStyle())
            Rectangle().fill(ui.primaryForeground.opacity(0.2)).frame(width: 1, height: 24)
            Menu {
                Button { newFolder = NewFolderRequest(parent: selectedGroupPath) } label: {
                    Label { Text(t("vault.hosts.newGroup")) } icon: { Image("lucide-folder-plus") }
                }
            } label: {
                Lucide("chevron-down", size: 14).frame(width: 30, height: 40).contentShape(Rectangle())
            }
        }
        .foregroundStyle(ui.primaryForeground)
        .background(ui.primary, in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
    }

    // MARK: 多选条

    private func multiSelectBar(_ c: Collections) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text(t("vault.hosts.selectedSummary", ["hosts": selectedHostIds.count, "groups": selectedGroupPaths.count]))
                    .font(.ui(12)).foregroundStyle(ui.mutedForeground)
                smallButton(t("vault.hosts.selectAll"), style: .ghost) {
                    selectedHostIds = Set(viewMode == "tree" ? c.treeViewHosts : c.displayedHosts)
                    selectedGroupPaths = viewMode == "tree" ? [] : Set(c.displayedGroups.map(\.path))
                }
                smallButton(t("vault.hosts.deselectAll"), style: .ghost) {
                    selectedHostIds = []; selectedGroupPaths = []
                }
                smallButton(t("vault.hosts.connectSelected", ["count": selectedHostIds.count]), icon: "plug", style: .primary,
                            disabled: selectedHostIds.isEmpty) { connectSelectedHosts() }
                smallButton(t("vault.hosts.moveSelected", ["count": selectedHostIds.count]), icon: "folder-tree", style: .secondary,
                            disabled: selectedHostIds.isEmpty) { moveHostsOpen = true }
                smallButton(t("vault.hosts.deleteSelected", ["count": selectedHostIds.count + selectedGroupPaths.count]), icon: "trash-2",
                            style: .destructive, disabled: selectedHostIds.isEmpty && selectedGroupPaths.isEmpty) {
                    if selectedGroupPaths.isEmpty {
                        let n = selectedHostIds.count
                        deleteHosts(Array(selectedHostIds))
                        clearHostSelection()
                        toast.success(t("vault.hosts.deleteMultiple.success", ["count": n]))
                    } else {
                        deleteGroups = DeleteGroupsRequest(paths: Array(selectedGroupPaths), bulk: true)
                    }
                }
                Button { clearHostSelection() } label: {
                    Lucide("x", size: 12).foregroundStyle(ui.foreground).frame(width: 28, height: 28)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
        }
        .background(ui.background)
        .overlay(alignment: .bottom) { Rectangle().fill(ui.border.opacity(0.4)).frame(height: 0.5) }
    }

    private enum SmallStyle { case ghost, primary, secondary, destructive }
    private func smallButton(_ title: String, icon: String? = nil, style: SmallStyle, disabled: Bool = false,
                             action: @escaping () -> Void) -> some View {
        let colors: (Color, Color) = switch style {
        case .ghost: (.clear, ui.foreground)
        case .primary: (ui.primary, ui.primaryForeground)
        case .secondary: (ui.secondary, ui.secondaryForeground)
        case .destructive: (ui.destructive, .white)
        }
        return Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Lucide(icon, size: 12) }
                Text(title).font(.ui(12, .medium))
            }
            .foregroundStyle(colors.1).padding(.horizontal, 8).frame(height: 28)
            .background(colors.0, in: RoundedRectangle(cornerRadius: 6.4, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .disabled(disabled).opacity(disabled ? 0.5 : 1)
    }

    // MARK: 列表(VaultHostListSection)

    @ViewBuilder
    private func list(_ c: Collections, byId: [String: Host], input: String, width: CGFloat) -> some View {
        let hosts = { (ids: [String]) in ids.compactMap { byId[$0] } }
        VStack(alignment: .leading, spacing: 12) {
            if viewMode != "tree" { breadcrumb }
            if viewMode != "tree", selectedGroupPath == nil, !c.pinnedHosts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle(t("vault.hosts.pinned"), icon: "pin")
                    collection(hosts(c.pinnedHosts), section: .pinned, width: width)
                }
                .padding(.bottom, 16)
            }
            if viewMode != "tree", selectedGroupPath == nil, showRecentHosts, !c.recentHosts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle(t("vault.hosts.recentlyConnected"), icon: "clock")
                    collection(hosts(c.recentHosts), section: .recent, width: width)
                }
                .padding(.bottom, 16)
            }
            if viewMode != "tree", !c.displayedGroups.isEmpty {
                HStack {
                    sectionTitle(t("vault.groups.title"))
                    Spacer()
                    Text(t("vault.groups.total", ["count": c.displayedGroups.count])).font(.ui(12)).foregroundStyle(ui.mutedForeground)
                }
                grid(width: width) {
                    ForEach(c.displayedGroups, id: \.path) { groupCard($0) }
                }
            }
            if !c.shouldHideEmptyRootHostsSection {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        sectionTitle(t("vault.nav.hosts"))
                        Spacer()
                        HStack(spacing: 8) {
                            Text(t("vault.hosts.header.entries", ["count": viewMode == "tree" ? c.treeViewHosts.count : c.visibleDisplayedHosts.count]))
                            Text(t("vault.hosts.header.live", ["count": sessions.sessions.count]))
                                .font(.ui(11))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(ui.secondary.opacity(0.8), in: RoundedRectangle(cornerRadius: 6.4, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6.4, style: .continuous).stroke(ui.border.opacity(0.7), lineWidth: 1))
                        }
                        .font(.ui(12)).foregroundStyle(ui.mutedForeground)
                    }
                    if viewMode == "tree" {
                        tree(input: input, byId: byId)
                        if c.treeViewHosts.isEmpty && c.allGroupPaths.isEmpty { emptyState }
                    } else if sortMode == "group", let grouped = c.groupedDisplayHosts {
                        ForEach(grouped, id: \.name) { g in
                            HStack(spacing: 8) {
                                Lucide("folder-tree", size: 14)
                                Text(g.name).font(.ui(14, .medium))
                                Text("(\(g.hostIds.count))").font(.ui(12)).opacity(0.6)
                                Spacer()
                            }
                            .foregroundStyle(ui.mutedForeground)
                            .padding(.bottom, 8)
                            .overlay(alignment: .bottom) { Rectangle().fill(ui.border.opacity(0.4)).frame(height: 1) }
                            .padding(.top, 4)
                            collection(hosts(g.hostIds), section: .grouped, width: width)
                        }
                        if grouped.isEmpty { emptyState }
                    } else {
                        collection(hosts(c.visibleDisplayedHosts), section: .main, width: width)
                        if c.displayedHosts.isEmpty { emptyState }
                    }
                }
            }
        }
    }

    /// 「全部主机 › 分组 › 子分组」(桌面版 text-primary 的是可点的上级，当前层级用前景色)
    private var breadcrumb: some View {
        let parts = selectedGroupPath?.split(separator: "/").map(String.init) ?? []
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { selectedGroupPath = nil } label: { Text(t("vault.hosts.allHosts")).foregroundStyle(ui.primary) }
                ForEach(parts.indices, id: \.self) { i in
                    Text("›").foregroundStyle(ui.mutedForeground)
                    Button { selectedGroupPath = parts[0...i].joined(separator: "/") } label: {
                        Text(parts[i]).foregroundStyle(i == parts.count - 1 ? ui.foreground : ui.primary)
                    }
                }
            }
            .font(.ui(14, .semibold))
            .buttonStyle(.plain)
        }
        .padding(.top, 8)
    }

    private func sectionTitle(_ title: String, icon: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let icon { Lucide(icon, size: 14) }
            Text(title).font(.ui(14, .semibold))
        }
        .foregroundStyle(ui.mutedForeground)
    }

    /// vaultHostGridLayout：最小卡片宽 220，间距 12，最多 4 列；列表模式单列无间距
    private func columns(_ width: CGFloat) -> Int {
        guard width > 0 else { return 1 }
        return min(4, max(1, Int((width + 12) / (220 + 12))))
    }

    @ViewBuilder
    private func grid<Content: View>(width: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        if viewMode == "grid" {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns(width)), spacing: 12, content: content)
        } else {
            LazyVStack(spacing: 0, content: content)
        }
    }

    private func collection(_ hosts: [Host], section: HostCardSection, width: CGFloat) -> some View {
        grid(width: width) {
            ForEach(hosts) { hostCard($0, section: section) }
        }
    }

    // MARK: 主机卡片(VaultHostCard)

    enum HostCardSection { case pinned, recent, grouped, main }

    private func hostCard(_ host: Host, section: HostCardSection) -> some View {
        let isGrid = viewMode == "grid"
        let showGridStar = isGrid && (section == .pinned || (section != .recent && host.pinned))
        let selected = selectedHostIds.contains(host.id)
        let subtitle = DesktopUI.shared.call("hostRowSubtitle", [DesktopUI.json(.object(host.raw)), t("localShell.subtitle")])?.toString() ?? ""
        let managed = (section == .grouped || section == .main) && !(host.raw["managedSourceId"]?.stringValue ?? "").isEmpty
        return Button { activateHost(host) } label: {
            HStack(spacing: 12) {
                if isMultiSelectMode {
                    Lucide(selected ? "check-square" : "square", size: 18)
                        .foregroundStyle(selected ? ui.primary : ui.mutedForeground)
                }
                DistroAvatar(host: host, size: .lg)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(host.label).font(.ui(14, .semibold)).foregroundStyle(ui.foreground).lineLimit(1)
                        if managed {
                            Text("managed").font(.ui(10, .medium)).foregroundStyle(ui.secondaryForeground)
                                .padding(.horizontal, 6).frame(height: 16)
                                .background(ui.secondary, in: Capsule())
                        }
                        if !(host.raw["notes"]?.stringValue ?? "").isEmpty {
                            Lucide("notebook-text", size: 12).foregroundStyle(ui.mutedForeground)
                        }
                    }
                    .frame(height: 20)
                    Text(subtitle).font(.mono(11)).foregroundStyle(ui.mutedForeground).lineLimit(1).frame(height: 16)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, isGrid ? 12 : 8)
            .frame(height: isGrid ? 68 : 56)
            .modifier(CardBackground(grid: isGrid))
            .overlay(alignment: .topTrailing) {
                if showGridStar {
                    Lucide("star", size: 10).foregroundStyle(Color(hex: "#FBBF24")).padding(6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .contextMenu { hostContextMenu(host, section: section) }
    }

    private struct CardBackground: ViewModifier {
        let grid: Bool
        func body(content: Content) -> some View {
            if grid { content.softCard() } else { content }
        }
    }

    /// VaultHostContextMenu / HostTreeHostContextMenuContent 的菜单项和顺序
    @ViewBuilder
    private func hostContextMenu(_ host: Host, section: HostCardSection) -> some View {
        Button { hostConnect(host) } label: { Label { Text(t("vault.hosts.connect")) } icon: { Image("lucide-plug") } }
        if host.isSSH {
            Button { sftpHost = host } label: { Label { Text(t("vault.hosts.openSftp")) } icon: { Image("lucide-files") } }
        }
        Button { editing = host } label: { Label { Text(t("action.edit")) } icon: { Image("lucide-edit-2") } }
        Button { duplicateHost(host) } label: { Label { Text(t("action.duplicate")) } icon: { Image("lucide-copy") } }
        Button { copyHostname(host) } label: { Label { Text(t("terminal.statusbar.copyHostname.label")) } icon: { Image("lucide-copy") } }
        Button { copyCredentials(host) } label: { Label { Text(t("vault.hosts.copyCredentials")) } icon: { Image("lucide-clipboard-copy") } }
        Button { togglePinned(host) } label: {
            Label { Text(section == .pinned || host.pinned ? t("vault.hosts.unpin") : t("vault.hosts.pinToTop")) } icon: { Image("lucide-pin") }
        }
        Button(role: .destructive) { deleteHostConfirm = host } label: { Label { Text(t("action.delete")) } icon: { Image("lucide-trash-2") } }
    }

    // MARK: 分组卡片

    private func groupCard(_ node: Node) -> some View {
        let isGrid = viewMode == "grid"
        let multiSelected = selectedGroupPaths.contains(node.path)
        let notes = vault.groupConfigs.first { $0["path"]?.stringValue == node.path }?["notes"]?.stringValue ?? ""
        return Button {
            if isMultiSelectMode {
                if multiSelected { selectedGroupPaths.remove(node.path) } else { selectedGroupPaths.insert(node.path) }
            } else {
                selectedGroupPath = node.path
            }
        } label: {
            HStack(spacing: 12) {
                Lucide(isMultiSelectMode ? (multiSelected ? "check-square" : "square") : "folder-tree", size: 20)
                    .foregroundStyle(ui.primaryForeground)
                    .frame(width: 44, height: 44)
                    .background(ui.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(node.name).font(.ui(14, .semibold)).foregroundStyle(ui.foreground).lineLimit(1)
                        if !notes.isEmpty { Lucide("notebook-text", size: 12).foregroundStyle(ui.mutedForeground) }
                    }
                    Text(t("vault.groups.hostsCount", ["count": node.totalHostCount])).font(.ui(11)).foregroundStyle(ui.mutedForeground)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, isGrid ? 12 : 8)
            .frame(height: isGrid ? 68 : 56)
            .modifier(CardBackground(grid: isGrid))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .contextMenu { groupContextMenu(node.path) }
    }

    @ViewBuilder
    private func groupContextMenu(_ path: String) -> some View {
        Button { newFolder = NewFolderRequest(parent: path) } label: {
            Label { Text(t("vault.groups.newSubgroup")) } icon: { Image("lucide-folder-plus") }
        }
        Button(role: .destructive) { deleteGroups = DeleteGroupsRequest(paths: [path], bulk: false) } label: {
            Label { Text(t("vault.groups.delete")) } icon: { Image("lucide-trash-2") }
        }
    }

    // MARK: 树形(HostTreeView：分组行 h-7、主机行 h-10，每级缩进 16)

    private func tree(input: String, byId: [String: Host]) -> some View {
        let items = DesktopUI.shared.callJSON("hostTreeItems", [input], as: [TreeItem].self) ?? []
        return LazyVStack(spacing: 0) {
            ForEach(items) { item in
                if item.kind == "group", let path = item.path {
                    treeGroupRow(item, path: path)
                } else if let id = item.hostId, let host = byId[id] {
                    treeHostRow(host, depth: item.depth)
                }
            }
        }
    }

    private func treeGroupRow(_ item: TreeItem, path: String) -> some View {
        let expanded = item.expanded ?? false
        return Button {
            var set = expandedPaths
            if let i = set.firstIndex(of: path) { set.remove(at: i) } else { set.append(path) }
            treeExpandedJSON = DesktopUI.json(set.map { JSONValue.string($0) })
        } label: {
            HStack(spacing: 0) {
                Lucide("chevron-right", size: 14).foregroundStyle(ui.mutedForeground)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .opacity(item.hasChildren ?? false ? 1 : 0)
                    .frame(width: 16).padding(.trailing, 4)
                Lucide(expanded ? "folder-open" : "folder", size: 18).foregroundStyle(ui.foreground).padding(.trailing, 8)
                Text(item.name ?? "").font(.ui(14, .medium)).foregroundStyle(ui.foreground).lineLimit(1)
                Spacer(minLength: 4)
                if let n = item.count, n > 0 {
                    Text("\(n)").font(.ui(10)).foregroundStyle(ui.foreground.opacity(0.7))
                        .padding(.horizontal, 6)
                        .background(ui.background.opacity(0.5), in: Capsule())
                        .overlay(Capsule().stroke(ui.border, lineWidth: 1))
                }
            }
            .padding(.leading, CGFloat(item.depth * 16 + 4)).padding(.trailing, 8)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .contextMenu { groupContextMenu(path) }
    }

    private func treeHostRow(_ host: Host, depth: Int) -> some View {
        let selected = selectedHostIds.contains(host.id)
        return Button { activateHost(host) } label: {
            HStack(spacing: 0) {
                Group {
                    if isMultiSelectMode {
                        Lucide(selected ? "check-square" : "square", size: 15).foregroundStyle(selected ? ui.primary : ui.mutedForeground)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 16, height: 20).padding(.trailing, 8)
                DistroAvatar(host: host, size: .tree).padding(.trailing, 8)
                Text(host.label).font(.ui(13, .medium)).foregroundStyle(ui.foreground).lineLimit(1)
                if !(host.raw["notes"]?.stringValue ?? "").isEmpty {
                    Lucide("notebook-text", size: 12).foregroundStyle(ui.mutedForeground).padding(.leading, 6)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(depth * 16 + 4)).padding(.trailing, 8)
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .contextMenu { hostContextMenu(host, section: .main) }
    }

    @ViewBuilder private var emptyState: some View {
        VStack(spacing: 0) {
            Lucide("layout-grid", size: 32).opacity(0.6)
                .frame(width: 64, height: 64)
                .background(ui.secondary.opacity(0.8), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.bottom, 16)
            Text(t("vault.hosts.empty.title")).font(.ui(18, .semibold)).foregroundStyle(ui.foreground).padding(.bottom, 8)
            Text(t("vault.hosts.empty.desc")).font(.ui(14)).multilineTextAlignment(.center).frame(maxWidth: 384)
        }
        .foregroundStyle(ui.mutedForeground)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 96)
    }

    // MARK: 动作(对应 VaultView 里的 handler)

    /// resolveHostActivateAction：多选时切换选中，否则连接(hostClickBehavior 默认 connect)
    private func activateHost(_ host: Host) {
        if isMultiSelectMode {
            if selectedHostIds.contains(host.id) { selectedHostIds.remove(host.id) } else { selectedHostIds.insert(host.id) }
        } else if vault.settings?["hostClickBehavior"]?.stringValue == "edit" {
            editing = host
        } else {
            hostConnect(host)
        }
    }

    private struct Effective: Decodable { let host: JSONValue; let promptProtocol: Bool }

    /// handleHostConnect：先套分组默认值(用户名、密钥、跳板机、代理……)再连
    private func hostConnect(_ host: Host) {
        guard host.isSSH else {
            toast.warning("iOS 版暂不支持 \(host.proto.uppercased()) 连接")
            return
        }
        sessions.open(effectiveHost(host))
        onConnect()
    }

    private func effectiveHost(_ host: Host) -> Host {
        guard let r = DesktopUI.shared.callJSON("effectiveHost", [DesktopUI.json(.object(host.raw)), DesktopUI.json(vault.groupConfigs),
                                                                    DesktopUI.json(vault.proxyProfileIds.map { JSONValue.string($0) })],
                                                as: Effective.self),
              let obj = r.host.objectValue else { return host }
        return Host(raw: obj)
    }

    private func connectSelectedHosts() {
        let targets = vault.hosts.filter { selectedHostIds.contains($0.id) && $0.isSSH }
        for h in targets { sessions.open(effectiveHost(h)) }
        clearHostSelection()
        if !targets.isEmpty { onConnect() }
    }

    /// handleConnectClick：搜索框是地址就快速连接(桌面版先弹 QuickConnectWizard，待移植)
    private func connectClick() {
        guard let s = DesktopUI.shared.call("parseQuickConnect", [search])?.toString(),
              let obj = try? JSONValue.from(data: Data(s.utf8)), let target = obj["target"]?.objectValue,
              let hostname = target["hostname"]?.stringValue, !hostname.isEmpty else { return }
        var h = Host.new()
        h.hostname = hostname
        if let u = target["username"]?.stringValue, !u.isEmpty { h.username = u }
        if let p = target["port"]?.intValue { h.port = p }
        h.label = hostname
        sessions.open(h)
        search = ""
        onConnect()
    }

    private func newHost() {
        var h = Host.new()
        if let selectedGroupPath { h.group = selectedGroupPath }
        editing = h
    }

    private func duplicateHost(_ host: Host) {
        var raw = host.raw
        raw["id"] = .string(UUID().uuidString.lowercased())
        raw["label"] = .string("\(host.label) (\(t("action.copy")))")
        raw["createdAt"] = .number((Date().timeIntervalSince1970 * 1000).rounded())
        raw["pinned"] = nil
        raw["lastConnectedAt"] = nil
        editing = Host(raw: raw)
    }

    private func copyHostname(_ host: Host) {
        let name = DesktopUI.shared.call("hostAddressForClipboard", [DesktopUI.json(.object(host.raw))])?.toString() ?? ""
        guard !name.isEmpty else { toast.error(t("terminal.statusbar.copyHostname.error")); return }
        UIPasteboard.general.string = name
        toast.success(t("terminal.statusbar.copyHostname.toast", ["hostname": name]))
    }

    private func copyCredentials(_ host: Host) {
        let text = DesktopUI.shared.call("copyCredentials", [DesktopUI.json(.object(host.raw)), DesktopUI.json(vault.groupConfigs),
                                                             DesktopUI.json(vault.proxyProfileIds.map { JSONValue.string($0) }),
                                                             DesktopUI.json(vault.rawArray("identities"))])?.toString() ?? ""
        guard !text.isEmpty else { toast.warning(t("vault.hosts.copyCredentials.toast.noPassword")); return }
        UIPasteboard.general.string = text
        toast.success(t("vault.hosts.copyCredentials.toast.success"))
    }

    private func togglePinned(_ host: Host) {
        var h = host
        h.pinned.toggle()
        vault.save(h)
    }

    private struct Pruned: Decodable { let hosts: JSONValue; let groupConfigs: JSONValue }
    /// useVaultHostDeletion：删主机并清理其他主机/分组里引用它的跳板机
    private func deleteHosts(_ ids: [String]) {
        guard let r = DesktopUI.shared.callJSON("deleteHosts", [DesktopUI.json(vault.rawArray("hosts")), DesktopUI.json(vault.groupConfigs),
                                                                DesktopUI.json(ids.map { JSONValue.string($0) })], as: Pruned.self) else {
            toast.error(t("common.error")); return
        }
        vault.commit(["hosts": r.hosts, "groupConfigs": r.groupConfigs])
    }

    private struct GroupDeletion: Decodable { let customGroups: JSONValue; let hosts: JSONValue; let groupConfigs: JSONValue; let snippets: JSONValue }
    /// useVaultGroupDeletion 的提交步骤
    private func performDeleteGroups(_ paths: [String], withHosts: Bool, extraHostIds: Set<String>) {
        let state: JSONObject = ["customGroups": .array(vault.customGroups.map { .string($0) }), "hosts": .array(vault.rawArray("hosts")),
                                 "groupConfigs": .array(vault.groupConfigs), "snippets": .array(vault.rawArray("snippets"))]
        guard let r = DesktopUI.shared.callJSON("deleteGroups", [DesktopUI.json(state), DesktopUI.json(paths.map { JSONValue.string($0) }),
                                                                 withHosts, DesktopUI.json(extraHostIds.map { JSONValue.string($0) })],
                                                as: GroupDeletion.self) else {
            toast.error(t("common.error")); return
        }
        vault.commit(["customGroups": r.customGroups, "hosts": r.hosts, "groupConfigs": r.groupConfigs, "snippets": r.snippets])
        if let sel = selectedGroupPath, paths.contains(where: { sel == $0 || sel.hasPrefix($0 + "/") }) { selectedGroupPath = nil }
    }

    /// useVaultGroupDragHandlers.moveHostsToGroup(iOS 没有托管来源，managedSourceId 一律清除)
    private func moveHostsToGroup(_ ids: Set<String>, _ groupPath: String?) {
        let target = groupPath ?? ""
        var moved = 0
        let updated: [JSONValue] = vault.rawArray("hosts").map { v in
            guard var o = v.objectValue, let id = o["id"]?.stringValue, ids.contains(id),
                  (o["group"]?.stringValue ?? "") != target else { return v }
            moved += 1
            o["group"] = .string(target)
            o["managedSourceId"] = nil
            return .object(o)
        }
        guard moved > 0 else { return }
        vault.commit(["hosts": .array(updated)])
        toast.success(t("vault.hosts.moveMultiple.success", ["count": moved, "group": groupPath ?? t("vault.hosts.allHosts")]))
    }

    private func movableGroupPaths(_ c: Collections) -> [String] {
        c.allGroupPaths.filter { $0 != "General" || vault.customGroups.contains("General") || c.allGroupPaths.contains { $0.hasPrefix("General/") } }
    }

    private func clearHostSelection() {
        selectedHostIds = []
        selectedGroupPaths = []
        isMultiSelectMode = false
    }
}

// MARK: - 对话框(照桌面版 VaultViewLayout 里的 Dialog 内容)

private struct NewGroupDialog: View {
    @Environment(\.ui) private var ui
    @Environment(\.dismiss) private var dismiss
    let parent: String?
    var onCreate: (String) -> Void
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(parent != nil ? t("vault.groups.createSubfolder") : t("vault.groups.createRoot"))
                .font(.ui(18, .semibold)).foregroundStyle(ui.foreground)
            VStack(alignment: .leading, spacing: 8) {
                Text(t("vault.groups.field.name")).font(.ui(14, .medium)).foregroundStyle(ui.foreground)
                DialogTextField(placeholder: t("vault.groups.placeholder.example"), text: $name)
                    .focused($focused)
                    .onSubmit(submit)
                if let parent {
                    (Text(t("vault.groups.parentLabel") + ": ") + Text(parent).font(.mono(12)))
                        .font(.ui(12)).foregroundStyle(ui.mutedForeground)
                }
            }
            .padding(.vertical, 16)
            HStack {
                Spacer()
                DialogButton(title: t("common.cancel"), style: .ghost) { dismiss() }
                DialogButton(title: t("common.create"), style: .primary, action: submit)
            }
        }
        .padding(24)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(ui.background)
        .onAppear { focused = true }
    }

    private func submit() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        onCreate(n)
        dismiss()
    }
}

private struct DeleteGroupsDialog: View {
    @Environment(\.ui) private var ui
    @Environment(\.dismiss) private var dismiss
    let paths: [String]
    var onConfirm: (Bool) -> Void
    @State private var withHosts = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t(paths.count > 1 ? "vault.groups.deleteDialog.bulkTitle" : "vault.groups.deleteDialogTitle"))
                .font(.ui(18, .semibold)).foregroundStyle(ui.foreground).lineLimit(1)
            Text(t(paths.count > 1 ? "vault.groups.deleteDialog.bulkDesc" : "vault.groups.deleteDialog.desc"))
                .font(.ui(14)).foregroundStyle(ui.mutedForeground).padding(.top, 6)
            VStack(alignment: .leading, spacing: 16) {
                if paths.count == 1 {
                    (Text(t("vault.groups.pathLabel") + ": ") + Text(paths[0]).font(.mono(13)))
                        .font(.ui(14)).foregroundStyle(ui.mutedForeground)
                } else {
                    Text(t("vault.groups.selectedCount", ["count": paths.count])).font(.ui(14)).foregroundStyle(ui.mutedForeground)
                }
                Button { withHosts.toggle() } label: {
                    HStack(spacing: 8) {
                        Lucide(withHosts ? "check-square" : "square", size: 16).foregroundStyle(withHosts ? ui.primary : ui.mutedForeground)
                        Text(t(paths.count > 1 ? "vault.groups.deleteDialog.bulkDeleteHosts" : "vault.groups.deleteDialog.deleteHosts"))
                            .font(.ui(14)).foregroundStyle(ui.foreground)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 16)
            HStack {
                Spacer()
                DialogButton(title: t("common.cancel"), style: .ghost) { dismiss() }
                DialogButton(title: t("action.delete"), style: .destructive) { onConfirm(withHosts); dismiss() }
            }
        }
        .padding(24)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(ui.background)
    }
}

private struct MoveHostsDialog: View {
    @Environment(\.ui) private var ui
    @Environment(\.dismiss) private var dismiss
    let count: Int
    let groups: [String]
    var onMove: (String?) -> Void
    @State private var target = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t("vault.hosts.moveSelected", ["count": count])).font(.ui(18, .semibold)).foregroundStyle(ui.foreground)
            Text(t("vault.hosts.moveSelected.description")).font(.ui(14)).foregroundStyle(ui.mutedForeground).padding(.top, 6)
            ScrollView {
                VStack(spacing: 2) {
                    row("", t("vault.hosts.allHosts"))
                    ForEach(groups, id: \.self) { row($0, $0) }
                }
                .padding(4)
            }
            .background(ui.background, in: RoundedRectangle(cornerRadius: 8.4))
            .overlay(RoundedRectangle(cornerRadius: 8.4).stroke(ui.border, lineWidth: 1))
            .padding(.vertical, 16)
            HStack {
                Spacer()
                DialogButton(title: t("common.cancel"), style: .ghost) { dismiss() }
                DialogButton(title: t("vault.hosts.moveSelected", ["count": count]), style: .primary) {
                    onMove(target.isEmpty ? nil : target); dismiss()
                }
                .disabled(count == 0)
            }
        }
        .padding(24)
        .background(ui.background)
    }

    private func row(_ value: String, _ label: String) -> some View {
        Button { target = value } label: {
            HStack {
                Text(label).font(.ui(14)).foregroundStyle(ui.foreground)
                Spacer()
                if target == value { Lucide("check", size: 14).foregroundStyle(ui.primary) }
            }
            .padding(.horizontal, 8).frame(height: 32)
            .background(target == value ? ui.secondary : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 页头左下的同步状态：点一下立即同步，没配置时说明怎么配
struct SyncChip: View {
    @Environment(SyncManager.self) private var sync
    @Environment(VaultStore.self) private var vault
    @Environment(\.ui) private var ui
    @State private var showHint = false
    /// 页头空间不够时只显示图标(手机适配：桌面版的同步状态在顶栏)
    var compact = false

    var body: some View {
        Button {
            if sync.isConfigured { Task { await sync.sync() } } else { showHint = true }
        } label: {
            HStack(spacing: 6) {
                icon
                if !compact { Text(label).font(.ui(12, .medium)).lineLimit(1) }
            }
            .foregroundStyle(color)
            .padding(.horizontal, compact ? 0 : 10)
            .frame(width: compact ? 40 : nil, height: compact ? 40 : 32)
            .background(ui.foreground.opacity(0.05), in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8.4, style: .continuous).stroke(ui.border.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
        .disabled(sync.phase == .syncing)
        .alert("还不能同步", isPresented: $showHint) {
            Button("好") {}
        } message: {
            Text(sync.signedIn ? "请到「设置」→ 同步主密码，填入桌面版 Netcatty 的主密码。" : "请到「设置」里登录 Google 账号并填入同步主密码。")
        }
    }

    @ViewBuilder private var icon: some View {
        switch sync.phase {
        case .syncing: ProgressView().controlSize(.mini)
        case .failed: Lucide("circle-alert", size: 14)
        case .idle: Lucide(sync.isConfigured ? "cloud" : "cloud-off", size: 14)
        }
    }

    private var label: String {
        if !sync.isConfigured { return "未开启同步" }
        switch sync.phase {
        case .syncing: return "同步中…"
        case .failed: return "同步失败"
        case .idle:
            if vault.dirty { return "待同步" }
            if let last = sync.lastSync { return "已同步 · " + last.formatted(.relative(presentation: .named)) }
            return "立即同步"
        }
    }

    private var color: Color {
        if case .failed = sync.phase { return ui.destructive }
        return sync.isConfigured ? ui.foreground : ui.mutedForeground
    }
}
