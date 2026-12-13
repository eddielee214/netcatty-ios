import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 终端页，照桌面版 TerminalView：顶部信息栏(user@host:port、服务器状态、操作按钮)+ 终端 + 补全弹窗。
/// 信息栏颜色取终端主题，和桌面版一样。
struct TerminalPage: View {
    @Environment(SessionManager.self) private var sessions
    @Environment(VaultStore.self) private var vault
    let session: TerminalSession
    @State private var sftpHost: Host?
    @State private var fontSize = TerminalPrefs.fontSize
    @State private var copied = false
    @State private var attachMenu = false
    @State private var pickingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var pickingFile = false

    private var bg: Color { Color(uiColor: session.terminal.theme?.background ?? .black) }
    private var fg: Color { Color(uiColor: session.terminal.theme?.foreground ?? .white) }

    var body: some View {
        VStack(spacing: 0) {
            topbar
            ZStack(alignment: .bottom) {
                TerminalContainer(session: session)
                    .id(session.id)
                    .ignoresSafeArea(.keyboard)
                    .ignoresSafeArea(.container, edges: .bottom)
                GhostTextOverlay(session: session, autocomplete: session.autocomplete)
                AutocompletePopup(session: session, autocomplete: session.autocomplete)
                ConnectionOverlay(session: session, bg: bg, fg: fg) { sessions.close(session) }
            }
        }
        .background(bg.ignoresSafeArea(.container, edges: .bottom))
        .fullScreenCover(item: $sftpHost) { SFTPView(host: $0) }
        .onChange(of: vault.settings) { _, _ in for s in sessions.sessions { s.applyTheme() }; sessions.refreshAutocompleteSettings() }
        .onChange(of: vault.snippets.count) { _, _ in sessions.refreshAutocompleteSettings() }
        .onAppear {
            session.keyBar.onAttach = { attachMenu = true }
            #if DEBUG
            if ProcessInfo.processInfo.environment["NETCATTY_DEBUG_PANEL"] != nil {
                Task { try? await Task.sleep(for: .seconds(3)); session.keyBar.togglePanel() }
            }
            #endif
        }
        .onChange(of: session.id) { _, _ in session.keyBar.onAttach = { attachMenu = true } }
        .confirmationDialog("上传到服务器并插入路径", isPresented: $attachMenu, titleVisibility: .visible) {
            Button("照片") { pickingPhoto = true }
            Button("文件") { pickingFile = true }
            Button("取消", role: .cancel) {}
        } message: {
            Text("文件会传到服务器的 /tmp，路径自动填进终端(例如给 claude 看图)。")
        }
        .photosPicker(isPresented: $pickingPhoto, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else { return }
                // HEIC 很多程序读不了，统一转成 JPEG
                let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.9) ?? data
                await session.uploadAttachment(data: jpeg, name: "photo.jpg")
            }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            Task {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url) else { return }
                await session.uploadAttachment(data: data, name: url.lastPathComponent)
            }
        }
        .overlay(alignment: .top) {
            if let name = session.attachUploading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在上传 \(name)").font(.ui(12))
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 60)
            }
        }
    }

    // MARK: 顶部信息栏

    private var address: String {
        if let o = session.displayAddressOverride { return o }
        let h = session.host
        return "\(h.username.isEmpty ? "" : h.username + "@")\(h.hostname):\(h.port)"
    }

    private var topbar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(address)
                    .font(.ui(12, .semibold))
                    .lineLimit(1).truncationMode(.middle)
                smallButton(copied ? "check" : "copy") {
                    UIPasteboard.general.string = session.host.hostname
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.2)); copied = false }
                }
                smallButton("refresh-ccw") { session.connect() }
                Spacer(minLength: 4)
                barButton("folder") { sftpHost = session.host }
                Menu {
                    Button { session.connect() } label: { Label("重新连接", systemImage: "arrow.clockwise") }
                    Button { session.disconnect() } label: { Label("断开", systemImage: "bolt.horizontal.circle") }
                    Button {
                        session.terminal.selectAll(); session.terminal.copy(nil)
                    } label: { Label("复制全部输出", systemImage: "doc.on.doc") }
                    Divider()
                    Button { changeFont(+1) } label: { Label("放大字体", systemImage: "textformat.size.larger") }
                    Button { changeFont(-1) } label: { Label("缩小字体", systemImage: "textformat.size.smaller") }
                    Divider()
                    Button(role: .destructive) { sessions.close(session) } label: { Label("关闭会话", systemImage: "xmark") }
                } label: {
                    Lucide("ellipsis-vertical", size: 14).frame(width: 28, height: 28).contentShape(Rectangle())
                }
            }
            if session.state == .connected && !session.stats.unsupported {
                ServerStatsBar(stats: session.stats)
            }
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 5)
        .background(bg)
        .overlay(alignment: .bottom) { Rectangle().fill(fg.opacity(0.08)).frame(height: 1) }
    }

    private func smallButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Lucide(icon, size: 11).opacity(0.7)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func barButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Lucide(icon, size: 15).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func changeFont(_ delta: Int) {
        fontSize = min(24, max(8, fontSize + delta))
        TerminalPrefs.fontSize = fontSize
        for s in sessions.sessions { s.applyTheme() }
    }
}

