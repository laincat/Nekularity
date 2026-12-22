import CryptoKit
import Foundation
import Observation

/// The synchronous operations below always run on CoreService's background
/// queue. The structured runner already has call-ID cancellation of its own.
struct ServiceOperations: Sendable {
    var list: @Sendable (String) throws -> [ServiceRecord] = { try CoreService.list(dataDir: $0) }
    var install: @Sendable (String, String, String, Data) throws -> ServiceRecord = {
        try CoreService.install(dataDir: $0, origin: $1, digest: $2, archive: $3)
    }
    var remove: @Sendable (String, String) throws -> Void = { try CoreService.remove(dataDir: $0, id: $1) }
    var forget: @Sendable (String) -> Void = { CoreService.forget(dataDir: $0) }
    var describe: @Sendable (CoreHost, String, ServiceRecord, [String]) throws -> [ServiceMethod] = {
        host, directory, record, granted in
        guard try CoreService.manifest(dataDir: directory, id: record.id) == record else { throw CancellationError() }
        return try CoreService.describe(host: host, dataDir: directory, id: record.id, granted: granted)
    }
    typealias Arguments = [String: String]
    var call: @Sendable (CoreHost, String, ServiceRecord, String, String, [String], Arguments) throws -> String = {
        host, directory, record, method, payload, granted, secrets in
        guard try CoreService.manifest(dataDir: directory, id: record.id) == record else { throw CancellationError() }
        return try CoreService.call(host: host, dataDir: directory, id: record.id, method: method,
                                    payload: payload, granted: granted, secrets: secrets)
    }
    var structured: @Sendable (CoreHost, String, ServiceRecord, String, String, [String], Arguments) async throws -> String = {
        try await CoreService.callStructured(host: $0, dataDir: $1, record: $2, method: $3,
                                             payload: $4, granted: $5, secrets: $6)
    }
}

/// The installed packages and foreground results of one environment.
@MainActor
@Observable
public final class ServiceStore {
    public private(set) var records: [ServiceRecord] = []
    public private(set) var error: String?
    public private(set) var installing = false
    public private(set) var removing: String?

    public struct RunResult: Sendable, Equatable {
        public var id: String
        public var method: String
        public var text: String
        public var ok: Bool
    }

    public private(set) var running: String?
    public private(set) var methods: [ServiceMethod] = []
    public private(set) var methodsFor: String?
    public private(set) var describing: String?
    public private(set) var run: RunResult?

    private let directory: URL
    private let defaults: UserDefaults
    private let host: CoreHost?
    private let operations: ServiceOperations
    public let accounts: ServiceAccounts

    // A reopened profile may still have a non-cancellable call finishing in
    // its old store. Keep only outstanding reservations, scoped by directory.
    // Installation can replace any ID and forget() invalidates the directory.
    private static var calls: [String: Set<String>] = [:]
    private static var mutations: Set<String> = []
    @ObservationIgnored private var active = true
    @ObservationIgnored private var opening = UUID()
    @ObservationIgnored private var listing = UUID()
    @ObservationIgnored private var packageRevision = UUID()
    @ObservationIgnored private var descriptionID = UUID()
    @ObservationIgnored private var runID = UUID()
    @ObservationIgnored private var grants: [String: UUID] = [:]
    @ObservationIgnored private var switchIntent: UUID?
    @ObservationIgnored private var switchWait: (operation: UUID, reply: CheckedContinuation<Void, Error>)?

    public convenience init(directory: URL, host: CoreHost? = nil,
                            accounts: ServiceAccounts = MemoryServiceAccounts(), defaults: UserDefaults = .standard) {
        self.init(directory: directory, host: host, accounts: accounts, defaults: defaults, operations: ServiceOperations())
    }

    init(directory: URL, host: CoreHost? = nil, accounts: ServiceAccounts = MemoryServiceAccounts(),
         defaults: UserDefaults = .standard, operations: ServiceOperations) {
        self.directory = directory
        self.host = host
        self.accounts = accounts
        self.defaults = defaults
        self.operations = operations
    }

    public var dataDir: String { directory.path(percentEncoded: false) }

