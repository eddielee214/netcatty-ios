import Citadel
import Foundation
import JavaScriptCore
import NIOCore
import SwiftTerm
import UIKit

/// 终端自动补全：直接运行桌面版的 useTerminalAutocomplete + 补全引擎(Resources/autocomplete-core.js，
/// 由 tools/autocomplete-core/build.sh 从桌面版源码打包)。这里只提供宿主能力：读 SwiftTerm 缓冲区、计时器、
/// 存储(历史记录和桌面版同一格式)、Fig 命令规范文件、SSH 列目录(命令和桌面版 sessionOps.listSessionDir 一致)。
@MainActor
final class AutocompleteCore {
    static let shared = AutocompleteCore()

    let context: JSContext?
    private var timers: [Int: DispatchWorkItem] = [:]
    private var sessions: [String: Weak] = [:]
    private let figBlob: Data?
    private var figIndex: [String: (names: [String], specs: [String: (Int, Int)])] = [:]
    private let storage = UserDefaults(suiteName: "netcatty.autocomplete") ?? .standard

    private final class Weak { weak var value: Autocomplete?; init(_ v: Autocomplete) { value = v } }

    private init() {
        figBlob = Bundle.main.url(forResource: "fig-specs", withExtension: "bin").flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }
        if let url = Bundle.main.url(forResource: "fig-specs-index", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] {
            for (os, v) in obj {
                let names = v["names"] as? [String] ?? []
                var specs: [String: (Int, Int)] = [:]
                for (k, loc) in v["specs"] as? [String: [Int]] ?? [:] where loc.count == 2 { specs[k] = (loc[0], loc[1]) }
                figIndex[os] = (names, specs)
            }
        }
        guard let url = Bundle.main.url(forResource: "autocomplete-core", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let ctx = JSContext() else { context = nil; return }
        context = ctx
        ctx.exceptionHandler = { _, exc in
            print("[autocomplete] JS 异常:", exc?.toString() ?? "?")
        }
        let host = JSValue(newObjectIn: ctx)!
        func fn(_ name: String, _ block: Any) { host.setObject(block, forKeyedSubscript: name as NSString) }

        fn("log", { (m: String) in
            print("[autocomplete]", m)
        } as @convention(block) (String) -> Void)
        fn("storageGet", { [weak self] (k: String) -> Any in self?.storage.string(forKey: k) ?? NSNull() } as @convention(block) (String) -> Any)
        fn("storageSet", { [weak self] (k: String, v: String) in self?.storage.set(v, forKey: k) } as @convention(block) (String, String) -> Void)
        fn("storageRemove", { [weak self] (k: String) in self?.storage.removeObject(forKey: k) } as @convention(block) (String) -> Void)
        fn("setTimer", { [weak self] (id: Int, ms: Double) in
            MainActor.assumeIsolated { self?.setTimer(id, ms) }
        } as @convention(block) (Int, Double) -> Void)
        fn("clearTimer", { [weak self] (id: Int) in
            MainActor.assumeIsolated { self?.timers.removeValue(forKey: id)?.cancel() }
        } as @convention(block) (Int) -> Void)
        fn("figList", { [weak self] (os: String) -> String in
            MainActor.assumeIsolated {
                let names = self?.figIndex[os]?.names ?? self?.figIndex["linux"]?.names ?? []
                return (try? String(data: JSONSerialization.data(withJSONObject: names), encoding: .utf8)) ?? "[]"
            }
        } as @convention(block) (String) -> String)
        fn("figLoad", { [weak self] (name: String, os: String) -> String in
            MainActor.assumeIsolated {
                guard let self, let blob = self.figBlob,
                      let loc = self.figIndex[os]?.specs[name] ?? self.figIndex["linux"]?.specs[name],
                      loc.0 + loc.1 <= blob.count else { return "" }
                return String(decoding: blob[loc.0 ..< loc.0 + loc.1], as: UTF8.self)
            }
        } as @convention(block) (String, String) -> String)
        fn("listDir", { [weak self] (sid: String, path: String, foldersOnly: Bool, prefix: String, limit: Int, reqId: Int) in
            MainActor.assumeIsolated { self?.listDir(sid: sid, path: path, foldersOnly: foldersOnly, prefix: prefix, limit: limit, reqId: reqId) }
        } as @convention(block) (String, String, Bool, String, Int, Int) -> Void)
        fn("term", { [weak self] (sid: String, op: String, a: JSValue, b: JSValue, c: JSValue) -> Any in
            MainActor.assumeIsolated { self?.sessions[sid]?.value?.termQuery(op, a.toInt32(), b.toInt32(), c.toDouble()) ?? NSNull() }
        } as @convention(block) (String, String, JSValue, JSValue, JSValue) -> Any)
        fn("state", { [weak self] (sid: String, json: String) in
            MainActor.assumeIsolated { self?.sessions[sid]?.value?.apply(stateJSON: json) }
        } as @convention(block) (String, String) -> Void)
        fn("write", { [weak self] (sid: String, text: String) in
            MainActor.assumeIsolated { self?.sessions[sid]?.value?.onAcceptText?(text) }
        } as @convention(block) (String, String) -> Void)
        fn("command", { [weak self] (sid: String, text: String) in
            MainActor.assumeIsolated { self?.sessions[sid]?.value?.onCommand?(text) }
        } as @convention(block) (String, String) -> Void)
        ctx.setObject(host, forKeyedSubscript: "__host" as NSString)
        ctx.evaluateScript(source)
    }

