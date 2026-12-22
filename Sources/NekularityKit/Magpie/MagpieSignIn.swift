import Foundation

/// One sign-in in progress: the page the user opens, and the wait for it to
/// finish.
///
/// A package's callback polls the vendor itself, so this waits on the package
/// rather than inventing a poll interval of its own; the sleep only keeps the
/// loop from spinning when a package answers immediately.
public struct MagpieSignInStart: Sendable, Hashable {
    /// The id the package knows this sign-in by.
    public var id: Int64
    public var url: URL?
    /// A code the user types on the page, when the package gives one.
    public var userCode: String
    /// The package's own sentence, often naming the code.
    public var instructions: String
    public var expiresIn: Int
    /// An API key is settled the moment it is given: there is no callback to
    /// wait for, so the stored sign-in is already here. Nil means the normal
    /// case — wait for the package to finish the flow.
    public var immediateAuthJSON: String?
}

public enum MagpieSignInOutcome: Sendable {
    /// Signed in. `authJSON` is what to store, in Magpie's own shape.
    case success(authJSON: String)
    case failed(reason: String)
    case cancelled
}

/// Turns a package's sign-in answers into something worth storing.
///
/// Magpie's own host does this mapping: a successful device flow leaves
/// `{type: "oauth", refresh}`, and a key-based method leaves
/// `{type: "api", key}`. Core hands over the package's answer; the shape it is
/// kept in is decided here, once, with a test.
public enum MagpieAuthShape {
    public static func stored(from result: String, inputs: [String: String]) throws -> String? {
        guard let data = result.data(using: .utf8), !result.isEmpty else { return nil }
        // A bare `null` is valid JSON but not a top-level object to
        // JSONSerialization unless fragments are allowed.
        guard let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                as? [String: Any] else {
            return nil
        }
        guard object["type"] as? String == "success" else { return nil }
        if let refresh = object["refresh"] as? String, !refresh.isEmpty {
            var auth: [String: String] = ["type": "oauth", "refresh": refresh]
            if let access = object["access"] as? String, !access.isEmpty {
                auth["access"] = access
            }
            if let enterprise = object["enterpriseUrl"] as? String, !enterprise.isEmpty {
                auth["enterpriseUrl"] = enterprise
            }
            return try text(auth)
        }
        if let key = object["key"] as? String, !key.isEmpty {
            // A key can come with metadata the loader needs: Cloudflare's package
            // builds its base URL from `auth.metadata.accountId`, and dropping it
            // leaves a URL with the placeholder still in it.
            var auth: [String: Any] = ["type": "api", "key": key]
            if let metadata = object["metadata"] as? [String: Any], !metadata.isEmpty {
                auth["metadata"] = metadata
            }
            return try text(auth)
        }
        // A method that collected a key itself: the user typed it, so it is
        // kept without the package handing it back.
        if let key = inputs["key"], !key.isEmpty {
            return try text(["type": "api", "key": key])
        }
        return nil
    }

    /// A sign-in the vendor refused, with its own words when it gave any.
    public static func failure(from result: String) -> String {
        guard let data = result.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return "登录未完成" }
        if let message = object["message"] as? String, !message.isEmpty { return message }
        if let error = object["error"] as? String, !error.isEmpty { return error }
        return "登录未完成"
    }

    private static func text(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}

/// Drives one sign-in to an end, and can be stopped when the user walks away.
public final class MagpieSignIn: @unchecked Sendable {
    private let core: MagpieRunner.Core
    private let access: MagpieRuntimeAccess
    private let store: MagpieAuthStore
    private let provider: String
    private let inputs: [String: String]
    private let pollInterval: Duration
    /// A package that keeps answering "nothing yet" must not keep the screen
    /// waiting for ever; the device code itself expires, and so does this.
    private let timeout: Duration

    private let lock = NSLock()
    private var started: MagpieSignInStart?
    private var cancelled = false

    public convenience init(
        core: MagpieRunner.Core,
        store: MagpieAuthStore,
        provider: String,
        inputs: [String: String] = [:],
        pollInterval: Duration = .milliseconds(500),
        timeout: Duration = .seconds(600)
    ) {
        self.init(core: core, store: store, provider: provider, inputs: inputs, pollInterval: pollInterval,
                  timeout: timeout, access: MagpieRuntimeAccess())
    }

    init(core: MagpieRunner.Core, store: MagpieAuthStore, provider: String, inputs: [String: String],
         pollInterval: Duration, timeout: Duration = .seconds(600), access: MagpieRuntimeAccess) {
        self.core = core
        self.access = access
        self.store = store
        self.provider = provider
        self.inputs = inputs
        self.pollInterval = pollInterval
        self.timeout = timeout
    }

    public var isActive: Bool { access.permits(provider) && !lock.withLock { cancelled } }

    private func save(_ json: String) throws {
        guard isActive, !Task.isCancelled else { throw CancellationError() }
        try access.write { try store.saveAuthJSON(provider: provider, json: json) }
        guard isActive else { throw CancellationError() }
        try core.setAuth(provider: provider, authJSON: json)
    }

