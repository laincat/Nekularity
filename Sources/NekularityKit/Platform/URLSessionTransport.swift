import Foundation

/// Sends Core's HTTP requests with URLSession.
///
/// Cookies never go through `HTTPCookieStorage`: the shared store would mix
/// partitions. The session is ephemeral with cookie handling off; the
/// transport adds the partition's Cookie header itself and stores every
/// Set-Cookie, including those on redirect hops.
public final class URLSessionTransport: NSObject, @unchecked Sendable {
    public struct Request: Sendable {
        public var id: Int64
        public var method: String
        public var url: URL
        public var headers: [String: [String]]
        public var body: Data?
        public var useCookies: Bool
        public var partition: String
        var generation: Int? = nil
    }

    public struct Response: Sendable {
        public var status: Int
        public var headers: [String: [String]]
        public var body: Data
        public var finalURL: URL
    }

    private let cookies: CookieJars
    private let defaultUserAgent: String
    /// Responses larger than this fail instead of exhausting memory.
    public var maxBodyBytes = 64 << 20

    private let delegate = TransportDelegate()
    private var session: URLSession!

    private let lock = NSLock()
    private var tasks: [Int64: URLSessionTask] = [:]
    /// Ids cancelled before their task existed. A cancel that arrives while the
    /// call is still being queued must not be forgotten: the request would then
    /// run for a user who already gave up.
    private var cancelledEarly: Set<Int64> = []
    /// The scheme each partition last used, so a source that serves its pages
    /// over http keeps its images over http too. A scheme-relative image
    /// address inherits this, as RFC 3986 says it inherits the page's.
    private var partitionSchemes: [String: String] = [:]

    /// `configuration` exists for tests: a stub protocol cannot be installed into a
    /// session this type builds itself, and the cookie and cancellation rules are
    /// exactly what is worth testing.
    public init(cookies: CookieJars, defaultUserAgent: String, timeout: TimeInterval = 30,
                configuration: URLSessionConfiguration? = nil) {
        self.cookies = cookies
        self.defaultUserAgent = defaultUserAgent
        super.init()
        let config = configuration ?? URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        // A caller-supplied configuration keeps its protocol classes but not its
        // cookie policy: mixing partitions is the thing this type exists to prevent.
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 4
        config.waitsForConnectivity = false
        // The delegate is a separate object that points back here weakly:
        // URLSession keeps its delegate alive, so a session built with
        // `delegate: self` would keep this transport (and its cookies and
        // buffers) alive for the life of the process.
        delegate.owner = self
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        // Ends the delegate's retain and closes every open connection instead of
        // letting them run on with nobody reading.
        session.invalidateAndCancel()
    }

    /// Sends a request and waits for the whole body.
    public func send(_ r: Request) async throws -> Response {
        try await perform(r, onChunk: nil)
    }

    /// Sends a request and hands each piece of the body over as it arrives.
    ///
    /// Same request path, same cookies, same cancellation and the same size
    /// limit as `send`; the difference is that `onChunk` is called on the
    /// delegate queue for every piece, before the reply is done. Streaming
    /// enforces the cumulative byte limit without retaining a second full copy
    /// in `Response.body` (which is returned empty).
    /// `onResponse` receives accepted final headers with an empty body before
    /// any body callback, including HTTP error statuses.
    ///
    /// `stopAfterHead` is asked about the response head alone. When it says
    /// yes, the transfer is stopped there: the body is never read. That is what
    /// a rejected request needs - a provider that answers `401` and then holds
    /// the connection open must not keep the caller waiting for a body that
    /// will never come.
    public func sendStreaming(_ r: Request,
                              onResponse: (@Sendable (Response) -> Void)? = nil,
                              stopAfterHead: (@Sendable (Response) -> Bool)? = nil,
                              onChunk: @escaping @Sendable (Data) -> Void) async throws -> Response {
        try await perform(r, onResponse: onResponse, stopAfterHead: stopAfterHead, onChunk: onChunk)
    }

    func sourceAvailability(_ enabled: Bool, partition: String, clear: Bool = false) {
        cookies.availability(enabled, partition: partition, clear: clear)
        if !enabled {
            lock.withLock { partitionSchemes[partition] = nil }
            delegate.cancelInvalidated(partition)
        }
    }