    private var api: JSValue? { context?.objectForKeyedSubscript("NetcattyAutocomplete") }

    @discardableResult
    func call(_ name: String, _ args: [Any]) -> JSValue? {
        api?.objectForKeyedSubscript(name)?.call(withArguments: args)
    }

    func register(_ ac: Autocomplete) { sessions[ac.sid] = Weak(ac) }
    func unregister(_ sid: String) { sessions[sid] = nil }

    private func setTimer(_ id: Int, _ ms: Double) {
        timers[id]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.timers.removeValue(forKey: id) != nil else { return }
                self.context?.objectForKeyedSubscript("__ncFireTimer")?.call(withArguments: [id])
            }
        }
        timers[id] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + ms / 1000, execute: item)
    }

    /// 和桌面版 electron/bridges/sshBridge/sessionOps.cjs listSessionDir 同一条命令：NUL 分隔输出名称和类型
    private func listDir(sid: String, path: String, foldersOnly: Bool, prefix: String, limit: Int, reqId: Int) {
        func resolve(_ obj: [String: Any]) {
            let json = (try? String(data: JSONSerialization.data(withJSONObject: obj), encoding: .utf8)) ?? "{\"success\":false,\"entries\":[]}"
            context?.objectForKeyedSubscript("__ncResolveDir")?.call(withArguments: [reqId, json])
        }
        guard let client = sessions[sid]?.value?.client, !path.isEmpty else {
            resolve(["success": false, "entries": [], "error": "Session not found"]); return
        }
        let cmd = Self.listDirCommand(path: path, foldersOnly: foldersOnly, prefix: prefix, limit: limit)
        let maxEntries = min(max(1, limit), 200)
        Task { @MainActor in
            let out: ByteBuffer? = try? await withThrowingTaskGroup(of: ByteBuffer?.self) { group in
                group.addTask { try await client.executeCommand(cmd, maxResponseSize: 1024 * 1024) }
                group.addTask { try await Task.sleep(for: .seconds(6)); return nil }
                let first = try await group.next() ?? nil
                group.cancelAll()
                return first
            }
            guard let out else { resolve(["success": false, "entries": [], "error": "timeout"]); return }
            let bytes = Array(out.readableBytesView)
            var entries: [[String: String]] = []
            var fieldStart = 0
            var pendingName: String?
            for i in bytes.indices where bytes[i] == 0 {
                let field = String(decoding: bytes[fieldStart..<i], as: UTF8.self)
                fieldStart = i + 1
                if let name = pendingName {
                    entries.append(["name": name, "type": field])
                    pendingName = nil
                    if entries.count >= maxEntries { break }
                } else {
                    pendingName = field
                }
            }
            resolve(["success": true, "entries": entries])
        }
    }

    static func listDirCommand(path dirPath: String, foldersOnly: Bool, prefix: String, limit: Int) -> String {
        let safePath = dirPath.replacingOccurrences(of: "'", with: "'\\''")
        var tildeSuffix = ""
        if dirPath.hasPrefix("~/") {
            for ch in dirPath.dropFirst(2) {
                if "\"\\$`".contains(ch) { tildeSuffix.append("\\") }
                tildeSuffix.append(ch)
            }
        }
        let safePrefix = prefix.lowercased().replacingOccurrences(of: "'", with: "'\\''")
        let maxEntries = min(max(1, limit), 200)
        let pathExpr = dirPath == "~" ? "\"$HOME\"" : dirPath.hasPrefix("~/") ? "\"$HOME/\(tildeSuffix)\"" : "'\(safePath)'"
        let needsCwdResolve = !dirPath.hasPrefix("/") && dirPath != "~" && !dirPath.hasPrefix("~/")
        let cwdResolve = needsCwdResolve
            ? "_sc_p=$(ps --ppid $PPID -o pid= -o comm= 2>/dev/null | awk -v self=$$ '$1!=self && $2~/^(ba|z|fi|k|da)?sh$/{pid=$1}END{print pid}'); [ -z \"$_sc_p\" ] && _sc_p=$(ps -e -o pid= -o ppid= -o comm= 2>/dev/null | awk -v pp=$PPID -v self=$$ '$1!=self && $2==pp && $3~/^(ba|z|fi|k|da)?sh$/{pid=$1}END{print pid}'); [ -n \"$_sc_p\" ] && { _sc_d=$(readlink /proc/$_sc_p/cwd 2>/dev/null); [ -n \"$_sc_d\" ] && cd \"$_sc_d\" 2>/dev/null; }; "
            : ""
        return cwdResolve + """
        find \(pathExpr) -mindepth 1 -maxdepth 1 -exec sh -c '
                  prefix="$1"
                  folders_only="$2"
                  limit="$3"
                  shift 3
                  count=0
                  for path do
                    name=${path##*/}
                    lower_name=$(printf "%s" "$name" | tr "[:upper:]" "[:lower:]")
                    if [ -n "$prefix" ]; then
                      case "$lower_name" in
                        "$prefix"*) ;;
                        *) continue ;;
                      esac
                    fi
                    if [ "$folders_only" -eq 1 ] && [ ! -d "$path" ]; then
                      continue
                    fi
                    if [ -L "$path" ]; then
                      type="symlink"
                    elif [ -d "$path" ]; then
                      type="directory"
                    else
                      type="file"
                    fi
                    printf "%s\\0%s\\0" "$name" "$type"
                    count=$((count + 1))
                    if [ "$count" -ge "$limit" ]; then
                      break
                    fi
                  done
                ' sh '\(safePrefix)' \(foldersOnly ? 1 : 0) \(maxEntries) {} + 2>/dev/null
        """
    }
}

