import SwiftUI

/// 桌面版的界面主题(infrastructure/config/uiThemes.ts 导出成 ui-themes.json)。
/// 颜色值是 "220 28% 10%" 这样的 HSL 三元组，和桌面版 CSS 变量一致。
struct UiThemePreset: Decodable, Identifiable {
    let id: String
    let name: String
    let tokens: [String: String]
}

private struct UiThemeFile: Decodable {
    let dark: [UiThemePreset]
    let light: [UiThemePreset]
}

enum UiThemes {
    static let all: (dark: [UiThemePreset], light: [UiThemePreset]) = {
        guard let url = Bundle.main.url(forResource: "ui-themes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(UiThemeFile.self, from: data) else { return ([], []) }
        return (file.dark, file.light)
    }()
}

/// 当前界面配色，字段名对应桌面版的 CSS 变量(--background、--card、--primary…)
struct AppTheme {
    var isDark: Bool
    var background: Color
    var foreground: Color
    var card: Color
    var secondary: Color
    var secondaryForeground: Color
    var muted: Color
    var mutedForeground: Color
    var border: Color
    var primary: Color
    var primaryForeground: Color
    var destructive: Color

    /// 默认值 = 桌面版默认深色主题 midnight
    static let fallback = AppTheme(tokens: [
        "background": "220 28% 10%", "foreground": "210 40% 95%", "card": "220 22% 12%",
        "secondary": "220 16% 16%", "secondaryForeground": "210 40% 90%", "muted": "220 16% 16%",
        "mutedForeground": "220 10% 70%", "border": "220 22% 18%", "primary": "200 100% 61%",
        "accent": "200 100% 61%", "primaryForeground": "220 40% 96%", "destructive": "0 70% 50%",
    ], isDark: true, accentOverride: nil)

    init(tokens t: [String: String], isDark: Bool, accentOverride: String?) {
        func c(_ k: String, _ d: String) -> Color { Color(hsl: t[k] ?? d) ?? .gray }
        self.isDark = isDark
        background = c("background", "220 28% 10%")
        foreground = c("foreground", "210 40% 95%")
        card = c("card", "220 22% 12%")
        secondary = c("secondary", "220 16% 16%")
        secondaryForeground = c("secondaryForeground", "210 40% 90%")
        muted = c("muted", "220 16% 16%")
        mutedForeground = c("mutedForeground", "220 10% 70%")
        border = c("border", "220 22% 18%")
        destructive = c("destructive", "0 70% 50%")
        if let accentOverride, let accent = Color(hsl: accentOverride) {
            primary = accent
            primaryForeground = HSL.parse(accentOverride).map { $0.luminance > 0.55 ? Color(white: 0.08) : .white } ?? .white
        } else {
            primary = c("accent", t["primary"] ?? "200 100% 61%")
            primaryForeground = c("primaryForeground", "0 0% 100%")
        }
    }

    /// 按同步过来的桌面版设置算出当前配色：theme(light/dark/system)、darkUiThemeId/lightUiThemeId、accentMode/customAccent
    static func resolve(settings: JSONObject?, systemDark: Bool) -> AppTheme {
        let mode = settings?["theme"]?.stringValue ?? "system"
        let dark = mode == "dark" || (mode != "light" && systemDark)
        let list = dark ? UiThemes.all.dark : UiThemes.all.light
        let wanted = settings?[dark ? "darkUiThemeId" : "lightUiThemeId"]?.stringValue ?? (dark ? "midnight" : "snow")
        guard let preset = list.first(where: { $0.id == wanted }) ?? list.first(where: { $0.id == (dark ? "midnight" : "snow") }) else {
            return .fallback
        }
        let custom = settings?["accentMode"]?.stringValue == "custom" ? (settings?["customAccent"]?.stringValue ?? "221.2 83.2% 53.3%") : nil
        return AppTheme(tokens: preset.tokens, isDark: dark, accentOverride: custom)
    }

