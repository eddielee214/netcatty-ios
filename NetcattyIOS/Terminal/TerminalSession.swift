import Citadel
import Foundation
import NIOCore
import NIOSSH
import Observation
import SwiftTerm
import SwiftUI
import UIKit

/// 一个 SSH 终端会话：SSH 连接 + PTY + SwiftTerm 视图。视图一直保留，切换标签不丢屏幕内容。
@MainActor @Observable
final class TerminalSession: Identifiable {
    enum State: Equatable {
        case connecting
        case connected
        case disconnected(String?)
    }

    let id = UUID()
    private(set) var host: Host
    private(set) var state: State = .connecting
    var title: String
    /// 是被动断开的(网络断了、App 进后台)，回前台时自动重连
    private(set) var droppedUnexpectedly = false

    @ObservationIgnored let terminal: SessionTerminalView
    let autocomplete: Autocomplete
    let stats = ServerStats()
    let keyBar = KeyBarModel()
    /// 仅开发截图用：顶栏显示的地址
    @ObservationIgnored var displayAddressOverride: String?

    /// 连接动画用：阶段、开始时间、日志、超时
    enum Stage: Int { case dialing, verified, connected }
    private(set) var stage: Stage = .dialing
    private(set) var stageStartedAt = Date()
    private(set) var logs: [String] = []
    private(set) var awaitingUser = false
    private(set) var deadline = Date().addingTimeInterval(SessionTimeouts.connect)
    /// 曾经连上过(断开后显示「重新连接」而不是连接失败)
    private(set) var everConnected = false
    /// 终端里正在跑的编程 Agent(claude)及其状态，决定标签图标和「回复完成」通知
    private(set) var codingCli: String?
    private(set) var cliPhase: CodingCli.Phase = .idle
    /// 由 SessionManager 设置：用户此刻正看着这个终端(看着就不弹通知)
    @ObservationIgnored var isVisibleToUser: () -> Bool = { false }
    @ObservationIgnored private var lastSpinnerGlyph: Character?
    @ObservationIgnored private var lastAnimatedAt = Date.distantPast
    @ObservationIgnored private var lastRawTitle = ""
    @ObservationIgnored private var lastOSCNotificationAt = Date.distantPast
    @ObservationIgnored private var idleCheck: Task<Void, Never>?
    @ObservationIgnored private var pendingAuthLog: String?
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    @ObservationIgnored private var client: SSHClient?
    @ObservationIgnored private var writer: TTYStdinWriter?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let connector: SSHConnector

    init(host: Host, connector: SSHConnector) {
        self.host = host
        self.connector = connector
        self.title = host.displayName
        self.autocomplete = Autocomplete(host: host.raw, terminalSettings: connector.vault.settings?["terminalSettings"]?.objectValue)
        self.terminal = SessionTerminalView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        autocomplete.terminal = terminal
        autocomplete.snippets = connector.vault.snippets.map { .object($0.raw) }
        terminal.session = self
        keyBar.terminal = terminal
        terminal.inputAccessoryView = KeyBarAccessoryView(model: keyBar)
        applyTheme()
        autocomplete.onCommand = { [weak self] cmd in self?.commandSubmitted(cmd) }
        // 补全接受的文字直接写给服务器(桌面版 onAcceptText → writeToSession，不再回送补全)
        autocomplete.onAcceptText = { [weak self] text in self?.send(Data(text.utf8)) }
    }

    func refreshAutocomplete() {
        autocomplete.update(host: connector.vault.host(id: host.id)?.raw ?? host.raw,
                            terminalSettings: connector.vault.settings?["terminalSettings"]?.objectValue,
                            snippets: connector.vault.snippets.map { .object($0.raw) })
    }

