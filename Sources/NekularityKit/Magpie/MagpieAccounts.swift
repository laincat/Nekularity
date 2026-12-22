import Foundation

/// One row of the provider list.
public struct MagpieProviderRow: Identifiable, Sendable, Hashable {
    public var provider: String
    public var name: String
    public var version: String
    /// Whether the package's plugin declares a sign-in at all.
    public var hasSignIn: Bool
    /// Whether this device holds a sign-in for it.
    public var signedIn: Bool
    public var methods: [String]
    /// How many switches the plugin declares; zero means no options screen.
    public var optionCount: Int

    public var id: String { provider }
}

/// Shared only by handles created during one opening of one environment.
/// A switch closes admission synchronously and waits for durable writes only.
/// Slow package discovery, engine calls and polling never hold this lock.
final class MagpieOpening: @unchecked Sendable {
    private let lock = NSLock()
    private let writing = DispatchGroup()
    private var open = true

    var active: Bool { lock.withLock { open } }

    func write<T>(_ body: () throws -> T) throws -> T {
        try lock.withLock {
            guard open else { throw CancellationError() }
            writing.enter()
        }
        defer { writing.leave() }
        return try body()
    }

    func retire() -> Bool {
        lock.withLock {
            guard open else { return false }
            open = false
            return true
        }
    }

    func finishWrites() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writing.notify(queue: .global(qos: .userInitiated)) { continuation.resume() }
        }
    }
}

/// The provider list: what is installed, who is signed in, and the runner for
/// each package.
///
/// Runners are kept, not rebuilt per call: loading a package compiles it, and
/// rebuilding on every tap would make the list feel broken. They are closed when
/// a package is removed or the account signed out.
public final class MagpieAccounts: @unchecked Sendable {
    /// Builds a runner for a package's files. Core's own factory in the app; a
    /// stub in tests.
    public typealias RunnerFactory = @Sendable (String, [String: Data]) throws -> MagpieRunner
    /// A Core that is not bound to a package, used to expand archives.
    public typealias CoreFactory = @Sendable () throws -> any MagpieRunner.Core

    private let opening = MagpieOpening()
    private let packages: MagpiePackageStore
    private let auth: MagpieAuthStore
    private let makeRunner: RunnerFactory
    private let makeCore: CoreFactory?
    /// The user's choices for the plugins' own switches, when the app keeps them.
    public let options: MagpieOptionStore?
    private let lock = NSLock()
    private var slots: [String: Provider] = [:]
    private var revision = UUID()
    private var changes: [String: UUID] = [:]
    public var listRevision: UUID { lock.withLock { revision } }

    private func changed(_ provider: String) {
        let next = UUID()
        lock.withLock {
            revision = next
            changes[provider] = next
        }
    }

    public var isActive: Bool { opening.active }

    /// Old handles never become valid again, even if the switch rolls back.
    public func retire() {
        guard opening.retire() else { return }
        let providers = lock.withLock {
            revision = UUID()
            let current = Array(slots.values)
            slots.removeAll()
            return current
        }
        for provider in providers { provider.retire() }
    }

    public func finishWrites() async { await opening.finishWrites() }

    private func slot(_ id: String) throws -> Provider {
        try lock.withLock {
            guard opening.active else { throw CancellationError() }
            if let existing = slots[id] { return existing }
            let state = Provider()
            slots[id] = state
            return state
        }
    }

    /// One cold builder per provider. A mutation invalidates that builder
    /// immediately, even when its factory has not returned yet. Only metadata
    /// is accessed while the condition is locked.
    private final class Provider: @unchecked Sendable {
        private let condition = NSCondition()
        private var generation = UUID()
        private var building: UUID?
        private var changing = false
        private var retired = false
        private var cached: MagpieRunner?

        func retire() {
            condition.lock()
            retired = true
            generation = UUID()
            let previous = cached
            cached = nil
            condition.broadcast()
            condition.unlock()
            if let previous {
                DispatchQueue.global(qos: .utility).async { previous.close() }
            }
        }