    private func perform(_ r: Request, onResponse: (@Sendable (Response) -> Void)? = nil,
                         stopAfterHead: (@Sendable (Response) -> Bool)? = nil,
                         onChunk: (@Sendable (Data) -> Void)?) async throws -> Response {
        let generation = r.generation ?? cookies.generation(r.partition)
        guard cookies.accepts(r.partition, generation: generation) else { throw CancellationError() }
        if takeEarlyCancellation(r.id) {
            throw CoreError("request cancelled before it started")
        }
        // ATS permits local networking and one declared source host; this is the
        // app's own rule, so a public http address is refused before a socket is
        // opened even where ATS would let it through (for example a simulator
        // with a debug configuration).
        guard CleartextPolicy.allows(r.url, partition: r.partition) else {
            throw CoreError("cleartext http is not allowed for this request (\(r.url.host ?? ""))")
        }
        var req = URLRequest(url: r.url)
        req.httpMethod = r.method
        req.httpBody = r.body
        var manual: [String: [String]] = [:]
        for (k, values) in r.headers where k.caseInsensitiveCompare("Cookie") != .orderedSame {
            // URLRequest joins repeated headers with commas.
            req.setValue(values.joined(separator: ", "), forHTTPHeaderField: k)
            manual[k] = values
        }
        if req.value(forHTTPHeaderField: "User-Agent") == nil {
            req.setValue(defaultUserAgent, forHTTPHeaderField: "User-Agent")
        }
        let manualCookie = r.headers.first { $0.key.caseInsensitiveCompare("Cookie") == .orderedSame }?.value.joined(separator: "; ")
        var cookieHeader = manualCookie
        if r.useCookies, let stored = cookies.header(partition: r.partition, url: r.url) {
            cookieHeader = [cookieHeader, stored].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "; ")
        }
        if let cookieHeader, !cookieHeader.isEmpty { req.setValue(cookieHeader, forHTTPHeaderField: "Cookie") }

        let state = TaskState(limit: maxBodyBytes, partition: r.partition, useCookies: r.useCookies,
                              manualHeaders: manual, manualCookie: manualCookie,
                              cookies: cookies, origin: r.url, generation: generation, onResponse: onResponse,
                              stopAfterHead: stopAfterHead, onChunk: onChunk)
        // A failure, size refusal or cancellation used to skip both cleanup
        // lines below; the delegate then kept the state (and its body/chunk
        // closure) for the process lifetime.
        defer { release(r.id, state: state) }
        let (data, http): (Data, HTTPURLResponse) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { k in
                state.attach(k)
                // A task cancelled before this point already resumed the
                // continuation. Do not create or resume a URLSession task for it.
                if state.isCancelled { return }
                let task = session.dataTask(with: req)
                state.task = task
                delegate.register(task: task, state: state)
                lock.lock()
                if cancelledEarly.remove(r.id) != nil {
                    lock.unlock()
                    state.cancel()
                    task.cancel()
                    return
                }
                tasks[r.id] = task
                lock.unlock()
                // Cancellation can land between attach and resume. The task is
                // still suspended here, so cancelling it prevents any bytes.
                if state.isCancelled || !state.isCurrent {
                    state.cancel()
                    task.cancel()
                    return
                }
                task.resume()
            }
        } onCancel: {
            state.cancel()
        }

        var headers: [String: [String]] = [:]
        for (k, v) in http.allHeaderFields {
            guard let k = k as? String, let v = v as? String else { continue }
            headers[k, default: []].append(v)
        }
        let finalURL = http.url ?? r.url
        if r.useCookies {
            let received = Self.responseCookies(http)
            if !received.isEmpty {
                cookies.save(partition: r.partition, url: finalURL, cookies: received, generation: generation)
            }
        }
        guard state.isCurrent else { throw CancellationError() }
        rememberScheme(partition: r.partition, url: finalURL)
        return Response(status: http.statusCode, headers: headers, body: data, finalURL: finalURL)
    }

    /// Remembers the scheme a partition used, so a scheme-relative address
    /// can inherit it.
    private func rememberScheme(partition: String, url: URL) {
        guard !partition.isEmpty, let scheme = url.scheme, scheme == "http" || scheme == "https" else { return }
        lock.withLock { partitionSchemes[partition] = scheme }
    }

    /// The scheme a partition last used, or "" when it has not asked for
    /// anything yet.
    public func scheme(partition: String) -> String {
        lock.withLock { partitionSchemes[partition] ?? "" }
    }

    /// Removes only this request's entries. A reused id may already name a new
    /// task, so identity is checked before the map is changed.
    private func release(_ id: Int64, state: TaskState) {
        lock.lock()
        if let task = tasks[id], task === state.task {
            tasks[id] = nil
        }
        lock.unlock()
        delegate.forget(state)
    }

    /// Aborts request id (Core no longer waits for it).
    ///
    /// A cancel that arrives before the task is registered is remembered until
    /// the send starts, so that request is never sent at all.
    public func cancel(id: Int64) {
        let task: URLSessionTask? = lock.withLock {
            if let t = tasks[id] { return t }
            cancelledEarly.insert(id)
            return nil
        }
        task?.cancel()
    }

    private func takeEarlyCancellation(_ id: Int64) -> Bool {
        lock.withLock { cancelledEarly.remove(id) != nil }
    }

    /// Extracts cookies directly from `HTTPURLResponse` without formatting and
    /// reparsing `Set-Cookie` strings. Skips work completely when the response
    /// carries no `Set-Cookie` header.
    static func responseCookies(_ http: HTTPURLResponse) -> [WireCookie] {
        guard let url = http.url else { return [] }
        var fields: [String: String] = [:]
        var hasSetCookie = false
        for (key, value) in http.allHeaderFields {
            guard let name = key as? String, let text = value as? String else { continue }
            if name.caseInsensitiveCompare("Set-Cookie") == .orderedSame {
                hasSetCookie = true
                fields[name] = text
            }
        }
        guard hasSetCookie else { return [] }
        return HTTPCookie.cookies(withResponseHeaderFields: fields, for: url).map { cookie in
            var expires: Int64?
            if let date = cookie.expiresDate {
                let ms = Int64((date.timeIntervalSince1970 * 1000).rounded())
                expires = ms <= 0 ? 1 : ms
            }
            return WireCookie(
                name: cookie.name,
                value: cookie.value,
                domain: cookie.domain.hasPrefix(".") ? cookie.domain : nil,
                path: cookie.path.isEmpty ? nil : cookie.path,
                expires: expires,
                maxAge: nil,
                secure: cookie.isSecure ? true : nil,
                httpOnly: cookie.isHTTPOnly ? true : nil
            )
        }
    }
}

