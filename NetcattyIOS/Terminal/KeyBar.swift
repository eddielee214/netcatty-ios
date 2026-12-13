import SwiftUI
import SwiftTerm
import UIKit

/// 键盘上方的一排快捷键 + 可切换的「功能键盘」(替代 SwiftTerm 自带的工具栏)。
@MainActor @Observable
final class KeyBarModel {
    weak var terminal: SessionTerminalView?
    var ctrl = false { didSet { terminal?.controlModifier = ctrl } }
    var alt = false { didSet { terminal?.metaModifier = alt } }
    /// 正在显示功能键盘(代替系统键盘)
    var showingPanel = false
    /// 键盘(系统键盘或功能键盘)是否弹出
    var keyboardVisible = false
    var background: SwiftUI.Color = .black
    var foreground: SwiftUI.Color = .white
    var isDark = true
    /// 点了回形针：由终端页弹出选择照片/文件
    var onAttach: (() -> Void)?

    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keyboardVisible = true }
        })
        observers.append(nc.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keyboardVisible = false }
        })
        observers.append(nc.addObserver(forName: .terminalViewControlModifierReset, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, note.object as AnyObject? === self.terminal else { return }
                if self.ctrl { self.ctrl = false }
            }
        })
        observers.append(nc.addObserver(forName: .terminalViewMetaModifierReset, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, note.object as AnyObject? === self.terminal else { return }
                if self.alt { self.alt = false }
            }
        })
    }

    func click() { UIDevice.current.playInputClick() }

    /// 普通字符：走终端的文字输入(带上 ctrl/alt)
    func type(_ text: String) {
        click()
        terminal?.insertText(text)
    }

    /// 原始字节(控制字符、转义序列)
    func send(_ bytes: [UInt8]) {
        click()
        terminal?.send(bytes)
        ctrl = false
        alt = false
    }

    func arrow(_ dir: Character) {
        click()
        guard let t = terminal else { return }
        switch dir {
        case "u": t.sendKeyUp()
        case "d": t.sendKeyDown()
        case "l": t.sendKeyLeft()
        default: t.sendKeyRight()
        }
    }

    func home() { click(); terminal?.sendKeyHome() }
    func end() { click(); terminal?.sendKeyEnd() }

    func paste() {
        click()
        guard let s = UIPasteboard.general.string, !s.isEmpty else { return }
        terminal?.paste(nil)
    }

    func togglePanel() {
        click()
        guard let t = terminal else { return }
        showingPanel.toggle()
        t.inputView = showingPanel ? KeyPanelInputView(model: self) : nil
        if !t.isFirstResponder { _ = t.becomeFirstResponder() }
        UIView.performWithoutAnimation { t.reloadInputViews() }
    }

    func toggleKeyboard() {
        click()
        guard let t = terminal else { return }
        if t.isFirstResponder { _ = t.resignFirstResponder() } else { _ = t.becomeFirstResponder() }
    }
}

// MARK: - 键盘上方那一排

/// 作为键盘附件挂在键盘上，和键盘一起出现、一起收起
final class KeyBarAccessoryView: UIInputView {
    private let host: UIHostingController<KeyBarRow>

    init(model: KeyBarModel) {
        host = UIHostingController(rootView: KeyBarRow(model: model))
        super.init(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 52), inputViewStyle: .default)
        autoresizingMask = [.flexibleWidth]
        host.view.backgroundColor = .clear
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.sizingOptions = []
        addSubview(host.view)
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 52) }

    required init?(coder: NSCoder) { fatalError() }
}

