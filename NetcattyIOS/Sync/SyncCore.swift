import Foundation
import JavaScriptCore

/// 在 JavaScriptCore 里运行桌面版的 CRDT 合并代码(Resources/sync-core.js，由 tools/sync-core/build.sh 生成)。
enum SyncCore {
    struct Output {
        var legacy: Bool
        var replica: JSONValue?
        var base: JSONValue?
        var local: JSONObject
        var upload: JSONValue?
        var conflicts: Int
    }

    enum Failure: LocalizedError {
        case missingScript, script(String)
        var errorDescription: String? {
            switch self {
            case .missingScript: return "App 里缺少 sync-core.js"
            case .script(let m): return m
            }
        }
    }

    /// input 结构见 tools/sync-core/entry.ts 的 CycleInput
    static func syncCycle(_ input: JSONValue) throws -> Output {
        guard let url = Bundle.main.url(forResource: "sync-core", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { throw Failure.missingScript }
        guard let ctx = JSContext() else { throw Failure.script("JavaScriptCore 初始化失败") }
        var jsError: String?
        ctx.exceptionHandler = { _, exc in jsError = exc?.toString() ?? "未知 JS 错误" }
        ctx.evaluateScript(source)
        if let jsError { throw Failure.script("加载同步核心失败: \(jsError)") }
        guard let fn = ctx.objectForKeyedSubscript("NetcattySyncCore")?.objectForKeyedSubscript("syncCycle") else {
            throw Failure.script("同步核心缺少 syncCycle")
        }
        let result = fn.call(withArguments: [try input.jsonString()])
        if let jsError { throw Failure.script(jsError) }
        guard let text = result?.toString(), let data = text.data(using: .utf8),
              let obj = try JSONValue.from(data: data).objectValue,
              let local = obj["local"]?.objectValue else {
            throw Failure.script("同步核心返回了无法识别的结果")
        }
        func nonNull(_ v: JSONValue?) -> JSONValue? { v.flatMap { $0 == .null ? nil : $0 } }
        return Output(legacy: obj["mode"]?.stringValue == "legacy", replica: nonNull(obj["replica"]), base: nonNull(obj["base"]),
                      local: local, upload: nonNull(obj["upload"]), conflicts: obj["conflicts"]?.intValue ?? 0)
    }
}
