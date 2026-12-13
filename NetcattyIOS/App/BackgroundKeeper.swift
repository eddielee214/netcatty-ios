import AVFoundation
import UIKit

/// 后台保持连接：iOS 普通 App 进后台约 30 秒就被挂起，SSH 断开、Claude 回复完成也没法通知。
/// 有连着的会话时在后台循环播放静音(和其它音频混音，不打断音乐)，让 App 继续运行。
@MainActor
final class BackgroundKeeper {
    static let shared = BackgroundKeeper()

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "backgroundKeepAlive") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "backgroundKeepAlive") }
    }

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var wanted = false

    private init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            // 来电等打断结束后重新开始
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            MainActor.assumeIsolated {
                let keeper = BackgroundKeeper.shared
                if keeper.wanted { keeper.stopEngine(); keeper.startEngine() }
            }
        }
    }

    var isRunning: Bool { engine?.isRunning == true }

    func start() {
        guard Self.enabled else { return }
        wanted = true
        guard !isRunning else { return }
        startEngine()
    }

    func stop() {
        wanted = false
        stopEngine()
    }

    private func startEngine() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
            buffer.frameLength = 44100 // 1 秒静音，循环
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            self.engine = engine
            self.player = player
        } catch {
            stopEngine()
        }
    }

    private func stopEngine() {
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