/// 一个终端会话的补全状态(由桌面版的 hook 计算，推过来给界面显示)
@MainActor @Observable
final class Autocomplete {
    struct Suggestion: Identifiable, Equatable {
        let id: Int
        let text: String
        let displayText: String
        let description: String?
        let source: String
        let fileType: String?
        let frequency: Int?
    }
    struct SubDirEntry: Equatable { let name: String; let type: String }
    struct SubDirPanel: Equatable { let entries: [SubDirEntry]; let selectedIndex: Int; let dirPath: String }
    struct Ghost: Equatable { let text: String; let left: CGFloat; let top: CGFloat }

    private(set) var popupVisible = false
    private(set) var suggestions: [Suggestion] = []
    private(set) var selectedIndex = -1
    private(set) var expandUpward = false
    /// 弹窗锚点(终端视图坐标)：光标所在格的左、上、下
    private(set) var anchor: (left: CGFloat, top: CGFloat, bottom: CGFloat) = (0, 0, 0)
    private(set) var subDirPanels: [SubDirPanel] = []
    private(set) var subDirFocusLevel = -1
    private(set) var ghost: Ghost?
    private(set) var hint: Ghost?

    let sid = UUID().uuidString
    /// 主机记录(同步格式)和同步过来的 settings.terminalSettings，原样交给桌面版代码解析
    @ObservationIgnored var hostRecord: JSONObject
    @ObservationIgnored var terminalSettings: JSONObject?
    @ObservationIgnored var snippets: [JSONValue] = []
    @ObservationIgnored weak var terminal: SessionTerminalView?
    @ObservationIgnored fileprivate(set) var client: SSHClient?
    @ObservationIgnored private(set) var cwd: String?
    /// 补全接受时要写进终端的文字(直接发给 SSH，不再经过补全输入处理，和桌面版 onAcceptText 一样)
    @ObservationIgnored var onAcceptText: ((String) -> Void)?
    /// 回车执行的命令(识别 claude 等)
    @ObservationIgnored var onCommand: ((String) -> Void)?
    @ObservationIgnored private var created = false
    @ObservationIgnored private var renderScheduled = false

