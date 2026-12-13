import SwiftUI

/// 桌面版用的 lucide 图标(资源由 tools/make-assets.py 从 lucide-static 生成，版本同桌面版)。
/// 24 网格、2px 描边，按显示尺寸缩放，和 lucide-react 的 size 属性一样。
struct Lucide: View {
    let name: String
    var size: CGFloat = 16
    init(_ name: String, size: CGFloat = 16) {
        self.name = name
        self.size = size
    }
    var body: some View {
        Image("lucide-\(name)")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

/// 桌面版字体：界面 Mona Sans(中文回落到苹方)，等宽 JetBrains Mono
extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let face: String = switch weight {
        case .bold, .heavy, .black: "MonaSans-Bold"
        case .semibold: "MonaSans-SemiBold"
        case .medium: "MonaSans-Medium"
        default: "MonaSans-Regular"
        }
        return .custom(face, fixedSize: size)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let face: String = switch weight {
        case .bold, .heavy, .black: "JetBrainsMono-Bold"
        case .semibold: "JetBrainsMono-SemiBold"
        case .medium: "JetBrainsMono-Medium"
        default: "JetBrainsMono-Regular"
        }
        return .custom(face, fixedSize: size)
    }
}