        func runner(build: () throws -> MagpieRunner) throws -> MagpieRunner {
            condition.lock()
            let ticket = generation
            while !retired && ticket == generation && (changing || building != nil) { condition.wait() }
            guard !retired, ticket == generation else { condition.unlock(); throw CancellationError() }
            if let cached { condition.unlock(); return cached }
            building = ticket
            condition.unlock()
            let result = Result { try build() }
            condition.lock()
            if building == ticket { building = nil }
            let valid = generation == ticket && !changing
            if valid, case .success(let runner) = result { cached = runner }
            condition.broadcast()
            condition.unlock()
            guard valid else {
                if case .success(let runner) = result { runner.close() }
                throw CancellationError()
            }
            return try result.get()
        }

        func mutate<T>(_ work: (MagpieRunner?) throws -> T) throws -> T {
            condition.lock()
            while changing && !retired { condition.wait() }
            guard !retired else { condition.unlock(); throw CancellationError() }
            changing = true
            let previous = cached
            generation = UUID()
            building = nil
            condition.broadcast()
            condition.unlock()
            defer {
                condition.lock()
                changing = false
                condition.broadcast()
                condition.unlock()
            }
            return try work(previous)
        }

        /// Only called from the mutation owner. Release the old runner after
        /// unlocking, since even its final release may close an engine.
        func replace(with runner: MagpieRunner?) throws {
            condition.lock()
            guard !retired else { condition.unlock(); throw CancellationError() }
            let previous = cached
            cached = runner
            condition.unlock()
            if previous !== runner { previous?.close() }
        }
    }

    /// Use a dispatch worker for file, keychain and synchronous engine calls.
    /// Waiting for another provider operation must never occupy the UI actor.
    public static func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    public init(
        packages: MagpiePackageStore,
        auth: MagpieAuthStore,
        options: MagpieOptionStore? = nil,
        makeRunner: @escaping RunnerFactory,
        makeCore: CoreFactory? = nil
    ) {
        self.packages = packages
        self.auth = auth
        self.options = options?.scoped(to: opening)
        self.makeRunner = makeRunner
        self.makeCore = makeCore
    }

    /// What to show. A package whose sign-in cannot be read is listed as not
    /// signed in rather than dropped: the user installed it, and hiding it
    /// would look like the install failed.
    public func rows() throws -> [MagpieProviderRow] {
        guard isActive else { throw CancellationError() }
        let initial = listRevision
        let rows = try packages.list().map { package in
            // A stored declaration is enough for the row; only packages installed
            // before it was recorded need their runtime started again.
            if let json = package.specJSON,
               let spec = try? JSONDecoder().decode(MagpieAuthSpec.self, from: Data(json.utf8)) {
                return row(for: package, spec: spec)
            }
            let spec: MagpieAuthSpec?
            do { spec = try runner(for: package.provider).auth(provider: package.provider) }
            catch is CancellationError { throw CancellationError() }
            catch { spec = nil }
            if let encoded = declarationJSON(spec) {
                // A late legacy listing must never recreate or overwrite a package.
                try? opening.write { try packages.cacheDeclaration(encoded, matching: package) }
            }
            return row(for: package, spec: spec)
        }
        guard isActive, initial == listRevision else { throw CancellationError() }
        return rows
    }

    /// The declaration as text, for storing beside the package. `nil` when the
    /// plugin declared nothing, which is a package that cannot be a provider.
    private func declarationJSON(_ spec: MagpieAuthSpec?) -> String? {
        guard let spec, let encoded = try? JSONEncoder().encode(spec) else { return nil }
        return String(decoding: encoded, as: UTF8.self)
    }

    /// One row, from a package and whatever its plugin declared. Kept in one
    /// place so a stored declaration and a freshly evaluated one cannot produce
    /// different lists.
    private func row(for package: MagpiePackage, spec: MagpieAuthSpec?) -> MagpieProviderRow {
        // `try?` around a throwing load, then compare with nil: written this way
        // because `?? nil != nil` binds the comparison first and does not mean
        // what it looks like.
        let stored = try? auth.loadAuthJSON(provider: package.provider)
        return MagpieProviderRow(
            provider: package.provider,
            name: package.name,
            version: package.version,
            hasSignIn: (spec?.methods.isEmpty == false),
            signedIn: (stored ?? nil) != nil,
            methods: spec?.methods.map(\.label) ?? [],
            optionCount: spec?.options.count ?? 0
        )
    }