    init(host: JSONObject, terminalSettings: JSONObject?) {
        self.hostRecord = host
        self.terminalSettings = terminalSettings
        AutocompleteCore.shared.register(self)
    }

    private var core: AutocompleteCore { .shared }

    private func optionsJSON() -> String {
        let opts: JSONObject = ["host": .object(hostRecord),
                                "locale": .string("zh-CN"),
                                "terminalSettings": terminalSettings.map { .object($0) } ?? .null,
                                "snippets": .array(snippets)]
        return (try? JSONValue.object(opts).jsonString()) ?? "{}"
    }

    func attach(client: SSHClient) {
        self.client = client
        if created { core.call("update", [sid, optionsJSON()]) } else { core.call("create", [sid, optionsJSON()]); created = true }
    }

    func detach() {
        client = nil
        if created { core.call("close", [sid]) }
    }

    func update(host: JSONObject, terminalSettings: JSONObject?, snippets: [JSONValue]) {
        hostRecord = host
        self.terminalSettings = terminalSettings
        self.snippets = snippets
        refreshSettings()
    }

    func refreshSettings() {
        if created { core.call("update", [sid, optionsJSON()]) }
    }

    deinit {
        let sid = self.sid
        MainActor.assumeIsolated {
            AutocompleteCore.shared.call("dispose", [sid])
            AutocompleteCore.shared.unregister(sid)
        }
    }

    /// 用户输入(和桌面版 xterm onData 一样，先给补全再发给服务器)
    func userTyped(_ data: Data) {
        guard created, let text = String(data: data, encoding: .utf8) else { return }
        core.call("input", [sid, text])
    }