    func connect() {
        task?.cancel()
        state = .connecting
        droppedUnexpectedly = false
        if let latest = connector.vault.host(id: host.id) { host = latest }
        let host = self.host
        stage = .dialing
        stageStartedAt = Date()
        logs = ["正在连接 \(host.hostname):\(host.port)"]
        awaitingUser = false
        pendingAuthLog = nil
        deadline = Date().addingTimeInterval(SessionTimeouts.connect)
        startTimeoutWatch()
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let client = try await self.connector.connect(host) { [weak self] step in self?.handle(step) }
                self.client = client
                client.onDisconnect { [weak self] in
                    Task { @MainActor in self?.handleDrop(nil) }
                }
                let dims = self.terminal.terminalDimensions
                let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                    wantReply: true, term: "xterm-256color",
                    terminalCharacterWidth: max(dims.cols, 20), terminalRowHeight: max(dims.rows, 5),
                    terminalPixelWidth: 0, terminalPixelHeight: 0,
                    terminalModes: SSHTerminalModes([.ECHO: 1]))
                try await client.withPTY(request) { [weak self] inbound, outbound in
                    guard let self else { return }
                    await MainActor.run {
                        self.writer = outbound
                        self.logs.append("已打开终端(xterm-256color)")
                        self.stage = .connected
                        self.everConnected = true
                        self.timeoutTask?.cancel()
                        self.state = .connected
                        self.autocomplete.attach(client: client)
                        self.stats.start(client: client)
                        self.recordConnected(client: client)
                        if let cmd = host.startupCommand, !cmd.isEmpty { self.send(Data((cmd + "\n").utf8)) }
                    }
                    for try await chunk in inbound {
                        let buffer: ByteBuffer
                        switch chunk {
                        case .stdout(let b): buffer = b
                        case .stderr(let b): buffer = b
                        }
                        let bytes = Array(buffer.readableBytesView)
                        await MainActor.run {
                            self.terminal.feed(byteArray: bytes[...])
                            self.autocomplete.rendered()
                        }
                    }
                }
                self.finish(message: nil, unexpected: false)
            } catch is CancellationError {
                self.finish(message: nil, unexpected: false)
            } catch {
                self.finish(message: SSHConnector.describe(error), unexpected: self.state == .connected)
            }
        }
    }

    // MARK: 编程 Agent(Claude)识别和通知

    private func commandSubmitted(_ cmd: String) {
        guard let p = CodingCli.provider(fromCommand: cmd) else { return }
        codingCli = p
        TerminalNotifier.requestPermission()
    }

    func titleChanged(_ raw: String) {
        let previousPhase = cliPhase
        if let p = CodingCli.provider(fromTitle: raw) {
            if codingCli == nil { TerminalNotifier.requestPermission() }
            codingCli = p
        } else if codingCli != nil, CodingCli.shouldClear(title: raw) {
            codingCli = nil
            cliPhase = .idle
        }
        lastRawTitle = raw
        if codingCli != nil {
            let topic = CodingCli.topic(raw)
            title = topic.isEmpty ? host.displayName : topic
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if CodingCli.hasSpinner(trimmed), let glyph = trimmed.first {
                if let last = lastSpinnerGlyph, last != glyph { lastAnimatedAt = Date() }
                lastSpinnerGlyph = glyph
            } else {
                lastSpinnerGlyph = nil
            }
            cliPhase = computePhase()
            scheduleIdleCheck()
        } else {
            title = raw.isEmpty ? host.displayName : raw
        }
        phaseChanged(from: previousPhase)
    }

    /// 标题里的转圈字符在动(或是工作中的字形)= 忙；带 waiting/permission 字样 = 等确认
    private func computePhase() -> CodingCli.Phase {
        let t = lastRawTitle.trimmingCharacters(in: .whitespaces)
        if CodingCli.isWaiting(t) { return .waiting }
        let animating = Date().timeIntervalSince(lastAnimatedAt) < 2.5
        if animating { return .busy }
        if CodingCli.hasSpinner(t), let g = t.first, g != "✳" { return .busy }
        return .idle
    }

    /// 转圈停了以后标题可能不再变化，过一会儿再判断一次
    private func scheduleIdleCheck() {
        idleCheck?.cancel()
        idleCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            guard let self, !Task.isCancelled, self.codingCli != nil else { return }
            let prev = self.cliPhase
            self.cliPhase = self.computePhase()
            self.phaseChanged(from: prev)
        }
    }

    private func phaseChanged(from old: CodingCli.Phase) {
        guard codingCli == "claude", old == .busy, cliPhase != .busy else { return }
        let waiting = cliPhase == .waiting
        let topic = CodingCli.topic(lastRawTitle)
        // Claude 自己发了通知(OSC 9/777)就不再重复
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, Date().timeIntervalSince(self.lastOSCNotificationAt) > 8 else { return }
            guard !(UIApplication.shared.applicationState == .active && self.isVisibleToUser()) else { return }
            TerminalNotifier.post(title: waiting ? "Claude 需要你确认" : "Claude 回复完成",
                                  body: "\(self.host.displayName)\(topic.isEmpty ? "" : " · " + topic)", sessionID: self.id)
        }
    }

    /// 程序通过 OSC 9 / OSC 777 发的通知
    func oscNotification(title: String, body: String) {
        lastOSCNotificationAt = Date()
        guard !(UIApplication.shared.applicationState == .active && isVisibleToUser()) else { return }
        let t = title.isEmpty ? (codingCli == "claude" ? "Claude" : host.displayName) : title
        TerminalNotifier.post(title: t, body: body.isEmpty ? host.displayName : body, sessionID: id)
    }

    private func handle(_ step: SSHConnector.Step) {
        switch step {
        case .dialing:
            break
        case .awaitingUser:
            awaitingUser = true
        case .verified(let note):
            if awaitingUser { deadline = Date().addingTimeInterval(SessionTimeouts.connect) }
            awaitingUser = false
            logs.append(note)
            stage = .verified
            stageStartedAt = Date()
            if let pending = pendingAuthLog { logs.append(pending); pendingAuthLog = nil }
        case .authenticating(let label):
            if awaitingUser { deadline = Date().addingTimeInterval(SessionTimeouts.connect) }
            awaitingUser = false
            if stage == .dialing { pendingAuthLog = label } else { logs.append(label) }
        }
    }

    /// 整个连接过程(不含等用户输入的时间)超过时限就放弃
    private func startTimeoutWatch() {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.state == .connecting else { return }
                if self.awaitingUser { self.deadline = Date().addingTimeInterval(SessionTimeouts.connect); continue }
                if Date() >= self.deadline {
                    self.task?.cancel()
                    self.finish(message: "连接超时(\(Int(SessionTimeouts.connect)) 秒没有连上)", unexpected: false)
                    return
                }
            }
        }
    }

    private func handleDrop(_ message: String?) {
        guard state == .connected else { return }
        finish(message: message ?? "连接已断开", unexpected: true)
    }

    private func finish(message: String?, unexpected: Bool) {
        guard state != .disconnected(message) else { return }
        let wasConnected = state == .connected
        writer = nil
        autocomplete.detach()
        stats.stop()
        timeoutTask?.cancel()
        if let message { logs.append(message) }
        codingCli = nil
        cliPhase = .idle
        idleCheck?.cancel()
        if let client { Task { try? await client.close() } }
        client = nil
        state = .disconnected(message)
        droppedUnexpectedly = unexpected
        if let message {
            terminal.feed(text: "\r\n\u{1b}[31m\(message)\u{1b}[0m\r\n")
        } else if wasConnected {
            terminal.feed(text: "\r\n\u{1b}[2m[会话已结束]\u{1b}[0m\r\n")
        }
    }

    /// 和桌面版一样：记录最近连接时间(主机页「最近连接」用)，并识别发行版图标
    private func recordConnected(client: SSHClient) {
        let vault = connector.vault
        if var h = vault.host(id: host.id) {
            h.raw["lastConnectedAt"] = .number((Date().timeIntervalSince1970 * 1000).rounded())
            vault.save(h)
            host = h
        }
        Task { [weak self] in
            guard let buf = try? await client.executeCommand("cat /etc/os-release 2>/dev/null || uname -a", maxResponseSize: 256 * 1024) else { return }
            if await MainActor.run(body: { self?.displayAddressOverride != nil }) == true { return }
            let distro = Distro.detect(fromOSRelease: String(buffer: buf))
            guard !distro.isEmpty, let self else { return }
            await MainActor.run {
                guard var h = vault.host(id: self.host.id), Distro.normalize(h.raw["distro"]?.stringValue) != distro else { return }
                h.raw["distro"] = .string(distro)
                vault.save(h)
                self.host = h
            }
        }
    }

    func disconnect() {
        task?.cancel()
        task = nil
        stats.stop()
        timeoutTask?.cancel()
        droppedUnexpectedly = false
        let c = client
        client = nil
        writer = nil
        if let c { Task { try? await c.close() } }
        if state != .disconnected(nil) { state = .disconnected(nil) }
    }

    /// 光标在终端容器里的位置(补全弹窗跟着它放)
    func caretRect() -> CGRect {
        let tv = terminal
        guard let container = tv.superview else { return .zero }
        return tv.convert(tv.caretFrame, to: container)
    }

    /// 键盘输入(经过补全跟踪)
    func userInput(_ data: Data) {
        guard writer != nil else { return }
        // 和桌面版 xterm 一样：弹窗打开时方向键 / Tab / 回车 / Esc 先交给补全(attachCustomKeyEventHandler)，
        // 被补全吃掉的就不发给服务器；其余输入先给补全(onData → onAutocompleteInput)再发出去
        if let key = Self.autocompleteKey(for: data), autocomplete.handleKey(key.key, shift: key.shift) { return }
        autocomplete.userTyped(data)
        send(data)
    }

    /// iOS 屏幕键盘没有 keydown 事件，按发出去的字节还原成 xterm 的 KeyboardEvent.key
    private static func autocompleteKey(for data: Data) -> (key: String, shift: Bool)? {
        switch Array(data) {
        case [0x1B, 0x5B, 0x41], [0x1B, 0x4F, 0x41]: return ("ArrowUp", false)
        case [0x1B, 0x5B, 0x42], [0x1B, 0x4F, 0x42]: return ("ArrowDown", false)
        case [0x1B, 0x5B, 0x43], [0x1B, 0x4F, 0x43]: return ("ArrowRight", false)
        case [0x1B, 0x5B, 0x44], [0x1B, 0x4F, 0x44]: return ("ArrowLeft", false)
        case [0x09]: return ("Tab", false)
        case [0x1B, 0x5B, 0x5A]: return ("Tab", true)
        case [0x0D]: return ("Enter", false)
        case [0x1B]: return ("Escape", false)
        default: return nil
        }
    }

    func applyTheme() {
        let theme = TerminalTheme.current(settings: connector.vault.settings)
        terminal.apply(theme: theme)
        keyBar.background = SwiftUI.Color(uiColor: theme.background)
        keyBar.foreground = SwiftUI.Color(uiColor: theme.foreground)
        keyBar.isDark = theme.isDark
    }

    /// 回形针：把照片/文件传到服务器的 /tmp，再把路径敲进终端(给 claude 等读图用)
    private(set) var attachUploading: String?
    func uploadAttachment(data: Data, name: String) async {
        guard let client else { return }
        let safe = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: " ", with: "_")
        let remote = "/tmp/netcatty-\(Int(Date().timeIntervalSince1970))-\(safe)"
        attachUploading = name
        defer { attachUploading = nil }
        do {
            let sftp = try await client.openSFTP()
            defer { Task { try? await sftp.close() } }
            try await sftp.withFile(filePath: remote, flags: [.write, .create, .truncate]) { f in
                var offset = 0
                while offset < data.count {
                    let chunk = data[offset..<min(offset + 256 * 1024, data.count)]
                    try await f.write(ByteBuffer(bytes: chunk), at: UInt64(offset))
                    offset += chunk.count
                }
            }
            terminal.insertText(remote + " ")
        } catch {
            logs.append("上传 \(name) 失败：\(SSHConnector.describe(error))")
            terminal.feed(text: "\r\n[上传 \(name) 失败：\(SSHConnector.describe(error))]\r\n")
        }
    }

    func send(_ data: Data) {
        guard let writer else { return }
        Task { try? await writer.write(ByteBuffer(bytes: data)) }
    }

    func resize(cols: Int, rows: Int) {
        guard let writer, cols > 0, rows > 0 else { return }
        Task { try? await writer.changeSize(cols: cols, rows: rows, pixelWidth: 0, pixelHeight: 0) }
    }
}

