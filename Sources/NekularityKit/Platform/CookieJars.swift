import Foundation

/// One cookie as Core's host interface describes it.
public struct WireCookie: Codable, Sendable, Hashable {
    public var name: String
    public var value: String
    /// A leading dot also matches subdomains; none means host-only.
    public var domain: String?
    public var path: String?
    /// Unix milliseconds, 0 or nil when absent.
    public var expires: Int64?
    /// Seconds, 0 or nil when absent.
    public var maxAge: Int?
    public var secure: Bool?
    public var httpOnly: Bool?

    public init(name: String, value: String, domain: String? = nil, path: String? = nil, expires: Int64? = nil,
                maxAge: Int? = nil, secure: Bool? = nil, httpOnly: Bool? = nil) {
        self.name = name; self.value = value; self.domain = domain; self.path = path
        self.expires = expires; self.maxAge = maxAge; self.secure = secure; self.httpOnly = httpOnly
    }
}

/// The partition a comic source's cookies live in.
///
/// Every request a source makes names this partition, so a restore that writes
/// anywhere else stores cookies nothing will ever send. It is spelled out once
/// here: the readers of this string used to be scattered, which is how a restore
/// could have written to the bare key and still passed its own test.
public enum CookiePartition {
    public static func comic(_ key: String) -> String { "comic:" + key }
    public static func video(_ key: String) -> String { "video:" + key }
    /// Core's `novel-js` runtime shares `comic/js`'s host HTTP bridge, so its
    /// cookies live in the `comic:<key>` partition.
    public static func novel(_ key: String) -> String { comic(key) }

    /// Whether a partition belongs to a content source rather than to one of
    /// the app's own endpoints (AI, Magpie, a service, the collection index).
    ///
    /// The prefix is spelled here, next to the functions above, because a
    /// second spelling is how a restore once wrote cookies nothing would send.
    public static func isContentSource(_ partition: String) -> Bool {
        partition.hasPrefix(comic("")) || partition.hasPrefix(video(""))
    }
}

/// Cookie jars, one per partition (`comic:<key>` for comic sources).
///
/// Sources must never see each other's cookies, so partitions are fully
/// separate. Matching follows RFC 6265: host-only versus domain cookies,
/// path prefixes, Secure, and expiry. Session cookies are kept only in
/// memory; persistent ones are saved to `file`.
public final class CookieJars: @unchecked Sendable {
    struct Stored: Codable, Hashable {
        var name: String
        var value: String
        /// Lower-case, no leading dot.
        var domain: String
        var hostOnly: Bool
        var path: String
        var secure: Bool
        var httpOnly: Bool
        /// nil for a session cookie.
        var expiresAt: Date?
    }

    private let lock = NSLock()
    private var jars: [String: [Stored]] = [:]
    private var generations: [String: Int] = [:]
    private var suspended: Set<String> = []