    /// The picker URL remains security-scoped for the entire synchronous read,
    /// extraction and installation on the calling worker.
    public func importPackage(at url: URL) throws {
        guard isActive else { throw CancellationError() }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            try install(folder: url)
        } else {
            try install(archive: url)
        }
    }

    /// Installs a package from an archive the user downloaded (zip or tar.gz).
    @discardableResult
    public func install(provider: String, archive: URL) throws -> MagpieProviderRow {
        guard isActive else { throw CancellationError() }
        let snapshot = lock.withLock { changes }
        return try installBound(provider: provider, files: archiveFiles(from: archive), snapshot: snapshot)
    }

    /// Installs from a folder and loads it once, so a broken package fails now
    /// rather than on the first sign-in.
    @discardableResult
    public func install(provider: String, folder: URL) throws -> MagpieProviderRow {
        guard isActive else { throw CancellationError() }
        let snapshot = lock.withLock { changes }
        return try installBound(provider: provider, files: MagpiePackageReader.files(from: folder), snapshot: snapshot)
    }

    /// Installs bytes the caller already unpacked. Also the seam the tests use:
    /// a folder and an archive both end up here.
    @discardableResult
    public func install(provider: String, files: [String: Data]) throws -> MagpieProviderRow {
        try installBound(provider: provider, files: files, snapshot: lock.withLock { changes })
    }

    private func installBound(provider: String, files: [String: Data], snapshot: [String: UUID]) throws -> MagpieProviderRow {
        guard MagpiePackageReader.looksLikePackage(files: files) else {
            throw MagpiePackageReader.Rejection("包里没有可加载的入口(需要 exports[./server]、main 或 index 文件)")
        }
        // Core is the authority on whether this package can run: it compiles the
        // package before anything is stored, so a rejected package leaves no
        // half-installed row behind.
        let state = try slot(provider)
        return try state.mutate { previous in
            guard isActive, lock.withLock({ changes[provider] == snapshot[provider] }) else { throw CancellationError() }
            // Drain already admitted writes before loading the replacement's
            // credentials. A rejected package leaves the old runtime usable.
            previous?.prepareReplacement()
            defer { previous?.finishReplacement() }
            guard isActive else { throw CancellationError() }
            let runner = try makeRunner(provider, files)
            do {
                try runner.bind(provider: provider, opening: opening)
                let spec = try validatedSpec(runner, provider: provider)
                let package = try opening.write {
                    try packages.install(provider: provider, files: files, specJSON: declarationJSON(spec))
                }
                try state.replace(with: runner)
                changed(provider)
                let installed = row(for: package, spec: spec)
                guard isActive else { throw CancellationError() }
                return installed
            } catch {
                runner.close()
                throw error
            }
        }
    }

    private func validatedSpec(_ runner: MagpieRunner, provider: String) throws -> MagpieAuthSpec {
        let spec = try runner.auth(provider: provider)
        // Two different failures, told apart: a package that loads but declares
        // no auth is a middleware or a tool, not a provider; a package that
        // declares someone else's id would send its sign-in to the wrong account.
        guard let spec else {
            throw MagpieError("这个包能加载,但没有声明 auth,不是供应商插件(中间件或工具包属于这种情况)")
        }
        // `provider` is a plain String: a package that leaves the field out
        // reaches here as an empty one, which is still a package to refuse.
        guard !spec.provider.isEmpty, spec.provider == provider else {
            let declared = spec.provider.isEmpty ? "（没有声明 provider）" : spec.provider
            throw MagpieError("这个插件声明的是 \(declared),不是 \(provider)")
        }
        return spec
    }

    /// Installs an archive without being told which provider it serves.
    @discardableResult
    public func install(archive: URL) throws -> MagpieProviderRow {
        guard isActive else { throw CancellationError() }
        let snapshot = lock.withLock { changes }
        let files = try archiveFiles(from: archive)
        return try install(files: files, provisional: archive.deletingPathExtension().lastPathComponent, snapshot: snapshot)
    }

    /// Installs from a folder without being told which provider it serves: the
    /// package's own plugin says so, and that id is what the account is stored
    /// under. Asking the user to type it would only invite a typo that looks
    /// like a broken package.
    @discardableResult
    public func install(folder: URL) throws -> MagpieProviderRow {
        guard isActive else { throw CancellationError() }
        let snapshot = lock.withLock { changes }
        return try install(files: MagpiePackageReader.files(from: folder), provisional: folder.lastPathComponent, snapshot: snapshot)
    }

    @discardableResult
    private func install(files: [String: Data], provisional: String, snapshot: [String: UUID]) throws -> MagpieProviderRow {
        guard MagpiePackageReader.looksLikePackage(files: files) else {
            throw MagpiePackageReader.Rejection("包里没有可加载的入口(需要 exports[./server]、main 或 index 文件)")
        }
        // In the app the discovery runtime receives no Keychain credentials:
        // a folder name is not evidence that the package owns that account.
        guard isActive else { throw CancellationError() }
        let runner: MagpieRunner
        if let makeCore {
            runner = MagpieRunner(core: try makeCore(), store: MemoryMagpieAuthStore())
            try runner.install(provider: provisional, files: files)
        } else {
            runner = try makeRunner(provisional, files)
        }
        let spec: MagpieAuthSpec?
        do {
            defer { runner.close() }
            spec = try runner.auth(provider: provisional)
        }
        guard let spec, !spec.provider.isEmpty else {
            throw MagpieError("这个插件没有声明 auth.provider,无法作为供应商使用")
        }
        // Bind under the actual provider's reservation and revalidate it.
        return try installBound(provider: spec.provider, files: files, snapshot: snapshot)
    }

    public func remove(provider: String) throws {
        try disconnect(provider, uninstall: true)
    }

    public func signOut(provider: String) throws {
        try disconnect(provider, uninstall: false)
    }

    private func disconnect(_ provider: String, uninstall: Bool) throws {
        let state = try slot(provider)
        try state.mutate { _ in
            try state.replace(with: nil)
            defer { changed(provider) }
            // Closing a runtime may suspend before any write starts. Once the
            // first removal begins, the entire cleanup owns one reservation.
            try opening.write {
                try auth.remove(provider: provider)
                if uninstall { try packages.remove(provider: provider) }
            }
        }
    }

    /// Expands an archive with a Core that is thrown away afterwards: extraction
    /// does not depend on a package, and closing it keeps one install from
    /// leaving a JavaScript runtime behind.
    private func archiveFiles(from archive: URL) throws -> [String: Data] {
        // An archive is read whole, so a mis-picked video would be loaded into
        // memory before Core ever sees it. Twice the extracted limit is already
        // far more than a provider package needs.
        let size = try archive.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 2 * MagpiePackageReader.maxTotalBytes else {
            throw MagpiePackageReader.Rejection("这个文件有 \(size / 1024 / 1024) MiB,不像是插件包")
        }
        let data = try Data(contentsOf: archive)
        let core = try archiveReader()
        defer { core.close() }
        return try MagpiePackageReader.files(fromArchive: data, core: core)
    }

    /// A Core whose only job is to expand an archive. Extraction does not depend
    /// on a loaded package, so this cannot disturb the runners already serving
    /// accounts; when the app did not supply one, installing from an archive says
    /// so instead of failing somewhere deeper.
    private func archiveReader() throws -> any MagpieRunner.Core {
        guard let makeCore else {
            throw MagpieError("这个构建不支持从压缩包安装,请解开后选文件夹")
        }
        return try makeCore()
    }

    /// The runner for a package, created and cached on first use.
    public func runner(for provider: String) throws -> MagpieRunner {
        try slot(provider).runner {
            guard let files = try packages.files(provider: provider) else {
                throw MagpieError("这个供应商还没有安装")
            }
            guard isActive else { throw CancellationError() }
            let runner = try makeRunner(provider, files)
            try runner.bind(provider: provider, opening: opening)
            return runner
        }
    }

    /// A sign-in for one provider, using the cached runner.
    public func makeSignIn(provider: String, inputs: [String: String] = [:]) throws -> MagpieSignIn {
        try runner(for: provider).makeSignIn(provider: provider, inputs: inputs)
    }

    public func usageJSON(provider: String) throws -> String {
        try runner(for: provider).usage(provider: provider)
    }
}
