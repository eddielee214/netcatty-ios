import Foundation
import SwiftUI
import Observation

@MainActor @Observable
final class SessionManager {
    private(set) var sessions: [TerminalSession] = []
    var activeID: UUID?
    /// 终端页正在显示(不是 Vaults 页)
    var terminalShown = false
    /// 点通知时要求切到终端页
    var showTerminalRequest = 0
    let connector: SSHConnector

    init(connector: SSHConnector) { self.connector = connector }

    var active: TerminalSession? { sessions.first { $0.id == activeID } ?? sessions.last }

    @discardableResult
    func open(_ host: Host) -> TerminalSession {
        let s = TerminalSession(host: host, connector: connector)
        s.isVisibleToUser = { [weak self, weak s] in
            guard let self, let s else { return false }
            return self.terminalShown && self.activeID == s.id
        }
        sessions.append(s)
        activeID = s.id
        s.connect()
        return s
    }

    /// 关闭：先收键盘，标签淡出、页面交叉淡入，断开放到动画开始之后，避免卡顿
    func close(_ session: TerminalSession) {
        _ = session.terminal.resignFirstResponder()
        withAnimation(.snappy(duration: 0.28)) {
            sessions.removeAll { $0.id == session.id }
            if activeID == session.id { activeID = sessions.last?.id }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { session.disconnect() }
    }

    /// 点通知：切到那个会话
    /// 同步或设置改了 terminalSettings / 主机后，让每个会话的补全重新按桌面版规则解析
    func refreshAutocompleteSettings() {
        for s in sessions { s.refreshAutocomplete() }
    }

    func focus(_ id: UUID) {
        guard sessions.contains(where: { $0.id == id }) else { return }
        activeID = id
        showTerminalRequest += 1
    }

    /// 回到前台：被动断开的会话自动重连
    func reconnectDropped() {
        for s in sessions where s.droppedUnexpectedly {
            s.terminal.feed(text: "\r\n\u{1b}[2m正在重新连接…\u{1b}[0m\r\n")
            s.connect()
        }
    }
}