struct KeyBarRow: View {
    let model: KeyBarModel

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    BarKey(model: model) {
                        VStack(spacing: -2) { Text("shift"); Text("tab") }.font(.ui(14))
                    } action: { model.send(EscapeSequences.cmdBackTab) }
                    BarKey(model: model, text: "?") { model.type("?") }
                    BarKey(model: model, text: "/") { model.type("/") }
                    BarKey(model: model) { Lucide("paperclip", size: 19) } action: { model.click(); model.onAttach?() }
                    BarKey(model: model, text: "esc") { model.send(EscapeSequences.cmdEsc) }
                    BarKey(model: model, text: "tab") { model.send(EscapeSequences.cmdTab) }
                    BarKey(model: model, text: "ctrl", active: model.ctrl) { model.click(); model.ctrl.toggle() }
                    BarKey(model: model, text: "alt", active: model.alt) { model.click(); model.alt.toggle() }
                    BarKey(model: model, text: "~") { model.type("~") }
                    BarKey(model: model, text: "|") { model.type("|") }
                    BarKey(model: model, text: "-") { model.type("-") }
                    RepeatKey(model: model, icon: "arrow-left") { model.arrow("l") }
                    RepeatKey(model: model, icon: "arrow-up") { model.arrow("u") }
                    RepeatKey(model: model, icon: "arrow-down") { model.arrow("d") }
                    RepeatKey(model: model, icon: "arrow-right") { model.arrow("r") }
                }
                .padding(.horizontal, 6)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.9), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))

            SquareKey(model: model) {
                if model.showingPanel {
                    Text("ABC").font(.ui(15, .semibold))
                } else {
                    Lucide("layout-grid", size: 20)
                }
            } action: { model.togglePanel() }
            SquareKey(model: model) {
                Lucide(model.keyboardVisible ? "keyboard-off" : "keyboard", size: 20)
            } action: { model.toggleKeyboard() }
                .padding(.trailing, 8)
        }
        .frame(height: 52)
        .background(model.background)
    }
}

/// 透明底的文字键，按下时有浅色底
private struct BarKey<Label: View>: View {
    let model: KeyBarModel
    var active = false
    @ViewBuilder var label: Label
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(active ? model.background : model.foreground.opacity(0.85))
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 40)
                .background(active ? model.foreground.opacity(0.85) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(model: model))
    }
}

extension BarKey where Label == Text {
    init(model: KeyBarModel, text: String, active: Bool = false, action: @escaping () -> Void) {
        self.model = model
        self.active = active
        self.label = Text(text).font(.ui(18))
        self.action = action
    }
}

/// 按住连发(方向键)
private struct RepeatKey: View {
    let model: KeyBarModel
    let icon: String
    let fire: () -> Void
    @State private var timer: Timer?
    @State private var pressed = false

    var body: some View {
        Lucide(icon, size: 18)
            .foregroundStyle(model.foreground.opacity(0.85))
            .frame(minWidth: 44, minHeight: 40)
            .background(pressed ? model.foreground.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        fire()
                        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { _ in
                            MainActor.assumeIsolated {
                                timer = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { _ in
                                    MainActor.assumeIsolated { fire() }
                                }
                            }
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        timer?.invalidate()
                        timer = nil
                    }
            )
            .onDisappear { timer?.invalidate() }
    }
}

/// 右侧圆角方块按钮(功能键盘切换、收起键盘)
private struct SquareKey<Label: View>: View {
    let model: KeyBarModel
    @ViewBuilder var label: Label
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(model.foreground.opacity(0.9))
                .frame(width: 46, height: 42)
                .background(model.foreground.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(KeyPressStyle(model: model))
    }
}

private struct KeyPressStyle: ButtonStyle {
    let model: KeyBarModel
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? model.foreground.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - 功能键盘(代替系统键盘)

final class KeyPanelInputView: UIInputView {
    private let host: UIHostingController<KeyPanel>

    init(model: KeyBarModel) {
        host = UIHostingController(rootView: KeyPanel(model: model))
        let height: CGFloat = 7 * 44 + 6 * 8 + 40
        super.init(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: height), inputViewStyle: .default)
        allowsSelfSizing = true
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.sizingOptions = []
        addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
            host.view.heightAnchor.constraint(equalToConstant: height),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

private struct PanelKey: Identifiable {
    let id: String
    let label: String
    var icon: String?
    let action: @MainActor (KeyBarModel) -> Void

    static func ctrl(_ letter: Character) -> PanelKey {
        let code = UInt8(letter.asciiValue! & 0x1f)
        return PanelKey(id: "^\(letter)", label: "^\(letter)") { $0.send([code]) }
    }
    static func text(_ s: String) -> PanelKey { PanelKey(id: s, label: s) { $0.type(s) } }
    static func bytes(_ label: String, _ b: [UInt8]) -> PanelKey { PanelKey(id: label, label: label) { $0.send(b) } }
}

private struct KeyPanel: View {
    let model: KeyBarModel