    func generation(_ partition: String) -> Int { lock.withLock { generations[partition] ?? 0 } }
    func accepts(_ partition: String, generation: Int) -> Bool {
        lock.withLock { ownsFile() && !suspended.contains(partition) && (generations[partition] ?? 0) == generation }
    }
    func isCurrentOwner() -> Bool { lock.withLock { ownsFile() } }
    func availability(_ enabled: Bool, partition: String, clear: Bool = false) {
        lock.withLock {
            guard ownsFile(), !preparing.contains(partition), clear || suspended.contains(partition) == enabled else { return }
            generations[partition, default: 0] += 1
            if enabled { suspended.remove(partition) } else { suspended.insert(partition) }
            if clear, let old = jars.removeValue(forKey: partition), !persistentCookies(in: old).isEmpty { persist() }
        }
    }
    private let file: URL?
    private let now: @Sendable () -> Date
    private var persistCount = 0
    private struct Removals: Codable { var prepared: Set<String> = []; var committed: Set<String> = [] }
    private var removals = Removals()
    private var preparing: Set<String> = []
    private func saveRemovals(_ value: Removals? = nil) throws {
        guard ownsFile() else { throw CocoaError(.fileWriteNoPermission) }
        guard let marker = file?.appendingPathExtension("revoked") else { return }
        let data = try JSONEncoder().encode(value ?? removals)
        if let markerWriter { try markerWriter(data, marker) }
        else { try data.write(to: marker, options: .atomic) }
    }
    private var unsafeReceipt = false
    private var ownerToken: String?
    private var ownerFenced = false
    private func ownsFile() -> Bool {
        guard let file else { return true }
        guard !ownerFenced, let ownerToken else { return false }
        return (try? String(contentsOf: file.appendingPathExtension("owner"), encoding: .utf8)) == ownerToken
    }
    private func claimFile(_ file: URL) {
        ownerToken = UUID().uuidString
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ownerToken?.write(to: file.appendingPathExtension("owner"), atomically: true, encoding: .utf8)
        } catch { ownerFenced = true }
    }
    private let writeCookies: @Sendable (Data, URL) throws -> Void
    var markerWriter: ((Data, URL) throws -> Void)?

    var diskWriteCount: Int { lock.withLock { persistCount } }

    public convenience init(file: URL?, now: @escaping @Sendable () -> Date = Date.init) {
        self.init(file: file, now: now, writer: { try $0.write(to: $1, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) })
    }

    init(file: URL?, now: @escaping @Sendable () -> Date = Date.init,
         writer: @escaping @Sendable (Data, URL) throws -> Void) {
        self.writeCookies = writer
        self.file = file
        self.now = now
        if let file { claimFile(file) }
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([String: [Stored]].self, from: data) {
            jars = saved
        }
        if let file {
            let marker = file.appendingPathExtension("revoked")
            if FileManager.default.fileExists(atPath: marker.path) {
                do {
                    let data = try Data(contentsOf: marker)
                    if let current = try? JSONDecoder().decode(Removals.self, from: data) {
                        removals = current
                    } else if let old = try? JSONDecoder().decode(Set<String>.self, from: data) {
                        _ = StoreRescue.keepCopy(of: marker)
                        removals = Removals(committed: old)
                        try? saveRemovals()
                    } else { unsafeReceipt = true; jars = [:] }
                    for partition in removals.committed { jars[partition] = nil }
                } catch { unsafeReceipt = true; jars = [:] }
            }
        }
    }

    func beginRemoval(_ partition: String) throws {
        try lock.withLock {
            guard ownsFile() else { throw CocoaError(.fileWriteNoPermission) }
            guard !unsafeReceipt else { throw CocoaError(.fileReadCorruptFile) }
            var next = removals
            next.prepared.insert(partition)
            next.committed.remove(partition)
            try saveRemovals(next)
            removals = next
            generations[partition, default: 0] += 1
            suspended.insert(partition)
            preparing.insert(partition)
        }
    }

    func finishRemoval(_ partition: String, commit: Bool) throws {
        try lock.withLock {
            guard ownsFile() else { throw CocoaError(.fileWriteNoPermission) }
            if commit {
                removals.prepared.remove(partition)
                removals.committed.insert(partition)
                preparing.remove(partition)
                jars[partition] = nil
                do { try saveRemovals() }
                catch {
                    // Old bytes may already be removed by this write; keep
                    // committed in memory either way so re-login must replace them.
                    _ = try? persistChecked()
                    throw error
                }
                try persistChecked()
            } else {
                preparing.remove(partition)
                suspended.remove(partition)
                generations[partition, default: 0] += 1
                var next = removals
                next.prepared.remove(partition)
                next.committed.remove(partition)
                try saveRemovals(next)
                removals = next
            }
        }
    }

    func reconcilePrepared(installed: Set<String>) {
        lock.withLock {
            guard ownsFile(), !unsafeReceipt else { return }
            for partition in removals.prepared where !preparing.contains(partition) {
                removals.prepared.remove(partition)
                if installed.contains(partition) { continue }
                removals.committed.insert(partition)
                jars[partition] = nil
            }
            try? saveRemovals()
        }
    }

    // MARK: Core host interface

    /// Cookies the jar would send to url.
    public func cookies(partition: String, url: URL) -> [WireCookie] {
        lock.lock(); defer { lock.unlock() }
        return matching(partition, url).map { s in
            WireCookie(name: s.name, value: s.value, domain: s.hostOnly ? s.domain : "." + s.domain, path: s.path,
                       expires: s.expiresAt.map { Int64($0.timeIntervalSince1970 * 1000) }, secure: s.secure, httpOnly: s.httpOnly)
        }
    }

    /// Stores cookies received for url.
    public func save(partition: String, url: URL, cookies: [WireCookie]) {
        save(partition: partition, url: url, cookies: cookies, generation: nil)
    }

    func save(partition: String, url: URL, cookies: [WireCookie], generation: Int?) {
        guard !cookies.isEmpty, let host = url.host()?.lowercased(), !host.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        guard ownsFile(), !suspended.contains(partition), generation == nil || generation == (generations[partition] ?? 0) else { return }
        let before = jars[partition] ?? []
        let beforePersistent = persistentCookies(in: before)
        var jar = before
        let currentTime = now()
        for cookie in cookies {
            guard let row = stored(cookie, host: host, url: url, now: currentTime) else { continue }
            let expired = row.expiresAt.map { $0 <= currentTime } ?? false
            upsert(row, expired: expired, into: &jar)
        }
        guard jar != before else { return }
        update(partition, jar: jar, receipt: removals.prepared.contains(partition) || removals.committed.contains(partition), beforePersistent: beforePersistent)
    }

    /// Removes every cookie that would be sent to url.
    public func delete(partition: String, url: URL) {
        lock.lock(); defer { lock.unlock() }
        guard ownsFile() else { return }
        let before = jars[partition] ?? []
        let beforePersistent = persistentCookies(in: before)
        let doomed = Set(matching(partition, url, ignoreSecure: true))
        guard !doomed.isEmpty else { return }
        var jar = jars[partition] ?? []
        jar.removeAll { doomed.contains($0) }
        jars[partition] = jar.isEmpty ? nil : jar
        if persistentCookies(in: jar) != beforePersistent {
            persist()
        }
    }

    /// Removes a whole partition (on uninstall or logout).
    public func clear(partition: String) {
        lock.lock(); defer { lock.unlock() }
        guard ownsFile() else { return }
        guard let removed = jars.removeValue(forKey: partition) else { return }
        if !persistentCookies(in: removed).isEmpty {
            persist()
        }
    }

    // MARK: HTTP integration

    /// The Cookie header value for url, or nil.
    public func header(partition: String, url: URL) -> String? {
        lock.lock(); defer { lock.unlock() }
        let list = matching(partition, url)
        guard !list.isEmpty else { return nil }
        return list.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    /// Stores Set-Cookie headers from a response.
    public func store(partition: String, url: URL, setCookieHeaders: [String]) {
        guard !setCookieHeaders.isEmpty else { return }
        let currentTime = now()
        let parsed = setCookieHeaders.compactMap { Self.parseSetCookie($0, now: currentTime) }
        guard !parsed.isEmpty else { return }
        save(partition: partition, url: url, cookies: parsed)
    }

    /// Writes cookies that came from a backup into one source's partition.
    ///
    /// It takes the source key, not a partition name, and adds the prefix itself:
    /// the caller then cannot pass a bare key and store cookies no request reads,
    /// which is exactly what happened the first time this was written.
    ///
    /// These are not page-set, so the domain is taken as given rather than
    /// checked against a request host: the backup is a local file the user chose
    /// to restore. Entries whose domain is not a host are skipped, and the count
    /// returned is what was actually stored.
    @discardableResult
    public func restore(source key: String, cookies: [WireCookie]) -> Int {
        (try? restoreForBackup(source: key, cookies: cookies, generation: nil).accepted) ?? 0
    }

    /// Only the removal markers covered by a committed data snapshot may be
    /// cleared on retry. A later deletion is a different generation.
    struct BackupCleanup: Sendable {
        fileprivate let owner: String
        fileprivate let generations: [String: Int]
    }

    struct BackupReceipt: Sendable {
        var accepted = 0
        var sessions = 0
        var wroteSnapshot = false
        var cleanup: BackupCleanup?
    }

    /// Throw only before committing cookie data. Once the data writer succeeds,
    /// a marker failure is reported separately and must not undo the live jar.
    func restoreForBackup(source key: String, cookies: [WireCookie], generation: Int?) throws -> BackupReceipt {
        guard !cookies.isEmpty else { return BackupReceipt() }
        let partition = CookiePartition.comic(key)
        lock.lock(); defer { lock.unlock() }
        guard ownsFile(), !unsafeReceipt, !removals.prepared.contains(partition),
              !removals.committed.contains(partition), generation == nil || generation == (generations[partition] ?? 0)
        else { throw CancellationError() }
        var accepted = Set<Stored>()
        let before = jars[partition] ?? []
        let beforePersistent = persistentCookies(in: before)
        var jar = before
        let currentTime = now()
        for c in cookies {
            let name = c.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !c.value.isEmpty else { continue }
            let raw = (c.domain ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            let hostOnly = !raw.hasPrefix(".")
            let domain = raw.hasPrefix(".") ? String(raw.dropFirst()) : raw
            guard Self.isHost(domain) else { continue }
            let path = (c.path?.isEmpty == false) ? (c.path ?? "/") : "/"
            var expiresAt: Date?
            if let ms = c.expires, ms > 0 {
                let when = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
                // Already dead: writing it would store a row the jar can never
                // send, and the count would claim a sign-in that no longer works.
                if when <= currentTime { continue }
                expiresAt = when
            }
            let row = Stored(name: name, value: c.value, domain: domain, hostOnly: hostOnly,
                             path: path.hasPrefix("/") ? path : "/" + path,
                             secure: c.secure ?? false, httpOnly: c.httpOnly ?? false, expiresAt: expiresAt)
            upsert(row, expired: false, into: &jar)
            accepted.insert(row)
        }
        let restored = jar.filter { accepted.contains($0) }
        var receipt = BackupReceipt(accepted: restored.count, sessions: restored.filter { $0.expiresAt == nil }.count)
        guard jar != before else { return receipt }
        if let file, persistentCookies(in: jar) != beforePersistent {
            var candidate = jars
            candidate[partition] = jar
            try writeSnapshot(candidate, to: file)
            receipt.wroteSnapshot = true
            jars = candidate
            let completed = removals.committed.subtracting(preparing)
            do { try clearCommitted(completed) }
            catch {
                if let ownerToken {
                    let stamps = Dictionary(uniqueKeysWithValues: completed.map { ($0, generations[$0] ?? 0) })
                    receipt.cleanup = BackupCleanup(owner: ownerToken, generations: stamps)
                }
            }
        } else {
            jars[partition] = jar
        }
        return receipt
    }

    /// Retry only the receipt file. Never replay cookies or clear a marker for
    /// a newer deletion, even when the source key has since been reused.
    func retryBackupCleanup(_ cleanup: BackupCleanup) throws {
        try lock.withLock {
            guard ownsFile(), !unsafeReceipt, ownerToken == cleanup.owner else { throw CancellationError() }
            let completed: Set<String> = removals.committed.subtracting(preparing).filter {
                cleanup.generations[$0] == (generations[$0] ?? 0)
            }
            try clearCommitted(completed)
        }
    }

    /// A domain a cookie could belong to, as opposed to junk such as `https://x`.
    static func isHost(_ domain: String) -> Bool {
        !domain.isEmpty && domain.contains(".") && !domain.contains("/")
            && !domain.contains(":") && !domain.contains(" ")
    }

    /// Copies cookies from a WebView after a challenge (cf_clearance).
    public func importCookies(partition: String, _ cookies: [HTTPCookie]) {
        _ = importCookies(partition: partition, cookies, generation: generation(partition))
    }

    func importCookies(partition: String, _ cookies: [HTTPCookie], generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard ownsFile(), !suspended.contains(partition), generation == (generations[partition] ?? 0) else { return false }
        let before = jars[partition] ?? []
        let beforePersistent = persistentCookies(in: before)
        var jar = before
        let currentTime = now()
        for c in cookies {
            let domain = c.domain.lowercased()
            let s = Stored(name: c.name, value: c.value, domain: domain.hasPrefix(".") ? String(domain.dropFirst()) : domain,
                           hostOnly: !domain.hasPrefix("."), path: c.path.isEmpty ? "/" : c.path,
                           secure: c.isSecure, httpOnly: c.isHTTPOnly, expiresAt: c.expiresDate)
            let expired = s.expiresAt.map { $0 <= currentTime } ?? false
            upsert(s, expired: expired, into: &jar)
        }
        guard jar != before else { return true }
        return update(partition, jar: jar, receipt: removals.prepared.contains(partition) || removals.committed.contains(partition), beforePersistent: beforePersistent)
    }

    // MARK: Internals; callers hold the lock.

    private func upsert(_ row: Stored, expired: Bool, into jar: inout [Stored]) {
        if let index = jar.firstIndex(where: { $0.name == row.name && $0.domain == row.domain && $0.path == row.path }) {
            if expired {
                jar.remove(at: index)
            } else if jar[index] != row {
                jar[index] = row
            }
        } else if !expired {
            jar.append(row)
        }
    }

    private func persistentCookies(in jar: [Stored]) -> [Stored] {
        jar.filter { $0.expiresAt != nil }
    }

    private func stored(_ c: WireCookie, host: String, url: URL, now currentTime: Date) -> Stored? {
        guard !c.name.isEmpty else { return nil }
        var domain = host
        var hostOnly = true
        if let d = c.domain?.lowercased().trimmingCharacters(in: .whitespaces), !d.isEmpty {
            let bare = d.hasPrefix(".") ? String(d.dropFirst()) : d
            // A page may only set cookies for its own host or a parent
            // domain, and never for a bare IP's parent.
            guard host == bare || (host.hasSuffix("." + bare) && !Self.isIP(host) && bare.contains(".")) else { return nil }
            domain = bare
            // Core marks domain cookies with a leading dot; without one the
            // cookie is host-only.
            hostOnly = !d.hasPrefix(".")
        }
        var path = c.path ?? ""
        if !path.hasPrefix("/") { path = Self.defaultPath(url) }
        var expiresAt: Date?
        if let m = c.maxAge, m != 0 { expiresAt = currentTime.addingTimeInterval(TimeInterval(m)) }
        else if let e = c.expires, e != 0 { expiresAt = Date(timeIntervalSince1970: TimeInterval(e) / 1000) }
        return Stored(name: c.name, value: c.value, domain: domain, hostOnly: hostOnly, path: path,
                      secure: c.secure ?? false, httpOnly: c.httpOnly ?? false, expiresAt: expiresAt)
    }

    private func matching(_ partition: String, _ url: URL, ignoreSecure: Bool = false) -> [Stored] {
        guard !suspended.contains(partition), let host = url.host()?.lowercased() else { return [] }
        let path = url.path().isEmpty ? "/" : url.path()
        let secure = url.scheme?.lowercased() == "https"
        let t = now()
        var jar = jars[partition] ?? []
        let before = jar.count
        jar.removeAll { ($0.expiresAt.map { $0 <= t }) ?? false }
        if jar.count != before { jars[partition] = jar }
        return jar.filter { c in
            let domainOK = c.hostOnly ? host == c.domain : (host == c.domain || host.hasSuffix("." + c.domain))
            return domainOK && Self.pathMatches(path, c.path) && (ignoreSecure || !c.secure || secure)
        }
        // Longer paths first, as RFC 6265 recommends.
        .sorted { $0.path.count > $1.path.count }
    }

    @discardableResult
    private func update(_ partition: String, jar: [Stored], receipt: Bool, beforePersistent: [Stored]) -> Bool {
        let before = jars[partition]
        let nextJar: [Stored]? = jar.isEmpty ? nil : jar
        guard before != nextJar else { return true }
        let candidate = nextJar ?? []
        let persistent = persistentCookies(in: candidate)
        do {
            if receipt || persistent != persistentCookies(in: before ?? []) {
                // Replace persisted bytes (including removing old persistent rows)
                // before clearing the revocation that hides them from restart.
                jars[partition] = nextJar
                if receipt { preparing.insert(partition) }
                defer { preparing.remove(partition) }
                try persistChecked()
            } else { jars[partition] = nextJar }
            if receipt {
                var next = removals
                next.prepared.remove(partition)
                next.committed.remove(partition)
                try saveRemovals(next)
                removals = next
            }
            return true
        } catch {
            jars[partition] = before
            return false
        }
    }

    private func persist() { try? persistChecked() }

    private func persistChecked() throws {
        guard let file else { return }
        try writeSnapshot(jars, to: file)
        try clearCommitted(removals.committed.subtracting(preparing))
    }

    private func writeSnapshot(_ snapshot: [String: [Stored]], to file: URL) throws {
        guard !unsafeReceipt else { throw CocoaError(.fileReadCorruptFile) }
        guard ownsFile() else { throw CocoaError(.fileWriteNoPermission) }
        let persistent = snapshot.mapValues { $0.filter { $0.expiresAt != nil } }.filter { !$0.value.isEmpty }
        try writeCookies(JSONEncoder().encode(persistent), file)
        persistCount += 1
    }

    private func clearCommitted(_ completed: Set<String>) throws {
        guard !completed.isEmpty else { return }
        var next = removals
        next.committed.subtract(completed)
        try saveRemovals(next)
        removals = next
    }

    static func pathMatches(_ request: String, _ cookie: String) -> Bool {
        if request == cookie { return true }
        guard request.hasPrefix(cookie) else { return false }
        return cookie.hasSuffix("/") || request.dropFirst(cookie.count).first == "/"
    }

    static func defaultPath(_ url: URL) -> String {
        let p = url.path()
        guard p.hasPrefix("/"), let i = p.lastIndex(of: "/"), i != p.startIndex else { return "/" }
        return String(p[..<i])
    }

    static func isIP(_ host: String) -> Bool {
        host.contains(":") || host.split(separator: ".").allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    /// Parses one Set-Cookie header.
    static func parseSetCookie(_ header: String, now: Date) -> WireCookie? {
        let parts = header.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, let eq = first.firstIndex(of: "=") else { return nil }
        var c = WireCookie(name: String(first[..<eq]).trimmingCharacters(in: .whitespaces),
                           value: String(first[first.index(after: eq)...]).trimmingCharacters(in: .whitespaces))
        guard !c.name.isEmpty else { return nil }
        for attr in parts.dropFirst() {
            let kv = attr.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let k = kv[0].lowercased()
            let v = kv.count > 1 ? kv[1] : ""
            switch k {
            case "domain": if !v.isEmpty { c.domain = "." + (v.hasPrefix(".") ? String(v.dropFirst()) : v) }
            case "path": c.path = v
            case "max-age": if let n = Int(v) { c.maxAge = n <= 0 ? -1 : n }
            case "expires": if let d = httpDate(v) { c.expires = Int64(d.timeIntervalSince1970 * 1000) }
            case "secure": c.secure = true
            case "httponly": c.httpOnly = true
            default: break
            }
        }
        if c.maxAge == -1 { c.maxAge = nil; c.expires = 1 } // in the past: delete
        return c
    }

    static func httpDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE, dd-MMM-yyyy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