/// 连接动画，照桌面版 TerminalConnectionDialog：主机卡片 + 插头 → 指纹 → 终端三步进度，超时倒计时，可展开日志。
/// 连接失败/断开时同一张卡片显示原因，带「关闭」「重新开始」。
struct ConnectionOverlay: View {
    @Environment(\.ui) private var ui
    let session: TerminalSession
    let bg: Color
    let fg: Color
    var onClose: () -> Void
    @State private var showLogs = false
    @State private var dismissed = false

    private var connecting: Bool { session.state == .connecting }
    private var error: String? {
        if case .disconnected(let m) = session.state { return m ?? (session.everConnected ? "已断开" : nil) ?? "已断开" }
        return nil
    }
    private var visible: Bool {
        switch session.state {
        case .connecting: true
        case .connected: false
        case .disconnected: !dismissed
        }
    }

    var body: some View {
        ZStack {
            if visible {
                (connecting ? bg.opacity(0.35) : bg.opacity(0.55))
                    .ignoresSafeArea()
                    .transition(.opacity)
                card
                    .padding(.horizontal, 16)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.22), value: visible)
        .animation(.easeOut(duration: 0.2), value: showLogs)
        .onChange(of: session.state) { _, new in if new == .connecting { dismissed = false } }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                DistroAvatar(host: session.host, size: .md)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.host.displayName).font(.ui(16, .semibold)).lineLimit(1)
                    Text("SSH \(session.host.hostname):\(session.host.port)")
                        .font(.mono(10)).foregroundStyle(fg.opacity(0.58)).lineLimit(1)
                }
                Spacer(minLength: 8)
                outlineButton(showLogs ? "隐藏日志" : "显示日志") { showLogs.toggle() }
                if connecting {
                    outlineButton("关闭", action: onClose)
                } else {
                    Button { dismissed = true } label: {
                        Lucide("x", size: 14).frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            TimelineView(.animation(paused: !connecting)) { ctx in steps(now: ctx.date) }
            status
            if showLogs { logList }
            if !connecting {
                HStack(spacing: 8) {
                    Spacer()
                    Button("关闭会话", action: onClose)
                        .font(.ui(11, .medium)).foregroundStyle(fg)
                        .padding(.horizontal, 12).frame(height: 28)
                    Button { session.connect() } label: {
                        HStack(spacing: 6) {
                            Lucide("play", size: 11)
                            Text(session.everConnected ? "重新连接" : "重新开始").font(.ui(11, .medium))
                        }
                        .foregroundStyle(ui.primaryForeground)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(ui.primary, in: RoundedRectangle(cornerRadius: 6.4, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
        .foregroundStyle(fg)
        .padding(16)
        .frame(maxWidth: 540)
        .background(bg.opacity(0.95), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(fg.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
    }

    // MARK: 插头 ─── 指纹 ─── 终端

    private func steps(now: Date) -> some View {
        let t = now.timeIntervalSince(session.stageStartedAt)
        let ease = { (tau: Double) in 90 * (1 - exp(-t / tau)) }
        let hasError = error != nil
        let first: Double, second: Double
        switch session.stage {
        case .dialing: first = connecting ? ease(1.2) : 30; second = 0
        case .verified: first = 100; second = connecting ? ease(1.0) : 40
        case .connected: first = 100; second = 100
        }
        let barColor = hasError ? ui.destructive : ui.primary
        return HStack(spacing: 12) {
            stepIcon("plug", style: hasError ? .error : (connecting ? .active : .idle))
            bar(first, barColor)
            stepIcon("fingerprint", style: hasError && session.stage == .dialing ? .error
                     : session.awaitingUser ? .waiting
                     : session.stage != .dialing ? .active : .idle)
            bar(session.awaitingUser ? 0 : second, barColor)
            ZStack {
                if connecting { ProgressView().controlSize(.mini).tint(fg.opacity(0.7)) }
                else { Lucide("square-terminal", size: 13) }
            }
            .frame(width: 28, height: 28)
            .foregroundStyle(hasError ? ui.destructive : fg.opacity(0.6))
            .background(hasError ? ui.destructive.opacity(0.2) : fg.opacity(0.08), in: RoundedRectangle(cornerRadius: 6.4, style: .continuous))
        }
    }

    private enum StepStyle { case idle, active, waiting, error }

    private func stepIcon(_ name: String, style: StepStyle) -> some View {
        let (fgc, bgc): (Color, Color) = switch style {
        case .idle: (fg.opacity(0.6), fg.opacity(0.08))
        case .active: (ui.primary, ui.primary.opacity(0.15))
        case .waiting: (Color(hex: "#FBBF24"), Color(hex: "#F59E0B").opacity(0.15))
        case .error: (ui.destructive, ui.destructive.opacity(0.2))
        }
        return Lucide(name, size: 13)
            .foregroundStyle(fgc)
            .frame(width: 28, height: 28)
            .background(bgc, in: RoundedRectangle(cornerRadius: 6.4, style: .continuous))
            .overlay {
                if style == .waiting {
                    RoundedRectangle(cornerRadius: 6.4, style: .continuous).stroke(Color(hex: "#FBBF24").opacity(0.25), lineWidth: 2)
                        .phaseAnimator([0.4, 1.0]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.8) }
                }
            }
    }

    private func bar(_ percent: Double, _ color: Color) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(fg.opacity(0.12))
                Capsule().fill(color).frame(width: g.size.width * max(0, min(100, percent)) / 100)
                    .animation(.easeOut(duration: 0.3), value: percent >= 100)
            }
        }
        .frame(height: 6)
    }

    // MARK: 状态行和日志

    @ViewBuilder private var status: some View {
        HStack(alignment: .top, spacing: 8) {
            if connecting {
                ProgressView().controlSize(.mini).tint(fg.opacity(0.6))
                if session.awaitingUser {
                    Text("等待用户输入")
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("将在 \(max(0, Int(session.deadline.timeIntervalSince(ctx.date).rounded(.up))))s 后超时")
                    }
                }
            } else if let error {
                Circle().fill(ui.destructive).frame(width: 6, height: 6).padding(.top, 5)
                Text(error).foregroundStyle(ui.destructive).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.ui(11))
        .foregroundStyle(fg.opacity(0.6))
    }

    private var logList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(session.logs.enumerated()), id: \.offset) { i, line in
                    let isError = !connecting && error != nil && i == session.logs.count - 1 && line == error
                    HStack(alignment: .top, spacing: 8) {
                        Circle().fill(isError ? ui.destructive : Color(hex: "#10B981")).frame(width: 6, height: 6).padding(.top, 6)
                        Text(line).font(.ui(12)).foregroundStyle(isError ? ui.destructive : fg.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 176)
        .fixedSize(horizontal: false, vertical: true)
        .background(bg.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(fg.opacity(0.1), lineWidth: 1))
        .transition(.opacity)
    }

    private func outlineButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.ui(11, .medium))
                .padding(.horizontal, 12).frame(height: 28)
                .overlay(RoundedRectangle(cornerRadius: 6.4, style: .continuous).stroke(fg.opacity(0.15), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 桌面版 TerminalServerStats：CPU、内存、磁盘、下行/上行网速、延迟，10px 字、80% 不透明
struct ServerStatsBar: View {
    let stats: ServerStats

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                item("cpu", "\(stats.cpuPercent.map { "\($0)%" } ?? "--")\(stats.cores.map { " (\($0)C)" } ?? "")")
                if let used = stats.memUsedMB, let total = stats.memTotalMB {
                    item("memory-stick", String(format: "%.1f/%.1fG", used / 1024, total / 1024))
                }
                if let used = stats.diskUsedKB, let total = stats.diskTotalKB {
                    item("hard-drive", String(format: "%.2f/%.2fG", used / 1048576, total / 1048576) + (stats.diskPercent.map { " (\($0)%)" } ?? ""))
                }
                item("arrow-down-to-line", ServerStats.speed(stats.rxPerSec), tint: Color(hex: "#34D399"))
                item("arrow-up-from-line", ServerStats.speed(stats.txPerSec), tint: Color(hex: "#38BDF8"))
                if let ms = stats.latencyMs { item("activity", "\(ms)ms", tint: Color(hex: "#A78BFA")) }
            }
            .font(.ui(10, .medium).monospacedDigit())
            .opacity(stats.hasData ? 0.8 : 0.45)
        }
        .frame(height: 16)
    }

    private func item(_ icon: String, _ text: String, tint: Color? = nil) -> some View {
        HStack(spacing: 3) {
            Lucide(icon, size: 10).foregroundStyle(tint ?? .primary)
            Text(text)
        }
    }
}

/// 把会话里常驻的 SwiftTerm 视图放进 SwiftUI。
struct TerminalContainer: UIViewRepresentable {
    let session: TerminalSession

    /// 快捷键栏是键盘附件，跟键盘一起动。终端底边自己算：键盘(含快捷键栏)顶部以上，
    /// 一次到位不做动画，避免逐帧重排导致内容弹跳。
    final class Coordinator {
        var bottom: NSLayoutConstraint?
        weak var container: UIView?
        weak var terminal: UIView?
        private var observers: [NSObjectProtocol] = []

        init() {
            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { self?.update(note, final: false) }
            })
            observers.append(nc.addObserver(forName: UIResponder.keyboardDidChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { self?.update(note, final: true) }
            })
        }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        @MainActor private func update(_ note: Notification, final: Bool) {
            guard let container, let bottom, let window = container.window,
                  let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let kb = container.convert(end, from: window.screen.coordinateSpace)
            var top = kb.minY
            // 键盘附件(快捷键栏)：动画结束后以它的实际位置为准，有的系统版本报的键盘高度不含它
            if final, end.minY < window.bounds.maxY - 1,
               let acc = (terminal as? UIResponder)?.inputAccessoryView, acc.window != nil {
                top = min(top, container.convert(acc.bounds, from: acc).minY)
            }
            let overlap = max(0, container.bounds.maxY - top)
            let target = -max(overlap, window.safeAreaInsets.bottom)
            guard abs(bottom.constant - target) > 0.5 else { return }
            UIView.performWithoutAnimation {
                bottom.constant = target
                container.layoutIfNeeded()
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .clear
        context.coordinator.container = container
        attach(to: container, context: context)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if session.terminal.superview !== container { attach(to: container, context: context) }
    }

    private func attach(to container: UIView, context: Context) {
        let tv = session.terminal
        tv.removeFromSuperview()
        tv.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(tv)
        context.coordinator.terminal = tv
        let bottom = tv.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: 0)
        context.coordinator.bottom = bottom
        NSLayoutConstraint.activate([
            tv.leadingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.leadingAnchor, constant: 6),
            tv.trailingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.trailingAnchor, constant: -4),
            tv.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            bottom,
        ])
        DispatchQueue.main.async {
            bottom.constant = -(container.window?.safeAreaInsets.bottom ?? 0)
            _ = tv.becomeFirstResponder()
        }
    }
}

