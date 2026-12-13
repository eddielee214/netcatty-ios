import Foundation
import UIKit
import UserNotifications

/// 识别终端里跑的编程 Agent(目前是 Claude Code)，规则照桌面版 domain/codingCliTitleParse.ts、codingCliProviderMatch.ts：
/// - 敲 `claude` 命令启动，或终端标题里带 Claude 标记 → 标签图标换成 Claude
/// - 标题变回 shell 样式(`bash`、`user@host: ~`)→ 换回系统图标
enum CodingCli {
    enum Phase { case idle, busy, waiting }

    /// 命令行第一个词(去掉 VAR=x 前缀和路径)是不是 claude
    static func provider(fromCommand line: String) -> String? {
        var words = line.split(separator: " ").map(String.init)
        while let first = words.first, first.contains("="), !first.hasPrefix("=") { words.removeFirst() }
        if words.first == "sudo" || words.first == "exec" || words.first == "npx" { words.removeFirst() }
        guard let cmd = words.first else { return nil }
        let base = cmd.split(separator: "/").last.map(String.init) ?? cmd
        return base == "claude" ? "claude" : nil
    }

    static func includesPhrase(_ title: String, _ phrase: String) -> Bool {
        let t = " " + title.lowercased() + " "
        guard let r = t.range(of: phrase) else { return false }
        let before = t[t.index(before: r.lowerBound)], after = t[r.upperBound]
        return !(before.isLetter || before.isNumber) && !(after.isLetter || after.isNumber)
    }

    static func provider(fromTitle title: String) -> String? {
        let raw = title.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        if includesPhrase(raw, "claude code") || raw.contains("✳") || includesPhrase(raw, "claude") { return "claude" }
        // Claude Code 工作时标题在 ⠂ / ⠐ 两帧之间切换(Codex 等用的是 ⠋⠙⠹… 那一套)
        if let first = raw.unicodeScalars.first, first == "\u{2802}" || first == "\u{2810}" { return "claude" }
        return nil
    }

    /// shouldClearCodingCliProviderForTitle：标题看起来又是 shell 了
    static func shouldClear(title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return true }
        if provider(fromTitle: t) != nil { return false }
        let shell = #"^(?:bash|zsh|fish|pwsh|powershell|sh|nu|xonsh|cmd)(?:\s|$|[(@])"#
        let path = #"^(?:(?:[^@\s:]+@)?[^:\s]+:[ \t]*)?(?:~(?:/|$)|/|[A-Za-z]:[\\/])"#
        return t.range(of: shell, options: [.regularExpression, .caseInsensitive]) != nil
            || t.range(of: path, options: .regularExpression) != nil
    }

    /// 标题开头的转圈字符(盲文点阵、✳✶✻✽✢· 等)
    static func hasSpinner(_ title: String) -> Bool {
        guard let first = title.trimmingCharacters(in: .whitespaces).unicodeScalars.first else { return false }
        return (0x2800...0x28FF).contains(first.value) || "✳✴✶✻✽✢❋◆◇·".unicodeScalars.contains(first)
    }

    static func isWaiting(_ title: String) -> Bool {
        let t = title.lowercased()
        return ["waiting", "permission", "approval", "confirm", "input required", "action required"].contains { includesPhrase(t, $0) }
            || t.contains("[!]")
    }

    /// 去掉开头的转圈字符，剩下的是 Claude 给对话起的标题
    static func topic(_ title: String) -> String {
        var s = Substring(title.trimmingCharacters(in: .whitespaces))
        while let c = s.unicodeScalars.first, (0x2800...0x28FF).contains(c.value) || "✳✴✶✻✽✢❋◆◇·•… ".unicodeScalars.contains(c) {
            s = s.dropFirst()
        }
        return String(s)
    }
}

/// 系统通知：程序发出的 OSC 9 / 777 通知，以及 Claude 回复完成
@MainActor
enum TerminalNotifier {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "terminalNotifications") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "terminalNotifications") }
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func post(title: String, body: String, sessionID: UUID) {
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["sessionID": sessionID.uuidString]
        content.threadIdentifier = sessionID.uuidString
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// App 在前台也弹横幅；点通知切到对应的终端
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()
    var onOpenSession: ((UUID) -> Void)?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let s = response.notification.request.content.userInfo["sessionID"] as? String, let id = UUID(uuidString: s) else { return }
        await MainActor.run { onOpenSession?(id) }
    }
}