    private var left: [[PanelKey]] {
        [
            [.ctrl("C"), .ctrl("I"), .ctrl("S"), .ctrl("Z")],
            [PanelKey(id: "home", label: "home") { $0.home() }, .bytes("pgUp", EscapeSequences.cmdPageUp),
             .bytes("pgDn", EscapeSequences.cmdPageDown), PanelKey(id: "end", label: "end") { $0.end() }],
            [.text("*"), .text("$"), .text("%"), .text("^")],
            [.text("{"), .text("}"), .text("["), .text("]")],
            (0..<4).map { i in .bytes("F\(i + 1)", EscapeSequences.cmdF[i]) },
            (4..<8).map { i in .bytes("F\(i + 5)", EscapeSequences.cmdF[i + 4]) },
            [.ctrl("R"), .ctrl("G"), .ctrl("N"), .ctrl("P")],
        ]
    }

    private var right: [[PanelKey]] {
        [
            [.text("/"), .text("|"), .text("~"), .text("-")],
            [.text("="), .text(":"), .text(";"), .text("!")],
            [.text("<"), .text(">"), .text("("), .text(")")],
            [PanelKey(id: "paste", label: "paste") { $0.paste() }, .bytes("del", EscapeSequences.cmdDelKey),
             .bytes("ins", EscapeSequences.cmdInsert), .text("@")],
            (4..<8).map { i in .bytes("F\(i + 1)", EscapeSequences.cmdF[i]) },
            [.bytes("^_", [0x1f]), .bytes("^L", [0x0c]), .bytes("Alt-r", [0x1b, 0x72]), .bytes("^X^X", [0x18, 0x18])],
            [PanelKey(id: "◀", label: "", icon: "l") { $0.arrow("l") }, PanelKey(id: "▲", label: "", icon: "u") { $0.arrow("u") },
             PanelKey(id: "▼", label: "", icon: "d") { $0.arrow("d") }, PanelKey(id: "▶", label: "", icon: "r") { $0.arrow("r") }],
        ]
    }

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 8
            let middle: CGFloat = 20
            let w = (geo.size.width - 24 - middle - gap * 6) / 8
            HStack(alignment: .top, spacing: middle) {
                block(left, width: w, gap: gap)
                block(right, width: w, gap: gap)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
        }
        .background(model.background)
    }

    private func block(_ rows: [[PanelKey]], width: CGFloat, gap: CGFloat) -> some View {
        VStack(spacing: gap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: gap) {
                    ForEach(row) { key in
                        Button { key.action(model) } label: {
                            Group {
                                if let dir = key.icon {
                                    Triangle(direction: dir).fill(model.foreground.opacity(0.75)).frame(width: 14, height: 14)
                                } else {
                                    Text(key.label).font(.ui(key.label.count > 3 ? 14 : 16)).minimumScaleFactor(0.6).lineLimit(1)
                                }
                            }
                            .foregroundStyle(model.foreground.opacity(0.75))
                            .frame(width: width, height: 44)
                        }
                        .buttonStyle(PanelKeyStyle(model: model))
                    }
                }
            }
        }
    }
}

private struct PanelKeyStyle: ButtonStyle {
    let model: KeyBarModel
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(model.foreground.opacity(configuration.isPressed ? 0.2 : 0.07), in: RoundedRectangle(cornerRadius: 9))
    }
}

/// ◀ ▲ ▼ ▶ 实心三角
private struct Triangle: Shape {
    let direction: String
    func path(in r: CGRect) -> Path {
        var p = Path()
        switch direction {
        case "u": p.move(to: CGPoint(x: r.midX, y: r.minY + 1)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 1)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - 1))
        case "d": p.move(to: CGPoint(x: r.minX, y: r.minY + 1)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + 1)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY - 1))
        case "l": p.move(to: CGPoint(x: r.maxX - 1, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - 1, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX + 1, y: r.midY))
        default: p.move(to: CGPoint(x: r.minX + 1, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - 1, y: r.midY)); p.addLine(to: CGPoint(x: r.minX + 1, y: r.maxY))
        }
        p.closeSubpath()
        return p
    }
}