    /// Wait for the exact write that was in flight when the user selected a
    /// profile. Cancelling this task never cancels the independent writer.
    public func prepareForSwitch(valid: @MainActor () -> Bool,
                                 waiting: @MainActor (Bool) -> Void) async throws {
        try Task.checkCancellation()
        guard active, switchIntent == nil else { throw CancellationError() }
        guard valid() else { throw CoreError("目标环境已不可用，请重新选择。") }
        if installing || removing != nil {
            let intent = UUID()
            let operation = packageRevision, generation = opening
            switchIntent = intent
            defer {
                switchIntent = nil
                waiting(false)
            }
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
                    guard !Task.isCancelled else { reply.resume(throwing: CancellationError()); return }
                    switchWait = (operation, reply)
                    waiting(true)
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    guard let self, self.switchIntent == intent, let pending = self.switchWait else { return }
                    self.switchWait = nil
                    pending.reply.resume(throwing: CancellationError())
                }
            }
            try Task.checkCancellation()
            guard current(generation), packageRevision == operation else { throw CancellationError() }
            guard valid() else { throw CoreError("目标环境已不可用，请重新选择。") }
        }
        // On the main actor no new mutation can enter between this check and
        // closing admission for the actual environment switch.
        suspendForSwitch()
    }

    private func finishMutation(_ failure: String?) {
        installing = false
        removing = nil
        Self.mutations.remove(dataDir)
        guard let pending = switchWait, pending.operation == packageRevision else { return }
        switchWait = nil
        if let failure { pending.reply.resume(throwing: CoreError(failure)) }
        else { pending.reply.resume() }
    }

    /// Stop publication immediately. Already dispatched package writes still
    /// finish their cleanup before releasing the directory reservation.
    public func suspendForSwitch() {
        active = false
        opening = UUID()
        running = nil
        describing = nil
    }

    public func resumeAfterFailedSwitch() { active = true }

    private func current(_ generation: UUID) -> Bool {
        active && opening == generation && !Task.isCancelled
    }

    private func reserveCall(_ id: String) -> Bool {
        guard active, !Task.isCancelled, !Self.mutations.contains(dataDir) else { return false }
        return Self.calls[dataDir, default: []].insert(id).inserted
    }

    private func releaseCall(_ id: String) {
        Self.calls[dataDir]?.remove(id)
        if Self.calls[dataDir]?.isEmpty == true { Self.calls[dataDir] = nil }
    }

    private func reserveMutation() -> Bool {
        guard active, !Task.isCancelled, switchIntent == nil, Self.calls[dataDir] == nil,
              Self.mutations.insert(dataDir).inserted else { return false }
        listing = UUID()
        packageRevision = UUID()
        return true
    }

    public func offeredMethods(for id: String) -> [ServiceMethod] {
        methodsFor == id ? methods : []
    }

    public func allowsStructuredAccess(_ record: ServiceRecord) -> Bool {
        guard active, let digest = record.sha256 else { return false }
        return defaults.string(forKey: accessKey(record.id)) == digest
    }

    public func setStructuredAccess(_ allowed: Bool, for record: ServiceRecord) {
        guard active, !allowed || !Self.mutations.contains(dataDir) else { return }
        grants[record.id] = UUID()
        defaults.set(allowed ? record.sha256 : nil, forKey: accessKey(record.id))
    }

    private func accessKey(_ id: String) -> String { "serviceAccess.\(dataDir).\(id)" }

    public func makeBridge(requireAuthorization: Bool = true) -> ServicePackageBridge {
        ServicePackageBridge(accounts: accounts, find: { [self] id in
            try await installed(id, requireAuthorization: requireAuthorization)
        }, grants: { [self] record in
            await allowsStructuredAccess(record) ? ["network", "secrets"] : []
        }, run: { [self] record, method, payload, granted, secrets in
            try await runStructured(record, method: method, payload: payload, granted: granted, secrets: secrets)
        })
    }

    private func installed(_ id: String, requireAuthorization: Bool) async throws -> ServiceRecord? {
        let generation = opening, revision = packageRevision
        guard current(generation), !Self.mutations.contains(dataDir) else { throw CancellationError() }
        let rows: [ServiceRecord]
        do { rows = try await readList() }
        catch {
            guard current(generation), revision == packageRevision else { throw CancellationError() }
            throw error
        }
        guard current(generation), revision == packageRevision, !Self.mutations.contains(dataDir) else { throw CancellationError() }
        guard let found = rows.first(where: { $0.id == id }), !requireAuthorization || allowsStructuredAccess(found) else { return nil }
        return found
    }

    private func runStructured(_ record: ServiceRecord, method: String, payload: String,
                               granted: [String], secrets: [String: String]) async throws -> String {
        let generation = opening
        guard current(generation) else { throw CancellationError() }
        guard let host, allowsStructuredAccess(record), reserveCall(record.id) else {
            throw ServiceBridgeError.executionFailed(service: record.id, method: method)
        }
        defer { releaseCall(record.id) }
        let grant = grants[record.id]
        let result: Result<String, Error>
        do {
            result = .success(try await operations.structured(host, dataDir, record, method, payload, granted, secrets))
        } catch { result = .failure(error) }
        guard current(generation), grants[record.id] == grant, allowsStructuredAccess(record) else { throw CancellationError() }
        return try result.get()
    }

    private func readList() async throws -> [ServiceRecord] {
        try await CoreService.background { [operations, dataDir] in try operations.list(dataDir) }
    }

    public func reload() async {
        guard active, !Task.isCancelled, !Self.mutations.contains(dataDir) else { return }
        let generation = opening, request = UUID()
        listing = request
        do {
            let rows = try await readList()
            guard current(generation), listing == request else { return }
            records = rows
            error = nil
        } catch {
            guard current(generation), listing == request, !(error is CancellationError) else { return }
            records = []
            self.error = Self.wording(for: error)
        }
    }

    /// Preserve the mutation's error even if the following list refresh succeeds.
    private func refreshAfterMutation(_ message: String?, generation: UUID) async -> String? {
        do {
            let rows = try await readList()
            if active, opening == generation {
                records = rows
                error = message
            }
            return message
        } catch {
            let failure = message ?? Self.wording(for: error)
            if active, opening == generation { self.error = failure }
            return failure
        }
    }

    public func install(from url: URL) async {
        guard active, !Task.isCancelled else { return }
        guard reserveMutation() else { error = "服务包正在使用，请稍后再安装"; return }
        let generation = opening
        installing = true
        var message: String?
        defer { finishMutation(message) }
        do {
            let installed = try await CoreService.background { [operations, dataDir] in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let archive = try Data(contentsOf: url)
                return try operations.install(dataDir, url.lastPathComponent, Self.digest(of: archive), archive)
            }
            if active, opening == generation { invalidateResults(for: installed.id) }
        } catch { message = Self.wording(for: error) }
        message = await refreshAfterMutation(message, generation: generation)
    }

    public func remove(_ id: String) async {
        guard active, !Task.isCancelled else { return }
        guard reserveMutation() else { error = "服务包正在使用，请稍后再移除"; return }
        let generation = opening
        removing = id
        var message: String?
        defer { finishMutation(message) }
        do {
            try await CoreService.background { [operations, dataDir] in try operations.remove(dataDir, id) }
            defaults.removeObject(forKey: accessKey(id))
            if active, opening == generation { invalidateResults(for: id) }
            // After Core commits removal, cancellation must not skip account
            // cleanup or leave a cached runtime for a later installation.
            do {
                try await CoreService.background { [operations, accounts, dataDir] in
                    defer { operations.forget(dataDir) }
                    try accounts.removeAll(service: id)
                }
            } catch { message = "服务包已移除，但未能清除该服务的账号值。" }
        } catch { message = Self.wording(for: error) }
        message = await refreshAfterMutation(message, generation: generation)
    }

    private func invalidateResults(for id: String) {
        if methodsFor == id { methods = []; methodsFor = nil }
        if run?.id == id { run = nil }
    }

    /// A missing description still offers the existing ping fallback. An
    /// obsolete completion must not open a sheet for a different package.
    @discardableResult
    public func describe(_ record: ServiceRecord, granted: [String] = []) async -> Bool {
        guard reserveCall(record.id) else { return false }
        let generation = opening, request = UUID()
        descriptionID = request
        describing = record.id
        defer {
            releaseCall(record.id)
            if descriptionID == request { describing = nil }
        }
        let found: [ServiceMethod]
        if let host {
            do {
                found = try await CoreService.background { [operations, dataDir] in
                    try operations.describe(host, dataDir, record, granted)
                }
            } catch is CancellationError { return false }
            catch { found = [] }
        } else { found = [] }
        guard current(generation), descriptionID == request else { return false }
        methods = found
        methodsFor = record.id
        return true
    }

    public func call(_ record: ServiceRecord, method: String, payload: String = "null",
                     granted: [String]) async {
        guard reserveCall(record.id) else { return }
        let generation = opening, request = UUID()
        runID = request
        running = record.id
        defer {
            releaseCall(record.id)
            if runID == request { running = nil }
        }
        guard let host else {
            run = RunResult(id: record.id, method: method, text: "没有宿主，无法运行服务", ok: false)
            return
        }
        do {
            let text = try await CoreService.background { [operations, accounts, dataDir] in
                let secrets = (try? accounts.values(service: record.id)) ?? [:]
                return try operations.call(host, dataDir, record, method, payload, granted, secrets)
            }
            guard current(generation), runID == request else { return }
            run = RunResult(id: record.id, method: method, text: text, ok: true)
        } catch {
            guard current(generation), runID == request, !(error is CancellationError) else { return }
            let message = (error as? CoreServiceError)?.errorDescription ?? error.localizedDescription
            run = RunResult(id: record.id, method: method, text: message, ok: false)
        }
    }

    public nonisolated static func digest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func wording(for error: Error) -> String {
        if let service = error as? CoreServiceError {
            switch service {
            case .core(let message): return "服务包未被接受：\(message)"
            case .unreadable(let what): return "无法解析\(what)"
            }
        }
        return "操作失败：\(error.localizedDescription)"
    }
}