    /// 设置里 theme 是 light/dark 时强制对应外观，system 时跟随系统
    static func forcedScheme(settings: JSONObject?) -> ColorScheme? {
        switch settings?["theme"]?.stringValue {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }
}

extension EnvironmentValues {
    @Entry var ui: AppTheme = .fallback
}

struct HSL {
    var h, s, l: Double
    static func parse(_ text: String) -> HSL? {
        let parts = text.replacingOccurrences(of: "%", with: "").split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
        guard parts.count >= 3 else { return nil }
        return HSL(h: parts[0], s: parts[1] / 100, l: parts[2] / 100)
    }
    var rgb: (Double, Double, Double) {
        let c = (1 - abs(2 * l - 1)) * s
        let hp = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
        let (r1, g1, b1): (Double, Double, Double)
        switch hp {
        case ..<1: (r1, g1, b1) = (c, x, 0)
        case ..<2: (r1, g1, b1) = (x, c, 0)
        case ..<3: (r1, g1, b1) = (0, c, x)
        case ..<4: (r1, g1, b1) = (0, x, c)
        case ..<5: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        let m = l - c / 2
        return (r1 + m, g1 + m, b1 + m)
    }
    var luminance: Double { let (r, g, b) = rgb; return 0.2126 * r + 0.7152 * g + 0.0722 * b }
}

extension Color {
    init?(hsl text: String) {
        guard let hsl = HSL.parse(text) else { return nil }
        let (r, g, b) = hsl.rgb
        self.init(.sRGB, red: r, green: g, blue: b)
    }
    init(hex: String) {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let v = UInt64(s, radix: 16) ?? 0x475569
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

// MARK: - 桌面版的通用样式

/// .soft-card：card 底色 + 1px border/80% + 很淡的阴影，圆角 12(rounded-xl)
struct SoftCard: ViewModifier {
    @Environment(\.ui) private var ui
    var radius: CGFloat = 12
    func body(content: Content) -> some View {
        content
            .background(ui.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(ui.border.opacity(0.8), lineWidth: 1))
            .shadow(color: ui.foreground.opacity(0.06), radius: 6, y: 4)
    }
}

extension View {
    func softCard(radius: CGFloat = 12) -> some View { modifier(SoftCard(radius: radius)) }
}

/// 按下时轻微缩放/变暗，代替桌面版的 hover
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// 40×40 的图标按钮(桌面版页头的视图切换、筛选等)
struct HeaderIconButton: View {
    @Environment(\.ui) private var ui
    let systemImage: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Lucide(systemImage, size: 16)
                .foregroundStyle(ui.foreground)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

/// 桌面版主色按钮：rounded-md bg-primary h-10 px-3，左侧 Plus 14px
struct PrimaryButton: View {
    @Environment(\.ui) private var ui
    let title: String
    var systemImage: String? = "plus"
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage { Lucide(systemImage, size: 14) }
                Text(title).font(.ui(14, .medium))
            }
            .foregroundStyle(ui.primaryForeground)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(ui.primary, in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }
}

/// 桌面版次要按钮：bg-foreground/5 + border/40，比如页头的「连接」
struct SubtleButton: View {
    @Environment(\.ui) private var ui
    let title: String
    var systemImage: String?
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Lucide(systemImage, size: 14) }
                Text(title).font(.ui(14, .medium))
            }
            .foregroundStyle(ui.foreground)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(ui.foreground.opacity(0.05), in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8.4, style: .continuous).stroke(ui.border.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
    }
}

/// 桌面版搜索框：h-10 bg-secondary border-border/60，左边 14px 放大镜
struct VaultSearchField: View {
    @Environment(\.ui) private var ui
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}
    var body: some View {
        HStack(spacing: 8) {
            Lucide("search", size: 14).foregroundStyle(ui.mutedForeground)
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(ui.mutedForeground))
                .font(.ui(14))
                .foregroundStyle(ui.foreground)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Lucide("circle-x", size: 16).foregroundStyle(ui.mutedForeground)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(ui.secondary, in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8.4, style: .continuous).stroke(ui.border.opacity(0.6), lineWidth: 1))
    }
}

/// 分区标题：text-sm font-semibold text-muted-foreground，可带 14px 图标
struct SectionTitle: View {
    @Environment(\.ui) private var ui
    let title: String
    var systemImage: String?
    var body: some View {
        HStack(spacing: 6) {
            if let systemImage { Lucide(systemImage, size: 14) }
            Text(title).font(.ui(14, .semibold))
        }
        .foregroundStyle(ui.mutedForeground)
    }
}

/// 桌面版表单/列表页面统一的背景和配色
struct ThemedForm: ViewModifier {
    @Environment(\.ui) private var ui
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(ui.background)
    }
}

extension View {
    func themedForm() -> some View { modifier(ThemedForm()) }
}
