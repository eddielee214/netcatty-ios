import SwiftUI

/// 照桌面版 components/ui/toast.tsx：全局 toast.success/error/warning/info，
/// 卡片 p-3 rounded-lg border shadow-lg bg-card，左侧彩色图标、右侧关闭。
/// 桌面版放右下角；手机放底部居中(避开 Home 指示条)。
@MainActor @Observable
final class ToastCenter {
    static let shared = ToastCenter()

    enum Kind { case success, error, warning, info }
    struct Item: Identifiable, Equatable {
        let id = UUID()
        let kind: Kind
        let message: String
    }

    private(set) var items: [Item] = []

    // 时长和桌面版一致：成功/提示 3 秒、警告 4 秒、错误 5 秒
    func success(_ m: String) { show(.success, m, 3) }
    func error(_ m: String) { show(.error, m, 5) }
    func warning(_ m: String) { show(.warning, m, 4) }
    func info(_ m: String) { show(.info, m, 3) }

    private func show(_ kind: Kind, _ message: String, _ seconds: Double) {
        let item = Item(kind: kind, message: message)
        withAnimation(.easeOut(duration: 0.2)) { items.append(item) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            self.dismiss(item.id)
        }
    }

    func dismiss(_ id: UUID) {
        withAnimation(.easeOut(duration: 0.2)) { items.removeAll { $0.id == id } }
    }
}

/// 全局简写，和桌面版 `toast.success(...)` 写法一样
@MainActor var toast: ToastCenter { ToastCenter.shared }

private struct ToastOverlay: View {
    @Environment(\.ui) private var ui
    let center = ToastCenter.shared

    var body: some View {
        VStack(spacing: 8) {
            ForEach(center.items) { item in
                HStack(alignment: .top, spacing: 12) {
                    icon(item.kind).padding(.top, 2)
                    Text(item.message).font(.ui(14)).foregroundStyle(ui.mutedForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { center.dismiss(item.id) } label: {
                        Lucide("x", size: 14).foregroundStyle(ui.mutedForeground).padding(4)
                    }
                }
                .padding(12)
                .background(ui.card, in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8.4, style: .continuous).stroke(border(item.kind), lineWidth: 1))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: 384)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func icon(_ k: ToastCenter.Kind) -> some View {
        switch k {
        case .success: Lucide("circle-check", size: 16).foregroundStyle(Color(hex: "#10B981"))
        case .error: Lucide("circle-alert", size: 16).foregroundStyle(Color(hex: "#EF4444"))
        case .warning: Lucide("triangle-alert", size: 16).foregroundStyle(Color(hex: "#EAB308"))
        case .info: Lucide("info", size: 16).foregroundStyle(Color(hex: "#3B82F6"))
        }
    }

    private func border(_ k: ToastCenter.Kind) -> Color {
        switch k {
        case .success: Color(hex: "#059669")
        case .error: Color(hex: "#DC2626")
        case .warning: Color(hex: "#CA8A04")
        case .info: Color(hex: "#2563EB")
        }
    }
}

extension View {
    /// 挂在根视图上一次即可
    func toastHost() -> some View {
        overlay(alignment: .bottom) { ToastOverlay() }
    }
}

// MARK: - 对话框里的控件(桌面版 ui/input、ui/button)

/// ui/input：h-10 rounded-md border bg-background px-3 text-sm
struct DialogTextField: View {
    @Environment(\.ui) private var ui
    let placeholder: String
    @Binding var text: String
    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(ui.mutedForeground))
            .font(.ui(14)).foregroundStyle(ui.foreground)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(.horizontal, 12).frame(height: 40)
            .background(ui.background, in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8.4, style: .continuous).stroke(ui.border, lineWidth: 1))
    }
}

/// ui/button 的 default / ghost / destructive，h-10 px-4
struct DialogButton: View {
    @Environment(\.ui) private var ui
    @Environment(\.isEnabled) private var enabled
    enum Style { case primary, ghost, destructive }
    let title: String
    var style: Style = .primary
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.ui(14, .medium))
                .foregroundStyle(style == .primary ? ui.primaryForeground : style == .destructive ? .white : ui.foreground)
                .padding(.horizontal, 16).frame(height: 40)
                .background(style == .primary ? ui.primary : style == .destructive ? ui.destructive : .clear,
                            in: RoundedRectangle(cornerRadius: 8.4, style: .continuous))
                .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(PressableStyle())
    }
}