/// SwiftTerm 的 iOS 终端视图，把键盘输入和尺寸变化转给会话。
final class SessionTerminalView: TerminalView, TerminalViewDelegate, UIGestureRecognizerDelegate {
    weak var session: TerminalSession?

    /// SwiftTerm 没有公开内部的 Terminal(缓冲区)，补全要读缓冲区：从回调里拿，拿不到时用反射取父类的 terminal 属性
    private weak var engineRef: Terminal?
    var engine: Terminal? {
        if let engineRef { return engineRef }
        var m: Mirror? = Mirror(reflecting: self)
        while let cur = m {
            if let child = cur.children.first(where: { $0.label == "terminal" }), let t = child.value as? Terminal {
                engineRef = t
                return t
            }
            m = cur.superclassMirror
        }
        return nil
    }
    nonisolated override func sizeChanged(source: Terminal) {
        MainActor.assumeIsolated { engineRef = source }
        super.sizeChanged(source: source)
    }

    private(set) var theme: TerminalTheme?

    override init(frame: CGRect) {
        let options = TerminalOptions(cursorStyle: .blinkBlock, scrollback: 10000)
        super.init(frame: frame, font: TerminalPrefs.font, options: options)
        terminalDelegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(focusTap))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    /// 键盘没弹出时点终端一定弹出键盘。SwiftTerm 在程序开了鼠标模式(如 Claude Code)时会把第一下点击转给程序，
    /// 从后台回来时又可能「以为自己还是焦点」但键盘没显示，都会导致要点好几次。
    @objc private func focusTap() {
        guard session?.keyBar.keyboardVisible == false else { return }
        if !isFirstResponder { _ = becomeFirstResponder() }
        // 稍等一下键盘还没出来：是「假焦点」，先放掉再重新拿焦点
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.window != nil, self.session?.keyBar.keyboardVisible == false else { return }
            _ = self.resignFirstResponder()
            _ = self.becomeFirstResponder()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(theme: TerminalTheme) {
        self.theme = theme
        installColors(theme.ansi)
        nativeBackgroundColor = theme.background
        nativeForegroundColor = theme.foreground
        // backgroundColor 由 nativeBackgroundColor 管
        caretColor = theme.uiColor("cursor", .systemBlue)
        selectedTextBackgroundColor = theme.uiColor("selection", UIColor.systemBlue.withAlphaComponent(0.4))
        font = TerminalPrefs.font
        keyboardAppearance = theme.isDark ? .dark : .light
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated {
            session?.resize(cols: newCols, rows: newRows)
            session?.autocomplete.resized()
        }
    }
    func setTerminalTitle(source: TerminalView, title: String) {
        MainActor.assumeIsolated { session?.titleChanged(title) }
    }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        // OSC 7：file://host/path
        guard let directory, let url = URL(string: directory), !url.path.isEmpty else { return }
        MainActor.assumeIsolated { session?.autocomplete.directoryChanged(url.path) }
    }
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        MainActor.assumeIsolated { session?.userInput(Data(data)) }
    }
    func scrolled(source: TerminalView, position: Double) {}
    func clipboardCopy(source: TerminalView, content: Data) {
        if let s = String(data: content, encoding: .utf8) { UIPasteboard.general.string = s }
    }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        UIApplication.shared.open(url)
    }
    func notification(source: TerminalView, title: String, body: String) {
        MainActor.assumeIsolated { session?.oscNotification(title: title, body: body) }
    }
    func bell(source: TerminalView) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

enum TerminalPrefs {
    static var fontSize: Int {
        get { let v = UserDefaults.standard.integer(forKey: "terminalFontSize"); return v == 0 ? 13 : v }
        set { UserDefaults.standard.set(newValue, forKey: "terminalFontSize") }
    }
    /// Menlo(桌面版默认字体)，中文回退到系统字体
    static var font: UIFont {
        UIFont(name: "Menlo-Regular", size: CGFloat(fontSize)) ?? UIFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
    }
}

enum SessionTimeouts {
    /// 桌面版默认 120 秒；手机上网络变化多，60 秒足够
    static let connect: TimeInterval = 60
}
