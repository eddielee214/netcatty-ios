import SwiftUI

/// 补全弹窗：照桌面版 components/terminal/autocomplete/AutocompletePopup.tsx 移植。
/// 颜色从终端主题算(背景/前景/光标色按 color-mix 混合)，来源标记、文件类型图标、选中行的强调色竖条和按键提示、
/// 右侧说明面板、子目录级联面板都和桌面版一致；位置由桌面版的 computeAutocompletePopupPlacement 计算。
struct AutocompletePopup: View {
    let session: TerminalSession
    let autocomplete: Autocomplete

    @State private var measured: CGSize = .zero

    private struct Layout: Decodable {
        let left: CGFloat, top: CGFloat, renderUpward: Bool, maxHeight: CGFloat, detailPanelHeight: CGFloat
        let availableWidth: CGFloat, setMayShowDetailPanel: Bool, commandColumnWidth: CGFloat
    }

    /// SOURCE_LABELS
    static let sourceLabels: [String: (label: String, full: String, color: Color)] = [
        "history": ("h", "History", Color(hex: 0xFBBF24)),
        "command": ("c", "Command", Color(hex: 0x34D399)),
        "subcommand": ("s", "Subcommand", Color(hex: 0x60A5FA)),
        "option": ("o", "Option", Color(hex: 0xA78BFA)),
        "arg": ("a", "Argument", Color(hex: 0xF87171)),
        "path": ("p", "Path", Color(hex: 0x38BDF8)),
        "snippet": ("{}", "Snippet", Color(hex: 0xC084FC)),
        "plugin": ("P", "Plugin", Color(hex: 0xF472B6)),
    ]
    /// FILE_TYPE_CONFIG
    static let fileTypes: [String: (icon: String, color: Color)] = [
        "directory": ("folder", Color(hex: 0x38BDF8)),
        "file": ("file", Color(hex: 0x94A3B8)),
        "symlink": ("link", Color(hex: 0xA78BFA)),
    ]

