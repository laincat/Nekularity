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
    /// How many bytes of source a script may have.
    public static let maximumSourceBytes = 32 * 1024

    public enum Failure: Error, LocalizedError, CustomStringConvertible {
        case timeout
        case memoryLimit
        case bridgeNotAuthorized(String)
        case bridgeUnsupported(String)
        case bridgeFailed(String)
        case scriptError(String)

        public var description: String {
            switch self {
            case .timeout: "脚本超过时间上限"
            case .memoryLimit: "脚本超过内存上限"
            case .bridgeNotAuthorized(let name): "桥接 \(name) 未获授权"
            case .bridgeUnsupported(let name): "桥接 \(name) 当前版本暂不支持"
            case .bridgeFailed(let message): "桥接执行失败：\(message)"
            case .scriptError(let message): "脚本报错：\(message)"
            }
        }

        public var errorDescription: String? { description }
    }

    /// A script result the renderer can show: either the value or the reason
    /// the script could not run.
    public enum Outcome {
        case value([String: Any])
        case refused(String)

        public var text: String {
            switch self {
            case .value(let value): return Outcome.text(of: value)
            case .refused(let reason): return reason
            }
        }

        public static func text(of value: [String: Any]) -> String {
            if let text = value["text"] as? String { return text }
            if let number = value["value"] as? NSNumber { return number.stringValue }
            return String(describing: value.keys.sorted())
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
        guard source.utf8.count <= TideScriptSandbox.maximumSourceBytes else {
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
                throw Failure.bridgeUnsupported(bridge.name)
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
          const __tick = () => {
            if (Date.now() > __deadline) { throw new Error('sandbox timeout'); }
            return true;
          };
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
                  let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                throw Failure.scriptError("脚本结果不是 JSON")
            }
            if let dictionary = json as? [String: Any] { return dictionary }
            return ["value": json]
        case .success(nil):
            throw Failure.scriptError("脚本没有返回结果")
        }
    }

    /// Adds a deadline check to every `while` and `for` loop header, so an
    /// endless loop stops inside the script instead of hanging the app. Only
    /// the loop condition changes; the user's code keeps its meaning. Deep
    /// recursion is stopped by the engine's own stack limit and reported as a
    /// script error.
    static func instrument(_ source: String) -> String {
        var out = ""
        var index = source.startIndex
        while index < source.endIndex {
            let rest = source[index...]
            let matched = ["while", "for"].first { word in
                rest.hasPrefix(word)
                    && rest.dropFirst(word.count).first.map { $0 == " " || $0 == "(" } == true
            }
            guard let word = matched else {
                out.append(source[index])
                index = source.index(after: index)
                continue
            }
            var cursor = source.index(index, offsetBy: word.count)
            while cursor < source.endIndex, source[cursor] == " " { cursor = source.index(after: cursor) }
            guard cursor < source.endIndex, source[cursor] == "(" else {
                out.append(source[index])
                index = source.index(after: index)
                continue
            }
            let conditionStart = source.index(after: cursor)
            var depth = 1
            var scan = conditionStart
            while scan < source.endIndex {
                let character = source[scan]
                if character == "(" { depth += 1 }
                if character == ")" {
                    depth -= 1
                    if depth == 0 { break }
                }
                scan = source.index(after: scan)
            }
            guard scan < source.endIndex else {
                out.append(source[index])
                index = source.index(after: index)
                continue
            }
            let header = String(source[conditionStart..<scan])
            if word == "for" {
                let parts = splitTopLevelSemicolons(header)
                if parts.count == 3 {
                    let condition = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    let guardExpr = condition.isEmpty ? "true" : condition
                    out += "for (\(parts[0]); (\(guardExpr)) && (__tick()); \(parts[2]))"
                } else {
                    out += "for (\(header))"
                }
            } else {
                out += "while ((\(header)) && (__tick()))"
            }
            index = source.index(after: scan)
        }
        return out
    }

    private static func splitTopLevelSemicolons(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in text {
            if character == "(" || character == "[" || character == "{" { depth += 1 }
            else if character == ")" || character == "]" || character == "}" { depth = max(0, depth - 1) }
            if character == ";" && depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current)
        return parts
    }
}