    /// 终端有输出并重绘后(对应 xterm onRender)，合并到下一帧通知一次
    func rendered() {
        guard created, !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.renderScheduled = false
                self.core.call("rendered", [self.sid])
            }
        }
    }

    func resized() { if created { core.call("resized", [sid]) } }

    func directoryChanged(_ path: String) { cwd = path }

    func select(_ index: Int) { core.call("select", [sid, index]) }
    func close() { core.call("close", [sid]) }

    /// 硬件键盘：弹窗打开时的方向键/Tab/回车/Esc 交给桌面版处理。返回 true 表示已处理
    func handleKey(_ key: String, shift: Bool = false, ctrl: Bool = false, alt: Bool = false) -> Bool {
        guard popupVisible || ghost != nil else { return false }
        let ev: [String: Any] = ["key": key, "shift": shift, "ctrl": ctrl, "alt": alt]
        guard let json = try? String(data: JSONSerialization.data(withJSONObject: ev), encoding: .utf8),
              let r = core.call("key", [sid, json]) else { return false }
        // xterm 的 customKeyEventHandler 约定：返回 false = 已处理、不再交给终端
        return r.isBoolean && !r.toBool()
    }

    func apply(stateJSON: String) {
        guard let data = stateJSON.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let list = (o["suggestions"] as? [[String: Any]] ?? []).enumerated().map { i, s in
            Suggestion(id: i, text: s["text"] as? String ?? "", displayText: s["displayText"] as? String ?? "",
                       description: s["description"] as? String, source: s["source"] as? String ?? "",
                       fileType: s["fileType"] as? String, frequency: s["frequency"] as? Int)
        }
        if list != suggestions { suggestions = list }
        let visible = o["popupVisible"] as? Bool ?? false
        if visible != popupVisible { popupVisible = visible }
        let sel = o["selectedIndex"] as? Int ?? -1
        if sel != selectedIndex { selectedIndex = sel }
        let up = o["expandUpward"] as? Bool ?? false
        if up != expandUpward { expandUpward = up }
        if let a = o["anchor"] as? [String: Any] {
            let v = (CGFloat(a["left"] as? Double ?? 0), CGFloat(a["top"] as? Double ?? 0), CGFloat(a["bottom"] as? Double ?? 0))
            if v != anchor { anchor = v }
        }
        let panels = (o["subDirPanels"] as? [[String: Any]] ?? []).map { p in
            SubDirPanel(entries: (p["entries"] as? [[String: Any]] ?? []).map { SubDirEntry(name: $0["name"] as? String ?? "", type: $0["type"] as? String ?? "file") },
                        selectedIndex: p["selectedIndex"] as? Int ?? -1, dirPath: p["dirPath"] as? String ?? "")
        }
        if panels != subDirPanels { subDirPanels = panels }
        let focus = o["subDirFocusLevel"] as? Int ?? -1
        if focus != subDirFocusLevel { subDirFocusLevel = focus }
        func ghostFrom(_ v: Any?) -> Ghost? {
            guard let g = v as? [String: Any], let t = g["text"] as? String else { return nil }
            return Ghost(text: t, left: CGFloat(g["left"] as? Double ?? 0), top: CGFloat(g["top"] as? Double ?? 0))
        }
        let g = ghostFrom(o["ghost"]), h = ghostFrom(o["hint"])
        if g != ghost { ghost = g }
        if h != hint { hint = h }
    }

    /// 给桌面版代码模拟 xterm.js 的 buffer 查询。行号按可见区域算(baseY = 0)
    func termQuery(_ op: String, _ a: Int32, _ b: Int32, _ c: Double) -> Any {
        guard let tv = terminal, let t = tv.engine else { return NSNull() }
        switch op {
        case "rows": return t.rows
        case "cols": return t.cols
        case "cursorX": return t.buffer.x
        case "cursorY": return t.buffer.y
        case "baseY", "viewportY": return 0
        case "length": return t.rows
        case "alternate": return t.isCurrentBufferAlternate
        case "hasLine": return Int(a) >= 0 && Int(a) < t.rows
        case "isWrapped": return t.getLine(row: Int(a))?.isWrapped ?? false
        case "lineText":
            guard let line = t.getLine(row: Int(a)) else { return "" }
            let start = Int(c / 1_000_000)
            let endRaw = Int(c.truncatingRemainder(dividingBy: 1_000_000))
            let end = endRaw >= 99999 ? -1 : endRaw
            // xterm 的空格子是空格；SwiftTerm 未写过的格子是 \0，换成空格才能和桌面版行为一致
            let text = line.translateToString(trimRight: false, startCol: start, endCol: end).replacingOccurrences(of: "\0", with: " ")
            if b != 0 {
                var t = Substring(text)
                while t.last == " " { t.removeLast() }
                return String(t)
            }
            return text
        case "cell":
            guard let cd = t.getCharData(col: Int(b), row: Int(a)) else { return NSNull() }
            let ch = t.getText(for: cd)
            return ["chars": ch == "\0" ? "" : ch, "width": Int(cd.width)]
        case "width": return Double(tv.bounds.width)
        case "height": return Double(tv.bounds.height)
        case "fontSize": return Double(tv.font.pointSize)
        case "cellWidth": return Double(cellSize(tv).width)
        case "cellHeight": return Double(cellSize(tv).height)
        case "cwd": return cwd ?? NSNull()
        default: return NSNull()
        }
    }

    private func cellSize(_ tv: SessionTerminalView) -> CGSize {
        let f = tv.caretFrame.size
        if f.width > 0, f.height > 0 { return f }
        guard let t = tv.engine else { return .zero }
        return CGSize(width: tv.bounds.width / CGFloat(max(t.cols, 1)), height: tv.bounds.height / CGFloat(max(t.rows, 1)))
    }
}