/// Header names that carry a credential. They are the caller's, not the jar's, so
/// they must not follow a redirect to another origin.
let credentialHeaderNames: Set<String> = [
    "authorization", "proxy-authorization", "cookie", "x-api-key", "api-key",
    "x-auth-token", "x-access-token", "x-goog-api-key",
]

/// The session delegate.
///
/// It owns the per-request state, so a transport that goes away cannot strand a
/// continuation: the delegate keeps only a weak reference back to the transport,
/// and finishes requests with an error when there is no owner left.
///
/// Being the data delegate is what makes the size limit real: Foundation hands
/// the body over in pieces, and a piece that would cross the limit stops the
/// transfer instead of being buffered first.
final class TransportDelegate: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    weak var owner: URLSessionTransport?

    private let lock = NSLock()
    private var states: [Int: TaskState] = [:]

    func cancelInvalidated(_ partition: String) {
        let matching = lock.withLock { states.values.filter { $0.partition == partition } }
        for state in matching where !state.isCurrent { state.cancel() }
    }

    func register(task: URLSessionTask, state: TaskState) {
        lock.withLock { states[task.taskIdentifier] = state }
    }

    func forget(_ state: TaskState) {
        let key: Int? = lock.withLock {
            states.first { $0.value === state }?.key
        }
        if let key { lock.withLock { states[key] = nil } }
    }

    private func state(for task: URLSessionTask) -> TaskState? {
        lock.withLock { states[task.taskIdentifier] }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let state = state(for: dataTask) else { completionHandler(.cancel); return }
        guard let http = response as? HTTPURLResponse else {
            state.finish(.failure(CoreError("not an HTTP response")))
            completionHandler(.cancel)
            return
        }
        // A declared length over the limit is refused before a byte is read.
        if response.expectedContentLength > Int64(state.limit) {
            state.finish(.failure(CoreError("response larger than \(state.limit) bytes")))
            completionHandler(.cancel)
            return
        }
        switch state.received(http) {
        case .stop:
            // The caller wanted the head only. The body is left unread, so a
            // provider that holds the connection open after a rejection cannot
            // keep the caller waiting.
            completionHandler(.cancel)
            return
        case .read:
            break
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let state = state(for: dataTask) else { return }
        if !state.append(data) {
            // Crossing the limit cancels the transfer here; the completion
            // handler then reports it, so the server cannot push the rest.
            state.finish(.failure(CoreError("response larger than \(state.limit) bytes")))
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let state = state(for: task), let final = task.currentRequest?.url ?? task.response?.url else { return }
        if let error {
            // A transfer stopped on purpose after the head is not a failure:
            // the caller asked for the head only and got it.
            if state.stoppedAfterHead {
                state.finish(.success(final))
                return
            }
            state.finish(.failure(error))
        } else if state.isFinished {
            // Already reported, for example when the size limit stopped it.
        } else {
            state.finish(.success(final))
        }
    }

    /// Keeps cookies set on redirect hops, and decides which caller headers may
    /// travel on.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let state = state(for: task), state.isCurrent else { return nil }
        let from = response.url ?? task.currentRequest?.url ?? state.origin
        state.storeHopCookies(from: from, response: response)
        let next = state.redirected(request)
        return state.isCurrent ? next : nil
    }
}