    /// Starts the method and reports what to show the user.
    public func start(methodIndex: Int = 0) throws -> MagpieSignInStart {
        try access.bind(provider)
        return try access.perform { try begin(methodIndex) }
    }

    private func begin(_ methodIndex: Int) throws -> MagpieSignInStart {
        guard isActive, !Task.isCancelled else { throw CancellationError() }
        let inputsJSON = try Self.encode(inputs)
        let json = try core.authorize(methodIndex: methodIndex, inputsJSON: inputsJSON)
        guard let decoded = try Self.decode(MagpieSignInStartDTO.self, from: json) else {
            throw MagpieError("这一登录方式没有返回任何内容")
        }
        // A key-based method answers with the sign-in itself. Storing it here
        // means the caller never polls for a callback that does not exist.
        var immediate: String?
        if let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
           let result = object["immediate"],
           let immediateText = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) {
            immediate = try MagpieAuthShape.stored(from: String(decoding: immediateText, as: UTF8.self),
                                                  inputs: inputs)
            if let immediate { try save(immediate) }
        }
        let start = MagpieSignInStart(
            id: decoded.id,
            url: decoded.url.flatMap(URL.init(string:)),
            // The package may send any of these or none; the struct keeps them
            // non-optional so a view never has to unwrap a missing field.
            userCode: decoded.userCode ?? "",
            instructions: decoded.instructions ?? "",
            expiresIn: decoded.expiresIn ?? 0,
            immediateAuthJSON: immediate
        )
        let stopped = lock.withLock {
            started = start
            return cancelled
        }
        if stopped {
            try? core.cancelSignIn(id: start.id)
            throw CancellationError()
        }
        return start
    }

    /// Waits for the package's callback. Cancellation reaches the package, so a
    /// callback still polling the vendor stops instead of running on.
    public func waitForResult() async -> MagpieSignInOutcome {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while true {
            if ContinuousClock.now > deadline { return finish(reason: "登录超时,请重新开始") }
            if !isActive { return .cancelled }
            // The screen that started this may have gone away without calling
            // `cancel`; the package must not keep polling the vendor for it.
            if Task.isCancelled { cancel(); return .cancelled }
            guard let start = lock.withLock({ started }) else { return .failed(reason: "登录尚未开始") }
            if let immediate = start.immediateAuthJSON { return .success(authJSON: immediate) }
            do {
                let (answer, stored) = try await withTaskCancellationHandler {
                    try await MagpieAccounts.background { [self] in
                        try access.perform {
                            guard isActive else { throw CancellationError() }
                            let answer = try core.poll(id: start.id)
                            guard isActive else { throw CancellationError() }
                            let stored = try MagpieAuthShape.stored(from: answer, inputs: inputs)
                            if let stored { try save(stored) }
                            return (answer, stored)
                        }
                    }
                } onCancel: { self.cancel() }
                guard isActive, !Task.isCancelled else { return .cancelled }
                if let stored { return .success(authJSON: stored) }
                // An empty or `null` answer means the package has nothing to say
                // yet, which is the same as "still waiting": turning it into a
                // failure would end a sign-in the user is still completing.
                if answer.isEmpty || answer == "null" {
                    try? await Task.sleep(for: pollInterval)
                    continue
                }
                if answer.contains(#""type":"failed""#) {
                    return .failed(reason: MagpieAuthShape.failure(from: answer))
                }
                // A package that answers without a token is still waiting.
            } catch {
                guard isActive, !Task.isCancelled, !(error is CancellationError) else { return .cancelled }
                return .failed(reason: error.localizedDescription)
            }
            try? await Task.sleep(for: pollInterval)
        }
    }

    /// Ends a wait that ran out of time, and tells Core to stop the callback.
    ///
    /// A timeout is the client giving up, not the package finishing: without the
    /// cancel, Core keeps a sign-in alive that nobody will ever read.
    private func finish(reason: String) -> MagpieSignInOutcome {
        cancel()
        return .failed(reason: reason)
    }

    /// Stops waiting and tells the package, so its callback does not keep
    /// polling a vendor for a user who has gone.
    public func cancel() {
        let start = lock.withLock { () -> MagpieSignInStart? in
            guard !cancelled else { return nil }
            cancelled = true
            return started
        }
        guard let start, access.active else { return }
        if Thread.isMainThread {
            DispatchQueue.global(qos: .userInitiated).async { [core, access] in
                if access.active { try? core.cancelSignIn(id: start.id) }
            }
        } else { try? core.cancelSignIn(id: start.id) }
    }

    private struct MagpieSignInStartDTO: Decodable {
        var id: Int64
        var url: String?
        var userCode: String?
        var instructions: String?
        var expiresIn: Int?
    }

    private static func encode(_ inputs: [String: String]) throws -> String {
        guard !inputs.isEmpty else { return "" }
        let data = try JSONSerialization.data(withJSONObject: inputs, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from json: String) throws -> T? {
        guard !json.isEmpty, json != "null" else { return nil }
        return try JSONDecoder().decode(type, from: Data(json.utf8))
    }
}
