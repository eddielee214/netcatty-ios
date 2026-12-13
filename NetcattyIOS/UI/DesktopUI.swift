import Foundation
import JavaScriptCore
import Observation

/// 桌面版文案：Resources/i18n-zh-CN.json 由 tools/ui-core/build.mjs 从桌面版 locales 导出(中文缺的用英文补)。
/// 插值规则和桌面版 I18nProvider 的 interpolate 一样：先 {{key}}(缺值保留原样)，再 {key}(缺值替换为空)。
enum L10n {
    private static let messages: [String: String] = {
        guard let url = Bundle.main.url(forResource: "i18n-zh-CN", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return obj
    }()

    static func t(_ key: String, _ values: [String: Any]? = nil) -> String {
        let template = messages[key] ?? key
        guard let values else { return template }
        func replace(_ s: String, pattern: String, missing: (String) -> String) -> String {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
            var out = s
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
                guard let whole = Range(m.range, in: s), let k = Range(m.range(at: 1), in: s) else { continue }
                let name = String(s[k])
                let v = values[name].map { "\($0)" } ?? missing(String(s[whole]))
                out.replaceSubrange(Range(m.range, in: out)!, with: v)
            }
            return out
        }
        let step1 = replace(template, pattern: "\\{\\{(\\w+)\\}\\}", missing: { $0 })
        return replace(step1, pattern: "\\{(\\w+)\\}", missing: { _ in "" })
    }
}

/// 简写：t("vault.hosts.connect")
func t(_ key: String, _ values: [String: Any]? = nil) -> String { L10n.t(key, values) }

/// 运行桌面版界面逻辑(Resources/ui-core.js)的 JSContext。
@MainActor @Observable
final class DesktopUI {
    static let shared = DesktopUI()

    /// 拼音字典加载完成后加一，依赖它的视图会重新计算搜索结果
    private(set) var pinyinVersion = 0
    @ObservationIgnored private let context: JSContext?

    private init() {
        guard let url = Bundle.main.url(forResource: "ui-core", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let ctx = JSContext() else { context = nil; return }
        context = ctx
        ctx.exceptionHandler = { _, exc in print("[ui-core] JS 异常:", exc?.toString() ?? "?") }
        let host = JSValue(newObjectIn: ctx)!
        host.setObject({ (m: String) in print("[ui-core]", m) } as @convention(block) (String) -> Void, forKeyedSubscript: "log" as NSString)
        let ready: @convention(block) () -> Void = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.pinyinVersion += 1 } }
        }
        host.setObject(ready, forKeyedSubscript: "pinyinReady" as NSString)
        ctx.setObject(host, forKeyedSubscript: "__host" as NSString)
        ctx.evaluateScript(source)
    }

    @discardableResult
    func call(_ name: String, _ args: [Any]) -> JSValue? {
        context?.objectForKeyedSubscript("NetcattyUI")?.objectForKeyedSubscript(name)?.call(withArguments: args)
    }

    func callJSON<T: Decodable>(_ name: String, _ args: [Any], as: T.Type) -> T? {
        guard let s = call(name, args)?.toString(), let d = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    static func json(_ v: JSONValue) -> String { (try? v.jsonString()) ?? "null" }
    static func json(_ o: JSONObject) -> String { json(.object(o)) }
    static func json(_ a: [JSONValue]) -> String { json(.array(a)) }
}