extension TaskState {
    /// The headers a redirect may carry.
    ///
    /// Same origin is the same server, so the caller's headers still apply there.
    /// Another origin is a different server: the caller's credential headers stay
    /// behind, and `Cookie` is rebuilt from the jar so it names the new host's
    /// cookies rather than the old host's.
    ///
    /// This is separate from the delegate so the rule can be checked without a
    /// server: custom `URLProtocol` clients never see a redirect, and the real
    /// network is not available to a unit test.
    func redirected(_ request: URLRequest) -> URLRequest {
        let to = request.url ?? origin
        var out = request
        out.setValue(nil, forHTTPHeaderField: "Cookie")
        let sameOrigin = origin.isSameOrigin(as: to)
        if sameOrigin {
            for (name, values) in manualHeaders {
                out.setValue(values.joined(separator: ", "), forHTTPHeaderField: name)
            }
        } else {
            for name in credentialHeaderNames {
                out.setValue(nil, forHTTPHeaderField: name)
            }
        }
        guard useCookies else {
            if sameOrigin, let cookie = manualCookie, !cookie.isEmpty {
                out.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
            return out
        }
        var cookie = sameOrigin ? manualCookie : nil
        if let stored = cookies.header(partition: partition, url: to) {
            cookie = [cookie, stored].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "; ")
        }
        if let cookie, !cookie.isEmpty { out.setValue(cookie, forHTTPHeaderField: "Cookie") }
        return out
    }
}

extension URL {
    /// Scheme, host and effective port: the comparison a redirect needs before it
    /// lets a caller's credential header travel.
    func isSameOrigin(as other: URL) -> Bool {
        guard let a = scheme?.lowercased(), let b = other.scheme?.lowercased(), a == b else { return false }
        guard let ha = host()?.lowercased(), let hb = other.host()?.lowercased(), ha == hb else { return false }
        return effectivePort == other.effectivePort
    }

    var effectivePort: Int? {
        if let p = port { return p }
        switch scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }
}

/// One request in flight: the received body, the limit, and the continuation.
///
/// Every finish goes through one lock, so a cancellation, a size refusal and a
/// normal completion cannot resume the same continuation twice.
final class TaskState: @unchecked Sendable {
    let limit: Int
    let partition: String
    let useCookies: Bool
    let manualHeaders: [String: [String]]
    let manualCookie: String?
    let cookies: CookieJars
    let origin: URL
    let generation: Int
    var isCurrent: Bool { cookies.accepts(partition, generation: generation) }
    /// Called when the final response head is accepted, before body pieces.
    private let onResponse: (@Sendable (URLSessionTransport.Response) -> Void)?
    /// Asked about the head alone; when it says yes the body is never read.
    private let stopAfterHead: (@Sendable (URLSessionTransport.Response) -> Bool)?
    /// Called with every accepted piece, for the streaming path.
    private let onChunk: (@Sendable (Data) -> Void)?

    private let lock = NSLock()
    private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private var body = Data()
    private var receivedBytes = 0
    private var http: HTTPURLResponse?
    private var done = false
    private var cancelled = false
    /// The caller asked for the head only, so the transfer was stopped on
    /// purpose. The completion that follows is that stop, not a failure.
    private var headOnly = false

    init(limit: Int, partition: String, useCookies: Bool, manualHeaders: [String: [String]],
         manualCookie: String?, cookies: CookieJars, origin: URL, generation: Int? = nil,
         onResponse: (@Sendable (URLSessionTransport.Response) -> Void)? = nil,
         stopAfterHead: (@Sendable (URLSessionTransport.Response) -> Bool)? = nil,
         onChunk: (@Sendable (Data) -> Void)? = nil) {
        self.limit = limit
        self.partition = partition
        self.useCookies = useCookies
        self.manualHeaders = manualHeaders
        self.manualCookie = manualCookie
        self.cookies = cookies
        self.origin = origin
        self.generation = generation ?? cookies.generation(partition)
        self.onResponse = onResponse
        self.stopAfterHead = stopAfterHead
        self.onChunk = onChunk
    }

