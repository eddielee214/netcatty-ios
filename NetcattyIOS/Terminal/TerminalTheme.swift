import SwiftTerm
import UIKit

/// 桌面版的终端主题(Resources/terminal-themes.json 由 tools/sync-core/build.sh 从桌面版源码导出)。
struct TerminalTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let isDark: Bool
    let colors: [String: String]

    static let defaultID = "netcatty-dark"

    static let builtins: [TerminalTheme] = {
        guard let url = Bundle.main.url(forResource: "terminal-themes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = (try? JSONValue.from(data: data))?.arrayValue else { return [] }
        return list.compactMap(parse)
    }()

    static func parse(_ v: JSONValue) -> TerminalTheme? {
        guard let id = v["id"]?.stringValue, let colors = v["colors"]?.objectValue else { return nil }
        return TerminalTheme(id: id, name: v["name"]?.stringValue ?? id, isDark: v["type"]?.stringValue != "light",
                             colors: colors.compactMapValues(\.stringValue))
    }

    /// iOS 上选的主题；没选就跟随桌面版同步过来的设置
    static var iosOverride: String? {
        get { UserDefaults.standard.string(forKey: "terminalThemeOverride") }
        set { UserDefaults.standard.set(newValue, forKey: "terminalThemeOverride") }
    }

    static func desktopThemeID(settings: JSONObject?) -> String {
        guard let s = settings else { return defaultID }
        if s["followAppTerminalTheme"]?.boolValue == true, let dark = s["terminalThemeDark"]?.stringValue { return dark }
        return s["terminalTheme"]?.stringValue ?? defaultID
    }

    /// 当前该用的主题(含桌面版自定义主题)
    static func current(settings: JSONObject?) -> TerminalTheme {
        let id = iosOverride ?? desktopThemeID(settings: settings)
        let custom = settings?["customTerminalThemes"]?.arrayValue?.compactMap { v -> TerminalTheme? in
            guard let id = v["id"]?.stringValue, let colors = v["colors"]?.objectValue else { return nil }
            return TerminalTheme(id: id, name: v["name"]?.stringValue ?? id, isDark: true, colors: colors.compactMapValues(\.stringValue))
        } ?? []
        return (custom + builtins).first { $0.id == id }
            ?? builtins.first { $0.id == defaultID }
            ?? TerminalTheme(id: defaultID, name: "Netcatty Dark", isDark: true, colors: [:])
    }

    func uiColor(_ key: String, _ fallback: UIColor) -> UIColor {
        colors[key].flatMap(UIColor.init(hex:)) ?? fallback
    }

    var background: UIColor { uiColor("background", UIColor(red: 0.05, green: 0.07, blue: 0.09, alpha: 1)) }
    var foreground: UIColor { uiColor("foreground", UIColor(white: 0.85, alpha: 1)) }

    var ansi: [SwiftTerm.Color] {
        let keys = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white",
                    "brightBlack", "brightRed", "brightGreen", "brightYellow", "brightBlue", "brightMagenta", "brightCyan", "brightWhite"]
        return keys.map { key in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            uiColor(key, .gray).getRed(&r, green: &g, blue: &b, alpha: &a)
            return SwiftTerm.Color(red: UInt16(r * 65535), green: UInt16(g * 65535), blue: UInt16(b * 65535))
        }
    }
}

extension UIColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let hasAlpha = s.count == 8
        let r = CGFloat((v >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = CGFloat((v >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = CGFloat((v >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? CGFloat(v & 0xFF) / 255 : 1
        self.init(red: r, green: g, blue: b, alpha: a)
    }
}
