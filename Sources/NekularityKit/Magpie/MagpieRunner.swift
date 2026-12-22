import Foundation

/// One installed runtime and its derived login and chat handles share a
/// lifetime. No condition is held over an engine, disk or Keychain call.
final class MagpieRuntimeAccess: @unchecked Sendable {
    private let state = NSCondition()
    private var closed = false
    private var running = false
    private var writing = false
    private var replacing = false
    private var provider: String?
    private var opening: MagpieOpening?

    private var usable: Bool { !closed && opening?.active != false }
    var active: Bool { state.withLock { usable } }

    func bind(_ id: String, opening owner: MagpieOpening? = nil) throws {
        try state.withLock {
            guard usable, provider == nil || provider == id else { throw CancellationError() }
            if let owner {
                guard owner.active, opening == nil || opening === owner else { throw CancellationError() }
                opening = owner
            }
            provider = id
        }
    }

    func permits(_ id: String) -> Bool {
        state.withLock { usable && (provider == nil || provider == id) }
    }

    func perform<T>(_ work: () throws -> T) throws -> T {
        state.lock()
        while (running || replacing) && usable { state.wait() }
        guard usable else { state.unlock(); throw CancellationError() }
        running = true
        state.unlock()
        let result = Result { try work() }
        state.lock()
        running = false
        let valid = usable
        state.broadcast()
        state.unlock()
        guard valid else { throw CancellationError() }
        return try result.get()
    }

    /// Called inside perform. Once a save has actually begun, retirement must
    /// finish behind it so a removed credential cannot reappear afterwards.
    func write(_ body: () throws -> Void) throws {
        state.lock()
        while replacing && usable { state.wait() }
        guard usable else { state.unlock(); throw CancellationError() }
        writing = true
        state.unlock()
        defer { state.lock(); writing = false; state.broadcast(); state.unlock() }
        try commit(body)
    }

    func commit(_ body: () throws -> Void) throws {
        if let owner = state.withLock({ opening }) { try owner.write(body) }
        else { try body() }
    }

    func prepareReplacement() {
        state.lock()
        replacing = true
        while writing { state.wait() }
        state.unlock()
    }

    func finishReplacement() {
        state.lock()
        replacing = false
        state.broadcast()
        state.unlock()
    }

    func retire() -> Bool {
        state.lock()
        defer { state.unlock() }
        let first = !closed
        closed = true
        state.broadcast()
        while writing { state.wait() }
        return first
    }
}

/// Runs one installed Magpie provider package for one account.
///
/// The package, its sign-in and its requests stay apart from comic sources:
/// Core reaches the network only through the client's `Host`, and the sign-in
/// is stored by this client, never by Core.
public final class MagpieRunner: @unchecked Sendable {
    /// The Core-side runner. A protocol rather than the generated type so the
    /// orchestration below can be tested without an xcframework.
    public protocol Core: AnyObject, Sendable {
        /// Expands a package archive into the file table `loadPackage` takes.
        /// Core owns extraction so the client does not reimplement the rules.
        func readPackageArchive(_ data: Data) throws -> String
        func loadPackage(filesJSON: String) throws
        func setAuth(provider: String, authJSON: String) throws
        func call(_ export: String, argJSON: String) throws -> String
        func savedAuthJSON() throws -> String
        func authJSON() throws -> String
        func authorize(methodIndex: Int, inputsJSON: String) throws -> String
        func poll(id: Int64) throws -> String
        func cancelSignIn(id: Int64) throws
        func usageJSON(provider: String) throws -> String
        func usageSummaryJSON(provider: String) throws -> String
        func modelsJSON() throws -> String
        func checkinJSON(provider: String) throws -> String
        func setPluginOptions(optionsJSON: String) throws
        func chatStart(model: String, messagesJSON: String, system: String, maxTokens: Int) throws -> String
        func chatNext(handle: Int64) throws -> String
        func chatCancel(handle: Int64)
        func close()
    }

    private let core: Core
    private let store: MagpieAuthStore
    private let access = MagpieRuntimeAccess()
    public var isActive: Bool { access.active }
    internal func bind(provider: String, opening: MagpieOpening) throws {
        try access.bind(provider, opening: opening)
    }
    internal func prepareReplacement() { access.prepareReplacement() }
    internal func finishReplacement() { access.finishReplacement() }

    public init(core: Core, store: MagpieAuthStore) {
        self.core = core
        self.store = store
    }

    deinit {
        if Thread.isMainThread {
            let access = access, core = core
            DispatchQueue.global(qos: .utility).async { if access.retire() { core.close() } }
        } else { close() }
    }

    /// Ends the package's runtime. The runner must not be used afterwards.
    ///
    /// Idempotent on this side rather than relying on Core: a runner is closed
    /// when a package is removed and again when it is deallocated.
    public func close() {
        if access.retire() { core.close() }
    }

    /// Installs a package and hands it the account's stored sign-in.
    ///
    /// `files` are the package's own files, path to bytes. The caller has
    /// already unpacked any archive: this layer never trusts a path it did not
    /// see Core validate.
    public func install(provider: String, files: [String: Data]) throws {
        try access.bind(provider)
        try access.perform { try load(provider: provider, files: files) }
    }

