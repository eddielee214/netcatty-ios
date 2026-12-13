import SwiftUI
import UserNotifications

@main
struct NetcattyApp: App {
    @State private var vault: VaultStore
    @State private var prompter: Prompter
    @State private var sync: SyncManager
    @State private var sessions: SessionManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }

    init() {
        let vault = VaultStore()
        let prompter = Prompter()
        _vault = State(initialValue: vault)
        _prompter = State(initialValue: prompter)
        _sync = State(initialValue: SyncManager(vault: vault))
        let sessions = SessionManager(connector: SSHConnector(vault: vault, prompter: prompter))
        _sessions = State(initialValue: sessions)
        UNUserNotificationCenter.current().delegate = NotificationRouter.shared
        NotificationRouter.shared.onOpenSession = { [weak sessions] id in sessions?.focus(id) }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(vault)
                .environment(prompter)
                .environment(sync)
                .environment(sessions)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                // 有连着的会话就在后台保持运行(静音音频)，Claude 回复完成才能通知；
                // 关掉这个选项时只能多撑约 30 秒(iOS 上限)
                if sessions.sessions.contains(where: { $0.state == .connected }) {
                    BackgroundKeeper.shared.start()
                }
                if backgroundTask == .invalid {
                    backgroundTask = UIApplication.shared.beginBackgroundTask { endBackgroundTask() }
                }
                return
            }
            guard phase == .active else { return }
            BackgroundKeeper.shared.stop()
            endBackgroundTask()
            sessions.reconnectDropped()
            if sync.isConfigured { Task { await sync.sync() } }
        }
    }
}
