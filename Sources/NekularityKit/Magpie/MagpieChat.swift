import Foundation

/// One piece of a streamed reply.
public struct MagpieChatEvent: Sendable, Hashable {
    public enum Kind: String, Sendable {
        case text, reasoning, done, error, end
        /// A kind Core reported that this version does not know yet.
        case other
    }

    public var kind: Kind
    public var text: String
    /// The vendor's own word for the ending: "stop", "completed", "end_turn".
    public var finish: String
    /// The same ending in Core's vocabulary, so a screen can ask "was this reply
    /// cut short" without a table per vendor.
    public var outcome: String
    /// The vendor's token count as JSON text, kept as it was written.
    public var usageJSON: String

    public init(kind: Kind, text: String = "", finish: String = "", outcome: String = "",
                usageJSON: String = "") {
        self.kind = kind
        self.text = text
        self.finish = finish
        self.outcome = outcome
        self.usageJSON = usageJSON
    }

    /// True when the reply stopped because it hit the token limit, whichever
    /// vendor said so.
    public var truncated: Bool { outcome == "length" }
}

/// A conversation through one provider package.
///
/// Core hands out events when asked, because gomobile cannot push into Swift;
/// this turns that into an async sequence so a view can simply read it and stop
/// when the view goes away.
public final class MagpieChat: @unchecked Sendable {
    private let core: MagpieRunner.Core
    private let access: MagpieRuntimeAccess
    private let pollInterval: Duration
    public var isActive: Bool { access.active }
    /// Called when a turn ends, because a turn can refresh the sign-in and the
    /// chat has nowhere to store it.
    private let onFinish: (@Sendable () -> Void)?

    public convenience init(core: MagpieRunner.Core, pollInterval: Duration = .milliseconds(40),
                            onFinish: (@Sendable () -> Void)? = nil) {
        self.init(core: core, access: MagpieRuntimeAccess(), pollInterval: pollInterval, onFinish: onFinish)
    }

    init(core: MagpieRunner.Core, access: MagpieRuntimeAccess, pollInterval: Duration,
         onFinish: (@Sendable () -> Void)?) {
        self.core = core
        self.access = access
        self.pollInterval = pollInterval
        self.onFinish = onFinish
    }

    /// Sends one turn and yields its events. Cancelling the reading task (or the
    /// surrounding view disappearing) cancels the request in Core, so a closed
    /// screen stops costing a vendor request.
    /// `timeout` bounds the whole turn: a package whose request never settles
    /// would otherwise leave the reader waiting for an end that cannot come.
    public func send(
        model: String,
        messages: [MagpieMessage],
        system: String = "",
        maxTokens: Int = 0,
        timeout: Duration = .seconds(600)
    ) -> AsyncThrowingStream<MagpieChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached { [core, access, pollInterval, timeout, onFinish] in
                var handle: Int64?
                var failure: (any Error)?
                defer {
                    // Whoever stopped reading — a cancelled task or a view that
                    // went away — the vendor request stops here too.
                    if let handle { try? access.perform { core.chatCancel(handle: handle) } }
                    if access.active { onFinish?() }
                    continuation.finish(throwing: failure)
                }
                do {
                    let messagesJSON = try Self.encode(messages)
                    let started = try access.perform {
                        try Task.checkCancellation()
                        return try core.chatStart(model: model, messagesJSON: messagesJSON,
                                                  system: system, maxTokens: maxTokens)
                    }
                    guard let opened = Self.handle(from: started) else {
                        throw MagpieError("这一轮对话没有开始:\(started)")
                    }
                    handle = opened
                    let deadline = ContinuousClock.now.advanced(by: timeout)
                    while true {
                        if Task.isCancelled { return }
                        if ContinuousClock.now > deadline {
                            throw MagpieError("回复超时,请重新发送")
                        }
                        let answer = try access.perform { try core.chatNext(handle: opened) }
                        try Task.checkCancellation()
                        if answer.isEmpty {
                            try? await Task.sleep(for: pollInterval)
                            continue
                        }
                        let event = Self.event(from: answer)
                        if event.kind == .end { return }
                        continuation.yield(event)
                    }
                } catch {
                    if !Task.isCancelled { failure = error }
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { task.cancel() }
            }
        }
    }

    static func handle(from json: String) -> Int64? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        if let id = object["id"] as? Int64 { return id }
        if let number = object["id"] as? NSNumber { return number.int64Value }
        return nil
    }

    static func event(from json: String) -> MagpieChatEvent {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return MagpieChatEvent(kind: .error, text: "无法解析的事件") }
        let kind = MagpieChatEvent.Kind(rawValue: object["kind"] as? String ?? "") ?? .other
        var usage = ""
        if let raw = object["usage"],
           let usageData = try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys]) {
            usage = String(decoding: usageData, as: UTF8.self)
        }
        return MagpieChatEvent(
            kind: kind,
            text: object["text"] as? String ?? "",
            finish: object["finish"] as? String ?? "",
            outcome: object["outcome"] as? String ?? "",
            usageJSON: usage
        )
    }

    private static func encode(_ messages: [MagpieMessage]) throws -> String {
        let data = try JSONEncoder().encode(messages)
        return String(decoding: data, as: UTF8.self)
    }
}

/// One turn as Core expects it.
public struct MagpieMessage: Codable, Hashable, Sendable {
    public var role: String
    public var content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}