    private func load(provider: String, files: [String: Data]) throws {
        var encoded: [String: String] = [:]
        for (path, body) in files {
            encoded[path] = body.base64EncodedString()
        }
        let json = try Self.encode(encoded)
        try core.loadPackage(filesJSON: json)
        // Always, even with no account yet. Core installs the package's client
        // bridge while it builds the runtime, and it learns which provider it is
        // serving from this call: an install that waited for a stored sign-in
        // would leave the package unable to ask for one.
        let stored = try store.loadAuthJSON(provider: provider)
        try core.setAuth(provider: provider, authJSON: stored ?? "")
    }

    /// Stores the sign-in the package wrote back.
    ///
    /// Every path that can refresh a token ends here. Written as one function
    /// because the paths are easy to add and easy to forget: a refresh that only
    /// lands on the `call` path signs the user out on the next launch.
    private func persist(provider: String) {
        guard access.permits(provider), let saved = try? core.savedAuthJSON(), !saved.isEmpty, saved != "null" else { return }
        try? access.write { try store.saveAuthJSON(provider: provider, json: saved) }
    }

    private func refreshing<T>(_ provider: String, _ work: () throws -> T) throws -> T {
        try access.bind(provider)
        return try access.perform {
            defer { persist(provider: provider) }
            return try work()
        }
    }

    /// Runs a hook exported by the package, returning its JSON answer.
    ///
    /// After the call the sign-in the package saved is stored again: a refresh
    /// happens inside a hook, and losing it would sign the user out on the next
    /// launch. The JSON text the package wrote is stored as it is.
    public func call(provider: String, export: String, argJSON: String = "") throws -> String {
        try refreshing(provider) { try core.call(export, argJSON: argJSON) }
    }

    // MARK: Sign-in

    /// What the package's plugin offers.
    public func auth(provider: String) throws -> MagpieAuthSpec? {
        try access.bind(provider)
        let json = try access.perform { try core.authJSON() }
        if json.isEmpty || json == "null" { return nil }
        return try OrderedJSONDecoder.decode(MagpieAuthSpec.self, from: json)
    }

    /// The models the vendor serves. A vendor that does not list them throws
    /// Core's reason rather than answering an empty list.
    public func models(provider: String) throws -> [MagpieModel] {
        let json = try refreshing(provider) { try core.modelsJSON() }
        guard !json.isEmpty, json != "null" else { return [] }
        return try JSONDecoder().decode([MagpieModel].self, from: Data(json.utf8))
    }

    /// Hands the plugin its own switches. Keys are "provider|option", exactly as
    /// Core reads them, so a package's `input.magpie.option` answers the user's
    /// choice.
    public func setOptions(_ options: [String: Bool]) throws {
        let data = try JSONSerialization.data(withJSONObject: options, options: [.sortedKeys])
        try access.perform { try core.setPluginOptions(optionsJSON: String(decoding: data, as: UTF8.self)) }
    }

    /// Keep a stale options sheet from persisting choices for a replacement.
    public func changeOption(provider: String, key: String, value: Bool, store: MagpieOptionStore) throws {
        try access.bind(provider)
        try access.perform {
            try access.write { try store.set(provider: provider, key: key, value: value) }
            let options = try store.optionsJSON(provider: provider)
            let data = try JSONSerialization.data(withJSONObject: options, options: [.sortedKeys])
            guard access.active else { throw CancellationError() }
            try core.setPluginOptions(optionsJSON: String(decoding: data, as: UTF8.self))
        }
    }

    /// Presses the account's check-in, when its plugin offers one.
    public func checkin(provider: String) throws -> MagpieCheckin {
        let json = try refreshing(provider) { try core.checkinJSON(provider: provider) }
        return try JSONDecoder().decode(MagpieCheckin.self, from: Data(json.utf8))
    }

    /// A conversation through this package.
    public func makeChat(provider: String, pollInterval: Duration = .milliseconds(40)) -> MagpieChat {
        // A turn can refresh the token mid-conversation; the chat has no store of
        // its own, so it hands the result back here.
        MagpieChat(core: core, access: access, pollInterval: pollInterval) { [weak self] in
            guard let self else { return }
            try? self.access.perform { self.persist(provider: provider) }
        }
    }

    /// A sign-in for this package's account, driven by one object the UI can
    /// hold and cancel.
    public func makeSignIn(
        provider: String,
        inputs: [String: String] = [:],
        pollInterval: Duration = .milliseconds(500)
    ) -> MagpieSignIn {
        MagpieSignIn(core: core, store: store, provider: provider, inputs: inputs, pollInterval: pollInterval,
                     access: access)
    }

    /// Runs the package's usage hook, as the package answered it.
    public func usage(provider: String) throws -> String {
        try refreshing(provider) { try core.usageJSON(provider: provider) }
    }

    /// The account's usage in the shape every provider shares, or nil when the
    /// package reports none.
    public func usageReport(provider: String) throws -> MagpieUsage? {
        let json = try refreshing(provider) { try core.usageSummaryJSON(provider: provider) }
        guard !json.isEmpty, json != "null" else { return nil }
        return try JSONDecoder().decode(MagpieUsage.self, from: Data(json.utf8))
    }

    /// Forgets an account: the package is closed and its sign-in deleted.
    public func signOut(provider: String) throws {
        try access.bind(provider)
        guard access.retire() else { throw CancellationError() }
        core.close()
        try access.commit { try store.remove(provider: provider) }
    }

    private static func encode(_ value: some Encodable) throws -> String {
        let data = try JSONEncoder().encode(value)
        guard let text = String(data: data, encoding: .utf8) else {
            throw MagpieError("a package path is not valid UTF-8")
        }
        return text
    }
}
