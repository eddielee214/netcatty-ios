import Foundation
import Observation

/// 连接过程中需要用户回答的问题(主机指纹、密码)，由根视图弹窗显示。
@MainActor @Observable
final class Prompter {
    struct PasswordPrompt: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let respond: (String?) -> Void
    }

    var hostKey: HostKeyChecker.Prompt? {
        didSet {
            #if DEBUG
            if autoTrustHostKeys, let p = hostKey { p.respond(.trustOnce); hostKey = nil }
            #endif
        }
    }
    var autoTrustHostKeys = false
    var password: PasswordPrompt?

    func askPassword(title: String, message: String) async -> String? {
        await withCheckedContinuation { cont in
            password = PasswordPrompt(title: title, message: message) { cont.resume(returning: $0) }
        }
    }
}