    /// The URLSession task, once it exists, so a cancelled waiter stops the
    /// transfer instead of leaving it running with nobody to read it.
    weak var task: URLSessionTask?
    var isFinished: Bool { lock.withLock { done } }
    var isCancelled: Bool { lock.withLock { cancelled } }

    func attach(_ k: CheckedContinuation<(Data, HTTPURLResponse), Error>) {
        // If cancel() ran before attach, `done` is already set and there is no
        // continuation to finish. Resume this one directly instead of calling
        // finish(), which would see done and leave the caller suspended forever.
        let finishNow: Error? = lock.withLock {
            if done {
                return cancelled ? CancellationError() : CoreError("request finished twice")
            }
            continuation = k
            return cancelled ? CancellationError() : nil
        }
        if let finishNow { k.resume(throwing: finishNow) }
    }

    /// What the head decided about the body.
    enum HeadDecision {
        /// Read the body as usual.
        case read
        /// The body is not wanted; the caller asked for the head only.
        case stop
    }

    func received(_ response: HTTPURLResponse) -> HeadDecision {
        let notify = lock.withLock {
            guard !done, http == nil else { return false }
            http = response
            return true
        }
        guard notify else { return .read }
        var headers: [String: [String]] = [:]
        for (key, value) in response.allHeaderFields {
            guard let key = key as? String, let value = value as? String else { continue }
            headers[key, default: []].append(value)
        }
        let head = URLSessionTransport.Response(status: response.statusCode, headers: headers,
                                               body: Data(), finalURL: response.url ?? origin)
        // Notify outside the state lock: a consumer may cancel from this call.
        onResponse?(head)
        // A caller that only wanted the head says so here, and the body is
        // then never read.
        if let stopAfterHead, stopAfterHead(head) {
            lock.withLock { headOnly = true }
            return .stop
        }
        return .read
    }

    /// Whether the transfer was stopped on purpose after the head.
    var stoppedAfterHead: Bool { lock.withLock { headOnly } }

    /// Appends one piece, refusing the piece that would cross the limit.
    ///
    /// The chunk callback runs outside the lock: it re-enters the caller's code,
    /// and holding this lock across it would let a slow consumer stall the
    /// transfer.
    func append(_ data: Data) -> Bool {
        let accepted: Bool = lock.withLock {
            guard !done else { return false }
            if receivedBytes + data.count > limit { return false }
            receivedBytes += data.count
            if onChunk == nil {
                body.append(data)
            }
            return true
        }
        if accepted, let onChunk { onChunk(data) }
        return accepted
    }

    func storeHopCookies(from url: URL, response: HTTPURLResponse) {
        guard useCookies else { return }
        let received = URLSessionTransport.responseCookies(response)
        guard !received.isEmpty else { return }
        cookies.save(partition: partition, url: url, cookies: received, generation: generation)
    }

    func finish(_ result: Result<URL, Error>) {
        let toResume: CheckedContinuation<(Data, HTTPURLResponse), Error>?
        let outcome: Result<(Data, HTTPURLResponse), Error>
        (toResume, outcome) = lock.withLock {
            guard !done else { return (nil, .failure(CoreError("request finished twice"))) }
            done = true
            let k = continuation
            continuation = nil
            switch result {
            case .failure(let error):
                body.removeAll(keepingCapacity: false)
                return (k, .failure(error))
            case .success:
                guard let http = http else {
                    body.removeAll(keepingCapacity: false)
                    return (k, .failure(CoreError("not an HTTP response")))
                }
                let resultBody = body
                body.removeAll(keepingCapacity: false)
                return (k, .success((resultBody, http)))
            }
        }
        toResume?.resume(with: outcome)
    }

    /// Called when the Swift task that awaited this request is cancelled.
    func cancel() {
        let k: CheckedContinuation<(Data, HTTPURLResponse), Error>? = lock.withLock {
            cancelled = true
            guard !done else { return nil }
            done = true
            body.removeAll(keepingCapacity: false)
            let k = continuation
            continuation = nil
            return k
        }
        k?.resume(throwing: CancellationError())
        task?.cancel()
    }
}
