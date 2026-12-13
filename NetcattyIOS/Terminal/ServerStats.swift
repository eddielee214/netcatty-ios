import Citadel
import Foundation
import NIOCore
import Observation

/// 终端顶部信息栏的服务器状态，照桌面版 useServerStats：连上 2 秒后开始，每 5 秒一次 exec 采样。
/// CPU 和网速按两次采样的差值算。只支持 Linux，其他系统不显示。
@MainActor @Observable
final class ServerStats {
    var cores: Int?
    var cpuPercent: Int?
    var memUsedMB: Double?
    var memTotalMB: Double?
    var diskUsedKB: Double?
    var diskTotalKB: Double?
    var diskPercent: Int?
    var rxPerSec: Double?
    var txPerSec: Double?
    var latencyMs: Int?
    var unsupported = false

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lastCPU: (total: Double, idle: Double)?
    @ObservationIgnored private var lastNet: (rx: Double, tx: Double, at: Date)?

    var hasData: Bool { memTotalMB != nil || cpuPercent != nil }

    private static let command = #"""
    printf 'NC|'; if [ "$(uname -s 2>/dev/null)" != "Linux" ]; then echo "UNSUPPORTED"; exit 0; fi; \
    cores=$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1); \
    cpu=$(awk '/^cpu /{t=0;for(i=2;i<=NF;i++)t+=$i;printf "%.0f %.0f",t,$5}' /proc/stat 2>/dev/null); \
    mem=$(awk '/^MemTotal:/{t=$2} /^MemFree:/{f=$2} /^Buffers:/{b=$2} /^Cached:/{c=$2} /^SReclaimable:/{s=$2} END{printf "%.0f %.0f %.0f %.0f",t/1024,f/1024,b/1024,(c+s)/1024}' /proc/meminfo 2>/dev/null); \
    net=$(awk 'NR>2{gsub(/^[ \t]+/,"");split($0,a,":");i=a[1];if(i!="lo"&&i!~/^veth/&&i!~/^docker/&&i!~/^br-/){split(a[2],b);rx+=b[1];tx+=b[9]}}END{printf "%.0f %.0f",rx,tx}' /proc/net/dev 2>/dev/null); \
    disk=$(LC_ALL=C df -kP / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5);printf "%.0f %.0f %s",$3,$2,$5}'); \
    echo "CORES:$cores|CPU:$cpu|MEM:$mem|NET:$net|DISK:$disk"
    """#

    func start(client: SSHClient) {
        stop()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            while !Task.isCancelled {
                guard let self else { return }
                await self.sample(client)
                if self.unsupported { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        lastCPU = nil
        lastNet = nil
    }

    private func sample(_ client: SSHClient) async {
        // 延迟：一次最小的 exec 往返
        let t0 = Date()
        if (try? await client.executeCommand("true", maxResponseSize: 1024)) != nil {
            latencyMs = Int(Date().timeIntervalSince(t0) * 1000)
        }
        guard let buf = try? await client.executeCommand(Self.command, maxResponseSize: 64 * 1024) else { return }
        let text = String(buffer: buf)
        guard let start = text.range(of: "NC|") else { return }
        let body = text[start.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("UNSUPPORTED") { unsupported = true; return }
        var fields: [String: [Double]] = [:]
        for part in body.split(separator: "|") {
            guard let colon = part.firstIndex(of: ":") else { continue }
            fields[String(part[..<colon])] = part[part.index(after: colon)...].split(separator: " ").compactMap { Double($0) }
        }
        if let c = fields["CORES"]?.first { cores = Int(c) }
        if let cpu = fields["CPU"], cpu.count == 2 {
            if let last = lastCPU, cpu[0] > last.total {
                let dt = cpu[0] - last.total, di = cpu[1] - last.idle
                cpuPercent = max(0, min(100, Int(((1 - di / dt) * 100).rounded())))
            }
            lastCPU = (cpu[0], cpu[1])
        }
        if let m = fields["MEM"], m.count == 4, m[0] > 0 {
            memTotalMB = m[0]
            memUsedMB = max(0, m[0] - m[1] - m[2] - m[3])
        }
        if let n = fields["NET"], n.count == 2 {
            let now = Date()
            if let last = lastNet {
                let dt = now.timeIntervalSince(last.at)
                if dt > 0 {
                    rxPerSec = max(0, (n[0] - last.rx) / dt)
                    txPerSec = max(0, (n[1] - last.tx) / dt)
                }
            } else {
                rxPerSec = 0; txPerSec = 0
            }
            lastNet = (n[0], n[1], now)
        }
        if let d = fields["DISK"], d.count >= 2, d[1] > 0 {
            diskUsedKB = d[0]
            diskTotalKB = d[1]
            diskPercent = d.count >= 3 ? Int(d[2]) : Int((d[0] / d[1] * 100).rounded())
        }
    }

    /// 桌面版 terminalHelpers formatNetSpeed：B/s → K/s → M/s → G/s，一位小数
    static func speed(_ v: Double?) -> String {
        guard let v else { return "--" }
        if v < 1024 { return "\(Int(v))B/s" }
        if v < 1024 * 1024 { return String(format: "%.1fK/s", v / 1024) }
        if v < 1024 * 1024 * 1024 { return String(format: "%.1fM/s", v / 1024 / 1024) }
        return String(format: "%.1fG/s", v / 1024 / 1024 / 1024)
    }
}
