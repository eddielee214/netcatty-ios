import SwiftUI

/// 主机图标，照桌面版 components/DistroAvatar.tsx：
/// 品牌色圆角方块 + 白色发行版 logo；自定义图标(iconMode=custom)用对应符号；识别不出发行版时用主色 + Server 图标。
enum Distro {
    static let colors: [String: String] = [
        "ubuntu": "#E95420", "debian": "#A81D33", "centos": "#9C27B0", "rocky": "#0B9B69", "fedora": "#3C6EB4",
        "arch": "#1793D1", "alpine": "#0D597F", "amazon": "#FF9900", "opensuse": "#73BA25", "redhat": "#EE0000",
        "oracle": "#C74634", "kali": "#0F6DB3", "almalinux": "#173B66", "alinux": "#FF6A00", "openeuler": "#002FA7",
        "macos": "#333333", "freebsd": "#AB2B28", "windows": "#0078D4", "linux": "#333333",
        "cisco": "#1BA0D7", "juniper": "#0A6EB4", "huawei": "#CF0A2C", "h3c": "#FFFFFF", "hpe": "#01A982",
        "mikrotik": "#293239", "fortinet": "#EE3124", "paloalto": "#FA582D", "zyxel": "#00497A",
    ]
    static let networkVendors: Set<String> = ["cisco", "juniper", "huawei", "h3c", "hpe", "mikrotik", "fortinet", "paloalto", "zyxel", "ruijie"]

