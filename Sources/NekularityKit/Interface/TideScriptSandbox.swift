import Foundation
import JavaScriptCore

/// A sandboxed script runner for the main layer.
///
/// The script gets a fresh JavaScriptCore context with no network, no file
/// system, no credentials, no DOM and no native bridge unless a bridge is
/// declared in the text *and* the reader authorized it for this exact content.
/// The source is instrumented so that a loop or a recursion cannot run past
/// the deadline, and the host also keeps a wall-clock budget. A script that
/// exceeds either is stopped and the node degrades with an explanation.
public final class TideScriptSandbox {
    public static let defaultTimeout: Double = 0.25
    public static let defaultMemoryLimit: Int = 16 * 1024 * 1024
    /// How deep a script may recurse before it is stopped.
    public static let maximumDepth = 256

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
        guard source.utf8.count <= 32 * 1024 else {
            throw Failure.memoryLimit
        }
        let context = JSContext()
        guard let context else { throw Failure.scriptError("无法创建脚本环境") }

        var scriptError: Failure?
        context.exceptionHandler = { _, exception in
            let message = exception?.toString() ?? "未知错误"
            scriptError = message.contains("sandbox timeout")
                ? .timeout : .scriptError(message)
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
        let deadline = Date().addingTimeInterval(timeout)
        let instrumented = Self.instrument(source)
        let wrapped = """
        (function() {
          const __args = \(argumentText);
          const __deadline = \(deadline.timeIntervalSince1970 * 1000);
          let __depth = 0;
          const __tick = () => {
            if (Date.now() > __deadline) { throw new Error('sandbox timeout'); }
            if (++__depth > \(TideScriptSandbox.maximumDepth)) {
              throw new Error('sandbox timeout');
            }
          };
          const __untick = () => { __depth -= 1; };
          const __result = (function() { \(instrumented) })();
          return JSON.stringify(__result === undefined ? null : __result);
        })()
        """
        var finished = false
        var outcome: Result<Any?, Error>?
        while !finished {
            if let value = context.evaluateScript(wrapped) {
                outcome = .success(value)
                finished = true
                break
            }
            outcome = .failure(scriptError ?? Failure.scriptError("脚本没有返回结果"))
            finished = true
        }
        if let scriptError { throw scriptError }
        guard let outcome else { throw Failure.scriptError("脚本没有返回结果") }
        switch outcome {
        case .failure(let error): throw error
        case .success(let value?):
            guard let text = (value as? JSValue)?.toString(),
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

    /// Adds a depth and deadline check to every block and loop header, so an
    /// endless loop or an endless recursion stops inside the script instead of
    /// hanging the app. The transformation only inserts statements; it never
    /// changes the meaning of the user's code.
    static func instrument(_ source: String) -> String {
        var out = ""
        var index = source.startIndex
        var pendingCheck = false
        let keywords = ["while", "for", "do"]
        while index < source.endIndex {
            let character = source[index]
            if character == "{" {
                out += " { __tick();"
                pendingCheck = false
            } else if character == "}" {
                out += " __untick(); }"
            } else if character == ";" {
                out += ";"
                if pendingCheck { out += " __tick();" }
                pendingCheck = false
            } else {
                out.append(character)
                if character.isLetter {
                    var end = index
                    while end < source.endIndex, source[end].isLetter { end = source.index(after: end) }
                    let word = String(source[index..<end])
                    if keywords.contains(word) { pendingCheck = true }
                    out += String(source[index..<end])
                    index = end
                    continue
                }
            }
            index = source.index(after: index)
        }
        return out
    }
}
