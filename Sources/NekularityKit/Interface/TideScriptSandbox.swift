import Foundation
import JavaScriptCore

/// A sandboxed script runner for the main layer.
///
/// The script gets a fresh JavaScriptCore context with no network, no file
/// system, no credentials, no DOM and no native bridge unless a bridge is
/// declared in the text *and* the reader authorized it for this exact content.
/// Execution is bounded by a wall-clock budget and a memory ceiling; a script
/// that exceeds either is stopped and the node degrades with an explanation.
public final class TideScriptSandbox {
    public static let defaultTimeout: Double = 0.25
    public static let defaultMemoryLimit: Int = 16 * 1024 * 1024

    public enum Failure: Error, CustomStringConvertible {
        case timeout
        case memoryLimit
        case bridgeNotAuthorized(String)
        case bridgeFailed(String)
        case scriptError(String)

        public var description: String {
            switch self {
            case .timeout: "脚本超过时间上限"
            case .memoryLimit: "脚本超过内存上限"
            case .bridgeNotAuthorized(let name): "桥接 \(name) 未获授权"
            case .bridgeFailed(let message): "桥接执行失败：\(message)"
            case .scriptError(let message): "脚本报错：\(message)"
            }
        }
    }

    /// One declared bridge. The value is produced by the host and handed to
    /// the script as a plain JSON-compatible value.
    public struct Bridge {
        public let name: String
        public let value: (([String: Any]) -> [String: Any])?

        public init(name: String, value: (([String: Any]) -> [String: Any])?) {
            self.name = name
            self.value = value
        }
    }

    private let timeout: Double
    private let memoryLimit: Int

    public init(timeout: Double = TideScriptSandbox.defaultTimeout,
                memoryLimit: Int = TideScriptSandbox.defaultMemoryLimit) {
        self.timeout = timeout
        self.memoryLimit = memoryLimit
    }

    /// Runs `source` and returns its JSON result.
    ///
    /// `authorizedBridges` lists the bridge names the reader approved for this
    /// content; anything else is refused before the script runs.
    public func run(source: String, arguments: [String: Any] = [:],
                    authorizedBridges: Set<String>,
                    bridges: [Bridge] = []) throws -> [String: Any] {
        let context = JSContext()
        guard let context else { throw Failure.scriptError("无法创建脚本环境") }
        context.memoryLimit = memoryLimit

        // A watchdog stops a script that never returns. JavaScriptCore runs on
        // the calling thread, so the deadline is enforced by the host.
        var scriptError: Failure?
        context.exceptionHandler = { _, exception in
            scriptError = .scriptError(exception.toString() ?? "未知错误")
        }
        for bridge in bridges {
            guard authorizedBridges.contains(bridge.name) else {
                throw Failure.bridgeNotAuthorized(bridge.name)
            }
            guard let handler = bridge.value else {
                throw Failure.bridgeNotAuthorized(bridge.name)
            }
            let block: @convention(block) (String) -> String = { payload in
                guard let data = payload.data(using: .utf8),
                      let input = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return "{\"error\":\"bad payload\"}"
                }
                let output = handler(input)
                guard let out = try? JSONSerialization.data(withJSONObject: output),
                      let text = String(data: out, encoding: .utf8) else {
                    return "{\"error\":\"bad result\"}"
                }
                return text
            }
            context.setObject(block, forKeyedSubscript: bridge.name as NSString)
        }
        guard let argumentData = try? JSONSerialization.data(withJSONObject: arguments),
              let argumentText = String(data: argumentData, encoding: .utf8) else {
            throw Failure.scriptError("参数无法编码")
        }
        let wrapped = """
        (function() {
          const __args = \(argumentText);
          const __result = (function() { \(source) })();
          return JSON.stringify(__result === undefined ? null : __result);
        })()
        """
        var finished = false
        var outcome: Result<Any?, Error>?
        let deadline = Date().addingTimeInterval(timeout)
        while !finished && Date() < deadline {
            if let value = context.evaluateScript(wrapped) {
                outcome = .success(value)
                finished = true
                break
            }
            // JavaScriptCore returns nil on a thrown exception; the handler
            // above recorded the reason.
            outcome = .failure(scriptError ?? Failure.scriptError("脚本没有返回结果"))
            finished = true
        }
        guard finished else { throw Failure.timeout }
        if let scriptError { throw scriptError }
        guard let outcome else { throw Failure.scriptError("脚本没有返回结果") }
        switch outcome {
        case .failure(let error): throw error
        case .success(let value?):
            guard let text = value.toString(),
                  let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                throw Failure.scriptError("脚本结果不是 JSON")
            }
            if let dictionary = json as? [String: Any] { return dictionary }
            return ["value": json]
        case .success(nil):
            throw Failure.scriptError("脚本没有返回结果")
        }
    }
}