    var body: some View {
        let ac = autocomplete
        if ac.popupVisible, !ac.suggestions.isEmpty, let layout = computeLayout() {
            let colors = Palette(theme: session.terminal.theme)
            let origin = session.terminal.frame.origin
            content(layout, colors)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { measured = $0 }
                .offset(x: origin.x + layout.left, y: origin.y + layout.top)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func computeLayout() -> Layout? {
        // 依赖这些状态，变化时重新计算位置
        _ = (autocomplete.suggestions, autocomplete.anchor, autocomplete.expandUpward, autocomplete.subDirPanels)
        let m = measured.width > 0 ? "{\"width\":\(measured.width),\"height\":\(measured.height)}" : "{}"
        guard let r = AutocompleteCore.shared.call("layout", [autocomplete.sid, m])?.toString(),
              let d = r.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Layout.self, from: d)
    }

    /// 主列表 400、子目录面板 240、说明面板 280，间隔 4，整体不超过 availableWidth(和桌面版 flex 收缩一样按宽度比例压缩)
    private func widths(_ l: Layout) -> (main: CGFloat, sub: CGFloat, detail: CGFloat, minMain: CGFloat) {
        let panels = CGFloat(autocomplete.subDirPanels.count)
        let detail: CGFloat = l.setMayShowDetailPanel ? 280 : 0
        let gaps = 4 * (panels + (l.setMayShowDetailPanel ? 1 : 0))
        let want = 400 + panels * 240 + detail
        let avail = max(0, l.availableWidth - gaps)
        let minMain = min(180, l.setMayShowDetailPanel ? l.availableWidth / 2 : l.availableWidth)
        guard want > avail, want > 0 else { return (400, 240, detail, minMain) }
        let k = avail / want
        let main = max(minMain, 400 * k)
        let rest = max(0, avail - main)
        let restWant = panels * 240 + detail
        let k2 = restWant > 0 ? min(1, rest / restWant) : 1
        return (main, max(0, 240 * k2), detail * k2, minMain)
    }

    @ViewBuilder
    private func content(_ l: Layout, _ c: Palette) -> some View {
        let w = widths(l)
        HStack(alignment: l.renderUpward ? .bottom : .top, spacing: 4) {
            ClampedIdealWidth(min: w.minMain, max: w.main) { mainList(l, c) }
            ForEach(Array(autocomplete.subDirPanels.enumerated()), id: \.element.dirPath) { level, panel in
                subPanel(panel, level: level, l, c).frame(width: w.sub)
            }
            if l.setMayShowDetailPanel {
                detailPanel(l, c).frame(width: w.detail, height: l.detailPanelHeight)
            }
        }
        .frame(maxWidth: l.availableWidth, alignment: .leading)
    }

    private func box<V: View>(_ c: Palette, _ l: Layout, @ViewBuilder _ v: () -> V) -> some View {
        v()
            .background(c.popupBg, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(c.popupBorder, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .shadow(color: .black.opacity(0.15), radius: 3, y: l.renderUpward ? -2 : 2)
    }

    private func mainList(_ l: Layout, _ c: Palette) -> some View {
        let items = autocomplete.suggestions
        let rowsHeight = CGFloat(items.count) * 28 + 8
        return box(c, l) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(items) { s in row(s, l, c).id(s.id) }
                    }
                    .padding(.vertical, 4)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: autocomplete.selectedIndex) { _, i in if i >= 0 { proxy.scrollTo(i) } }
            }
            .frame(height: min(rowsHeight, l.maxHeight))
        }
    }

    private func row(_ s: Autocomplete.Suggestion, _ l: Layout, _ c: Palette) -> some View {
        let selected = s.id == autocomplete.selectedIndex
        let src = Self.sourceLabels[s.source] ?? Self.sourceLabels["command"]!
        let inlineDesc = s.source != "snippet" && !(s.description ?? "").isEmpty
        return HStack(spacing: 8) {
            if s.source == "path", let ft = s.fileType {
                fileIcon(ft)
            } else {
                Text(src.label).font(.ui(10, .semibold)).foregroundStyle(src.color)
                    .frame(width: 18, height: 18)
                    .background(src.color.opacity(0x15 / 255), in: RoundedRectangle(cornerRadius: 3))
                    .accessibilityLabel(src.full)
            }
            Text(s.displayText)
                .font(.ui(13, selected ? .medium : .regular)).foregroundStyle(c.text)
                .lineLimit(1).truncationMode(.tail)
                .frame(width: inlineDesc ? l.commandColumnWidth : nil, alignment: .leading)
                .frame(maxWidth: inlineDesc ? nil : .infinity, alignment: .leading)
            if inlineDesc, let d = s.description {
                Text(d).font(.ui(11)).foregroundStyle(c.dimColor).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let f = s.frequency, f > 1 {
                Text("×\(f)").font(.ui(10)).foregroundStyle(c.dimColor)
            }
            if s.source == "path", s.fileType == "directory" {
                Text("›").font(.ui(10)).foregroundStyle(c.dimColor).opacity(selected ? 0.6 : 0).padding(.leading, 2)
            }
            if selected {
                HStack(spacing: 3) {
                    if s.source == "path", s.fileType == "directory" { keyCap("→", c) }
                    keyCap("⏎", c)
                }
                .padding(.leading, 4)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(minHeight: 28)
        .background(selected ? c.selectedBg : .clear)
        .overlay(alignment: .leading) { if selected { Rectangle().fill(c.selectedRail).frame(width: 2) } }
        .contentShape(Rectangle())
        .onTapGesture { autocomplete.select(s.id) }
    }

    private func fileIcon(_ type: String) -> some View {
        let cfg = Self.fileTypes[type] ?? Self.fileTypes["file"]!
        return Lucide(cfg.icon, size: 14).foregroundStyle(cfg.color).frame(width: 18, height: 18)
    }

    private func keyCap(_ label: String, _ c: Palette) -> some View {
        Text(label).font(.ui(11)).foregroundStyle(c.mix(c.dim, c.popupBgRaw, 0.8))
            .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16, maxHeight: 16)
            .background(c.mix(c.dim, c.popupBgRaw, 0.12), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(c.dimColor.opacity(0.35), lineWidth: 1))
    }

    private func subPanel(_ p: Autocomplete.SubDirPanel, level: Int, _ l: Layout, _ c: Palette) -> some View {
        let focus = autocomplete.subDirFocusLevel
        return box(c, l) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(p.entries.enumerated()), id: \.offset) { idx, e in
                            let subSel = level == focus && idx == p.selectedIndex
                            let trail = idx == p.selectedIndex && level < focus
                            HStack(spacing: 8) {
                                fileIcon(e.type)
                                Text(e.name + (e.type == "directory" ? "/" : "")).font(.ui(13)).foregroundStyle(c.text)
                                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                if e.type == "directory" {
                                    Text("›").font(.ui(10)).foregroundStyle(c.dimColor).opacity(subSel || trail ? 0.6 : 0).padding(.leading, 2)
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(subSel ? c.selectedBg : trail ? c.hoverBg : .clear)
                            .overlay(alignment: .leading) { if subSel { Rectangle().fill(c.selectedRail).frame(width: 2) } }
                            .id(idx)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: p.selectedIndex) { _, i in proxy.scrollTo(i) }
            }
            .frame(height: min(CGFloat(p.entries.count) * 26 + 8, l.maxHeight))
        }
    }

    private func detailPanel(_ l: Layout, _ c: Palette) -> some View {
        let i = autocomplete.selectedIndex
        let item = i >= 0 && i < autocomplete.suggestions.count ? autocomplete.suggestions[i] : nil
        let visible = item.map { $0.source != "path" && !($0.description ?? "").isEmpty } ?? false
        return box(c, l) {
            ScrollView {
                if visible, let item {
                    let src = Self.sourceLabels[item.source] ?? Self.sourceLabels["command"]!
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(item.displayText).font(.ui(13, .semibold)).foregroundStyle(c.text)
                            Text(src.full).font(.ui(10)).foregroundStyle(src.color)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(src.color.opacity(0x15 / 255), in: RoundedRectangle(cornerRadius: 3))
                        }
                        if item.source == "snippet" {
                            Text(item.description ?? "").font(.mono(11)).foregroundStyle(c.dimColor).lineSpacing(2)
                        } else {
                            Text(item.description ?? "").font(.ui(12)).foregroundStyle(c.dimColor).lineSpacing(3)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .textSelection(.enabled)
                }
            }
        }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
    }

    /// 桌面版里的 color-mix(in srgb, …)
    struct Palette {
        let bg: UIColor, fg: UIColor, accent: UIColor
        init(theme: TerminalTheme?) {
            bg = theme?.background ?? UIColor(hex: 0x1E1E2E)
            fg = theme?.foreground ?? UIColor(hex: 0xCDD6F4)
            accent = theme?.colors["cursor"].flatMap { UIColor(hex: $0) } ?? theme?.colors["selection"].flatMap { UIColor(hex: $0) } ?? fg
        }
        func mixUI(_ a: UIColor, _ b: UIColor, _ fa: CGFloat) -> UIColor {
            var (r1, g1, b1, a1, r2, g2, b2, a2) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
            a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
            b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
            return UIColor(red: r1 * fa + r2 * (1 - fa), green: g1 * fa + g2 * (1 - fa), blue: b1 * fa + b2 * (1 - fa), alpha: a1 * fa + a2 * (1 - fa))
        }
        func mix(_ a: UIColor, _ b: UIColor, _ fa: CGFloat) -> Color { Color(uiColor: mixUI(a, b, fa)) }
        var popupBgRaw: UIColor { mixUI(bg, fg, 0.92) }
        var popupBg: Color { Color(uiColor: popupBgRaw) }
        var popupBorder: Color { mix(bg, fg, 0.75) }
        var selectedBg: Color { mix(accent, bg, 0.26) }
        var selectedRail: Color { mix(accent, bg, 0.6) }
        var hoverBg: Color { mix(accent, bg, 0.12) }
        var text: Color { Color(uiColor: fg) }
        var dim: UIColor { mixUI(fg, bg, 0.5) }
        var dimColor: Color { Color(uiColor: dim) }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// 和 CSS 的 min-width / max-width 一样：按内容的理想宽度，夹在 [min, max] 之间
private struct ClampedIdealWidth: Layout {
    let min: CGFloat, max: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let v = subviews.first else { return .zero }
        let ideal = v.sizeThatFits(.init(width: nil, height: proposal.height)).width
        let w = Swift.max(min, Swift.min(max, ideal))
        return CGSize(width: w, height: v.sizeThatFits(.init(width: w, height: proposal.height)).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: bounds.height))
    }
}

/// 幽灵文本 / 行内提示：桌面版 GhostTextAddon 在 .xterm-screen 上叠一个 opacity 0.4 的 span，
/// 位置(left/top)由它按光标格子算好，这里原样画出来。
struct GhostTextOverlay: View {
    let session: TerminalSession
    let autocomplete: Autocomplete

    var body: some View {
        let tv = session.terminal
        let origin = tv.frame.origin
        let fg = Color(uiColor: tv.theme?.foreground ?? .white)
        ZStack(alignment: .topLeading) {
            ForEach([autocomplete.ghost, autocomplete.hint].compactMap { $0 }, id: \.text) { g in
                Text(g.text)
                    .font(Font(tv.font))
                    .foregroundStyle(fg)
                    .opacity(0.4)
                    .fixedSize()
                    .offset(x: origin.x + g.left, y: origin.y + g.top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}