    /// domain/host.ts normalizeDistroId
    static func normalize(_ value: String?) -> String {
        let v = (value ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { return "" }
        if v == "darwin" || v.contains("darwin kernel") || v.contains("macos") || v.contains("mac os") { return "macos" }
        if v == "windows" || v == "win32" || v.hasPrefix("openssh_for_windows") { return "windows" }
        let table: [(String, [String])] = [
            ("freebsd", ["freebsd"]), ("ubuntu", ["ubuntu"]), ("debian", ["debian"]), ("centos", ["centos"]),
            ("rocky", ["rocky"]), ("fedora", ["fedora"]), ("arch", ["arch", "manjaro"]), ("alpine", ["alpine"]),
            ("amazon", ["amzn", "amazon", "aws"]), ("opensuse", ["opensuse", "suse", "sles"]),
            ("redhat", ["red hat", "redhat", "rhel"]), ("almalinux", ["almalinux"]), ("oracle", ["oracle"]),
            ("kali", ["kali"]), ("openeuler", ["openeuler", "open euler"]), ("alinux", ["alinux", "aliyun", "alibaba cloud"]),
        ]
        for (id, keys) in table where keys.contains(where: { v.contains($0) }) { return id }
        if networkVendors.contains(v) { return v }
        if v.contains("linux") { return "linux" }
        return ""
    }

    /// domain/host.ts getEffectiveHostDistro
    static func effective(_ host: Host) -> String {
        let detected = normalize(host.raw["distro"]?.stringValue)
        let manual = normalize(host.raw["manualDistro"]?.stringValue)
        if host.raw["distroMode"]?.stringValue == "manual" { return manual.isEmpty ? detected : manual }
        return detected
    }

    /// 从 `cat /etc/os-release || uname -a` 的输出识别发行版(桌面版 terminalDistroDetection.ts)
    static func detect(fromOSRelease text: String) -> String {
        for line in text.split(separator: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("ID=") {
                let id = normalize(l.dropFirst(3).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")))
                return id.isEmpty ? "linux" : id
            }
        }
        return normalize(text)
    }
}

/// 桌面版 domain/hostIcon.ts
enum HostIconSet {
    static let colors: [String: String] = [
        "blue": "#2563EB", "green": "#16A34A", "red": "#DC2626", "amber": "#B45309", "purple": "#9333EA",
        "cyan": "#0891B2", "orange": "#EA580C", "slate": "#475569", "violet": "#7C3AED", "pink": "#DB2777",
        "rose": "#E11D48", "lime": "#65A30D", "teal": "#0D9488", "sky": "#0284C7", "indigo": "#4F46E5", "zinc": "#52525B",
    ]
    static let defaultColors: [String: String] = [
        "server": "blue", "terminal": "slate", "database": "cyan", "cloud": "sky", "router": "orange", "shield": "green",
        "code": "violet", "box": "amber", "globe": "teal", "cpu": "indigo", "hard-drive": "zinc", "network": "lime",
        "wifi": "purple", "lock": "rose", "key": "amber", "monitor": "sky", "container": "teal", "activity": "red",
        "zap": "orange", "server-cog": "slate",
    ]

    static func isCustomHex(_ s: String?) -> Bool {
        guard let s, s.count == 7, s.hasPrefix("#") else { return false }
        return UInt64(s.dropFirst(), radix: 16) != nil
    }

    /// resolveHostIconColorAppearance
    static func manualColor(_ host: Host) -> String? {
        let mode = host.raw["iconColorMode"]?.stringValue
        let colorId = host.raw["iconColor"]?.stringValue
        let custom = host.raw["iconColorCustom"]?.stringValue
        let manual = mode == "manual" || (mode != "auto" && ((colorId.map { colors[$0] != nil } ?? false) || isCustomHex(custom)))
        guard manual else { return nil }
        if isCustomHex(custom) { return custom }
        return colors[colorId ?? ""] ?? colors["blue"]
    }

    /// resolveHostIconAppearance → (SF Symbol, 颜色)
    static func custom(_ host: Host) -> (symbol: String, hex: String)? {
        guard host.raw["iconMode"]?.stringValue == "custom", let id = host.raw["iconId"]?.stringValue, defaultColors[id] != nil else { return nil }
        return (id, manualColor(host) ?? colors[defaultColors[id] ?? "blue"]!)
    }
}

struct DistroAvatar: View {
    enum Size {
        case xs, sm, md, tree, log, lg
        var box: CGFloat { switch self { case .xs: 16; case .sm: 20; case .md: 32; case .tree: 24; case .log: 36; case .lg: 44 } }
        var radius: CGFloat { switch self { case .xs: 4; case .sm: 5; case .md: 8.4; case .tree: 6; case .log: 10; case .lg: 12 } }
        var glyph: CGFloat { switch self { case .xs: 10; case .sm: 12; case .md: 16; case .tree: 14; case .log: 20; case .lg: 20 } }
    }

    @Environment(\.ui) private var ui
    let host: Host
    var size: Size = .lg

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        Group {
            if host.proto == "serial" {
                Lucide("usb", size: size.glyph)
                    .foregroundStyle(ui.isDark ? Color(hex: "#020617") : .white)
                    .frame(width: size.box, height: size.box)
                    .background(Color(hex: ui.isDark ? "#FBBF24" : "#D97706"), in: shape)
            } else if let custom = HostIconSet.custom(host) {
                Lucide(custom.symbol, size: size.glyph)
                    .foregroundStyle(.white)
                    .frame(width: size.box, height: size.box)
                    .background(Color(hex: custom.hex), in: shape)
            } else if case let distro = Distro.effective(host), let brand = Distro.colors[distro] {
                let bg = HostIconSet.manualColor(host) ?? brand
                Image("distro-\(distro)")
                    .renderingMode(distro == "h3c" ? .original : .template)
                    .resizable().scaledToFit()
                    .foregroundStyle(.white)
                    .frame(width: distro == "h3c" ? size.box * 0.8 : size.glyph, height: distro == "h3c" ? size.box * 0.8 : size.glyph)
                    .frame(width: size.box, height: size.box)
                    .background(Color(hex: bg), in: shape)
            } else {
                Lucide("server", size: size.glyph)
                    .foregroundStyle(ui.primaryForeground)
                    .frame(width: size.box, height: size.box)
                    .background(ui.primary, in: shape)
            }
        }
        .clipShape(shape)
    }
}

/// 桌面版 AppLogo：主色圆角方块 + 白色猫脸
struct AppLogo: View {
    @Environment(\.ui) private var ui
    var size: CGFloat = 32
    var body: some View {
        Image("app-logo-cat").resizable().scaledToFit()
            .frame(width: size, height: size)
            .background(ui.primary, in: RoundedRectangle(cornerRadius: size * 192 / 1024, style: .continuous))
    }
}

/// 桌面版 AppWordmark(Mona Sans Black Italic 的轮廓)
struct AppWordmark: View {
    @Environment(\.ui) private var ui
    var height: CGFloat = 20
    var body: some View {
        Image("app-wordmark").renderingMode(.template).resizable().scaledToFit()
            .frame(height: height)
            .foregroundStyle(ui.foreground)
    }
}
