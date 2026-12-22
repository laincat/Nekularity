import Foundation
import Observation

/// A media server the user owns: Jellyfin, Emby or Plex.
///
/// The server is *not* a comic source. A source is a script that keeps no
/// account; a media server is an account with a token and a library the user
/// already curated. Mixing them would put a personal library behind a plugin
/// record that any source backup could carry away.
public struct MediaServer: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case jellyfin
        case emby
        case plex

        public var title: String {
            switch self {
            case .jellyfin: "Jellyfin"
            case .emby: "Emby"
            case .plex: "Plex"
            }
        }

        /// Plex answers XML and authenticates with a header, so it is a separate
        /// code path rather than a flag.
        public var speaksEmbyAPI: Bool {
            switch self {
            case .jellyfin, .emby: true
            case .plex: false
            }
        }
    }

    public var id: String
    public var kind: Kind
    public var name: String
    /// No trailing slash. Kept as text because the user types it.
    public var baseURL: String
    /// The account the token belongs to; empty until a sign-in succeeds.
    public var userID: String

    public init(id: String = UUID().uuidString, kind: Kind, name: String = "",
                baseURL: String, userID: String = "") {
        self.id = id
        self.kind = kind
        self.name = name
        self.baseURL = baseURL
        self.userID = userID
    }

    public var displayName: String { name.isEmpty ? kind.title : name }
}

/// One thing a server holds, reduced to what a list and a player need.
public struct MediaItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    /// Series name for an episode, empty for a film.
    public var series: String
    public var year: Int?
    public var overview: String?
    /// Credential-free relative reference. The host resolves artwork by server and item ID.
    public var poster: String?
    /// Seconds, 0 when the server did not say.
    public var runtime: Int
    /// How far in the user already is, seconds, 0 when unwatched or unknown.
    public var position: Int

    public init(id: String, title: String, series: String = "", year: Int? = nil,
                overview: String? = nil, poster: String? = nil, runtime: Int = 0, position: Int = 0) {
        self.id = id
        self.title = title
        self.series = series
        self.year = year
        self.overview = overview
        self.poster = poster
        self.runtime = runtime
        self.position = position
    }

    public var progress: Double {
        PlaybackProgress.fraction(position: Double(position), duration: Double(runtime))
    }
}

/// A library on a server: films, series, or something else worth listing.
public struct MediaLibrary: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// `movies`, `tvshows`, or whatever the server called it.
    public var kind: String

    public init(id: String, name: String, kind: String) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

public struct MediaServerError: LocalizedError, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Talks to one server, with the sending injected.
///
/// The injection is not ceremony: a media server is the one thing in this app
/// that cannot be exercised in a simulator, so the client's mapping and error
/// handling have to be testable without one.
public struct MediaServerClient: Sendable {
    public struct Request: Sendable {
        public var url: String
        public var method: String = "GET"
        public var headers: [String: String] = [:]
        public var body: Data?
    }

    public struct Response: Sendable {
        public var status: Int
        public var headers: [String: String]
        public var body: Data

        public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
            self.status = status
            self.headers = headers
            self.body = body
        }
    }

    /// A device id the server uses to recognise "this app"; stable per install.
    public var deviceID: String
    public var send: @Sendable (Request) async throws -> Response

    public init(deviceID: String, send: @escaping @Sendable (Request) async throws -> Response) {
        self.deviceID = deviceID
        self.send = send
    }

    /// A client that speaks HTTP for real.
    public static func live(deviceID: String) -> MediaServerClient {
        MediaServerClient(deviceID: deviceID) { request in
            guard let url = URL(string: request.url) else {
                throw MediaServerError("媒体服务器地址无效")
            }
            var req = URLRequest(url: url)
            // A NAS that stopped answering must fail, not hang: 30 s is longer than
            // any local server needs and shorter than a user's patience.
            req.timeoutInterval = 30
            req.httpMethod = request.method
            req.httpBody = request.body
            for (name, value) in request.headers { req.setValue(value, forHTTPHeaderField: name) }
            let config = URLSessionConfiguration.ephemeral
            // A media server is usually on the local network over plain http and
            // with a certificate nobody signed; refusing it would make the feature
            // unusable for exactly the case it exists for.
            let session = URLSession(configuration: config, delegate: InsecureIfLocalDelegate(), delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: req)
            let http = response as? HTTPURLResponse
            var headers: [String: String] = [:]
            for (key, value) in http?.allHeaderFields ?? [:] {
                if let key = key as? String, let value = value as? String { headers[key.lowercased()] = value }
            }
            return Response(status: http?.statusCode ?? 0, headers: headers, body: data)
        }
    }

    // MARK: Signing in

    /// Signs in and returns the token plus the user id it belongs to.
    public func signIn(server: MediaServer, username: String, password: String) async throws -> (token: String, userID: String) {
        guard server.kind.speaksEmbyAPI else {
            throw MediaServerError("\(server.kind.title) 用的是另一套接口,客户端还没有接上")
        }
        let base = try normalizedBase(server.baseURL)
        let body = try JSONSerialization.data(withJSONObject: ["Username": username, "Pw": password])
        var request = Request(url: base + "/Users/AuthenticateByName", method: "POST")
        request.body = body
        request.headers["Content-Type"] = "application/json"
        request.headers["X-Emby-Authorization"] = authorization(device: deviceID, token: nil)
        let response = try await send(request)
        guard response.status == 200 else {
            throw MediaServerError(signInFailure(status: response.status))
        }
        struct Answer: Decodable {
            struct User: Decodable { var Id: String }
            var AccessToken: String
            var User: User
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: response.body) else {
            throw MediaServerError("服务器回了一个看不懂的登录结果,可能不是 Jellyfin / Emby")
        }
        guard !answer.AccessToken.isEmpty else { throw MediaServerError("服务器没有给出访问令牌") }
        return (answer.AccessToken, answer.User.Id)
    }

    /// Turns a status into something a person can act on. "401" tells nobody what
    /// to change; "wrong password" does.
    public func signInFailure(status: Int) -> String {
        switch status {
        case 401, 403: "用户名或密码不对"
        case 404: "这个地址上没有登录接口,确认是 Jellyfin / Emby 的根地址"
        case 500...599: "服务器出错了(\(status))"
        default: "登录失败(HTTP \(status))"
        }
    }

    // MARK: Browsing

    public func libraries(server: MediaServer, token: String) async throws -> [MediaLibrary] {
        guard server.kind.speaksEmbyAPI else {
            throw MediaServerError("\(server.kind.title) 用的是另一套接口,客户端还没有接上")
        }
        let base = try normalizedBase(server.baseURL)
        let url = base + "/Users/" + (server.userID.isEmpty ? "" : server.userID) + "/Views"
        let response = try await send(authorized(url: url, token: token, device: deviceID))
        try expectOK(response, what: "读取媒体库")
        struct Answer: Decodable {
            struct Item: Decodable {
                var Id: String
                var Name: String
                var CollectionType: String?
            }
            var Items: [Item]
        }
        let answer = try decode(Answer.self, from: response, what: "媒体库")
        return answer.Items.map {
            MediaLibrary(id: $0.Id, name: $0.Name, kind: $0.CollectionType ?? "")
        }
    }

    /// One page of items, plus how many the server says there are in total.
    ///
    /// `Recursive=true` with no limit asks a big library for everything at once:
    /// thousands of rows in one response, on a phone, over wifi. The page size is
    /// the caller's because the screen decides how much it is willing to show.
    public func itemPage(server: MediaServer, token: String, library: MediaLibrary?,
                         startIndex: Int = 0, limit: Int = 200) async throws -> (items: [MediaItem], total: Int) {
        guard server.kind.speaksEmbyAPI else {
            throw MediaServerError("\(server.kind.title) 用的是另一套接口,客户端还没有接上")
        }
        let base = try normalizedBase(server.baseURL)
        var url = base + "/Users/" + (server.userID.isEmpty ? "" : server.userID) + "/Items"
        url += "?Recursive=true&IncludeItemTypes=Movie,Episode&Fields=Overview,RunTimeTicks,PrimaryImageTag"
        url += "&StartIndex=" + String(max(0, startIndex)) + "&Limit=" + String(max(1, limit))
        if let library { url += "&ParentId=" + library.id }
        let response = try await send(authorized(url: url, token: token, device: deviceID))
        try expectOK(response, what: "读取影片")
        struct Answer: Decodable {
            struct Item: Decodable {
                var Id: String
                var Name: String
                var SeriesName: String?
                var ProductionYear: Int?
                var Overview: String?
                var RunTimeTicks: Int64?
                var PrimaryImageTag: String?
                struct UserData: Decodable { var PlaybackPositionTicks: Int64? }
                var UserData: UserData?
            }
            var Items: [Item]
            var TotalRecordCount: Int?
        }
        let answer = try decode(Answer.self, from: response, what: "影片")
        let mapped = answer.Items.map { item in
            MediaItem(
                id: item.Id,
                title: item.Name,
                series: item.SeriesName ?? "",
                year: item.ProductionYear,
                overview: item.Overview,
                poster: item.PrimaryImageTag == nil ? nil : Self.posterPath(item.Id),
                // Ticks are 100ns each; a rounded second is all this app shows.
                runtime: PlaybackProgress.seconds(fromTicks: item.RunTimeTicks ?? 0),
                position: PlaybackProgress.seconds(fromTicks: item.UserData?.PlaybackPositionTicks ?? 0)
            )
        }
        // A server that does not report a total gets "at least this many", so a
        // caller never reads a missing field as "there is nothing more".
        return (mapped, answer.TotalRecordCount ?? (startIndex + mapped.count))
    }

    /// One page, kept for callers that only ever need the first.
    public func items(server: MediaServer, token: String, library: MediaLibrary?) async throws -> [MediaItem] {
        try await itemPage(server: server, token: token, library: library).items
    }

    /// Every item up to `max`, one page at a time.
    ///
    /// The cap is deliberate: a library with ten thousand episodes is not something
    /// a list should load in full, and a silent truncated list is better than an
    /// app that appears to hang. The caller is told what it got.
    public func allItems(server: MediaServer, token: String, library: MediaLibrary?,
                         pageSize: Int = 200, max: Int = 600) async throws -> [MediaItem] {
        var collected: [MediaItem] = []
        var start = 0
        while collected.count < max {
            let limit = min(pageSize, max - collected.count)
            let page = try await itemPage(server: server, token: token, library: library,
                                         startIndex: start, limit: limit)
            collected += page.items
            // A short page ends the walk: the server said there were more than it
            // sent, and believing the total rather than the page means asking again
            // for the same nothing until the cap. An empty page, or a total we have
            // reached, are the other two ends.
            if page.items.isEmpty || page.items.count < limit { break }
            if collected.count >= page.total { break }
            start += page.items.count
        }
        return collected
    }

    /// Transient player input. An address alone cannot represent an authenticated stream.
    public func play(server: MediaServer, token: String, itemID: String) throws -> VideoPlay {
        guard server.kind.speaksEmbyAPI else {
            throw MediaServerError("\(server.kind.title) 用的是另一套接口,客户端还没有接上")
        }
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              token.rangeOfCharacter(from: .controlCharacters) == nil, !token.contains("\""),
              let item = Self.itemSegment(itemID) else { throw MediaServerError("影片或登录状态无效") }
        let address = try normalizedBase(server.baseURL) + "/Videos/" + item + "/stream?static=true"
        let request = authorized(url: address, token: token, device: deviceID)
        return VideoPlay(url: address, format: "mp4", headers: request.headers.mapValues { [$0] })
    }

    /// Tells the server where playback stopped.
    ///
    /// Local history alone is not enough: the server is what the user's other
    /// clients read, so a position that exists only on this phone makes "continue
    /// watching" wrong everywhere else. Jellyfin/Emby take this as user data on the
    /// item, in 100 ns ticks.
    public func reportProgress(server: MediaServer, token: String, itemID: String, seconds: Double) async throws {
        guard server.kind.speaksEmbyAPI else {
            throw MediaServerError("\(server.kind.title) 用的是另一套接口,客户端还没有接上")
        }
        guard !server.userID.isEmpty else { throw MediaServerError("服务器没有给出用户 id") }
        guard seconds >= 0 else { throw MediaServerError("播放位置不能是负数") }
        let base = try normalizedBase(server.baseURL)
        let ticks = PlaybackProgress.ticks(fromSeconds: seconds)
        var request = Request(url: base + "/Users/" + server.userID + "/Items/" + itemID + "/UserData",
                              method: "POST")
        request.headers["Content-Type"] = "application/json"
        request.headers["X-Emby-Authorization"] = authorization(device: deviceID, token: token)
        request.body = try JSONSerialization.data(withJSONObject: ["PlaybackPositionTicks": ticks])
        let response = try await send(request)
        // 204 is the documented success; some servers answer 200 with no body.
        guard (200...299).contains(response.status) else {
            throw MediaServerError("回写进度失败(HTTP \(response.status))")
        }
    }

    private static func itemSegment(_ id: String) -> String? {
        guard !id.isEmpty, id != ".", id != ".." else { return nil }
        return id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))
    }

    private static func posterPath(_ id: String) -> String? {
        itemSegment(id).map { "/Items/" + $0 + "/Images/Primary?maxHeight=480" }
    }

    struct ArtworkDenied: Error {}

    func artwork(server: MediaServer, token: String, itemID: String) async throws -> Data {
        guard server.kind.speaksEmbyAPI, !token.isEmpty, let path = Self.posterPath(itemID) else {
            throw MediaServerError("媒体封面不可用")
        }
        let url = try normalizedBase(server.baseURL) + path
        try Task.checkCancellation()
        let response = try await send(authorized(url: url, token: token, device: deviceID))
        if response.status == 401 || response.status == 403 { throw ArtworkDenied() }
        try expectOK(response, what: "读取媒体封面")
        return response.body
    }

    // MARK: Plumbing

    private func normalizedBase(_ text: String) throws -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw MediaServerError("先填服务器的地址") }
        if !value.lowercased().hasPrefix("http") { value = "http://" + value }
        while value.hasSuffix("/") { value.removeLast() }
        guard let parts = URLComponents(string: value), let scheme = parts.scheme?.lowercased(),
              ["https", "http"].contains(scheme), parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw MediaServerError("请填写不含凭据或查询参数的媒体服务器根地址")
        }
        return value
    }

    private func authorized(url: String, token: String, device: String) -> Request {
        var request = Request(url: url)
        request.headers["X-Emby-Authorization"] = authorization(device: device, token: token)
        return request
    }

    /// The header Jellyfin and Emby accept. The token goes in the header, not the
    /// query string, so it does not end up in a server log line.
    private func authorization(device: String, token: String?) -> String {
        var value = "MediaBrowser Client=\"Nekularity\", Device=\"iPhone\", DeviceId=\"\(device)\", Version=\"1\""
        if let token, !token.isEmpty { value += ", Token=\"\(token)\"" }
        return value
    }

    private func expectOK(_ response: Response, what: String) throws {
        switch response.status {
        case 200...299: return
        case 401, 403: throw MediaServerError("\(what)被拒绝,登录可能已失效")
        case 404: throw MediaServerError("\(what)失败:服务器没有这个接口")
        default: throw MediaServerError("\(what)失败(HTTP \(response.status))")
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from response: Response, what: String) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: response.body)
        } catch {
            throw MediaServerError("\(what)的返回看不懂,确认地址指向 Jellyfin / Emby")
        }
    }
}

/// Accepts a self-signed certificate, but only for a host that is plainly local.
///
/// A NAS on 192.168.x.x with a self-signed certificate is the common case; a
/// public host with a broken certificate is not something to wave through.
final class InsecureIfLocalDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // A custom authorization header must never follow a cross-origin redirect.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let original = task.originalRequest?.url, let target = request.url,
              Self.allowsRedirect(from: original, to: target) else { completionHandler(nil); return }
        completionHandler(request)
    }

    static func allowsRedirect(from original: URL, to target: URL) -> Bool {
        guard let host = original.host, let scheme = original.scheme else { return false }
        return scheme == target.scheme && host == target.host && original.port == target.port
            && target.user == nil && target.password == nil
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              Self.isLocal(challenge.protectionSpace.host) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return false }
        return host.hasPrefix("10.") || host.hasPrefix("192.168.")
            || (parts[0] == "172" && (16...31).contains(UInt8(parts[1]) ?? 0))
            || host.hasPrefix("127.")
    }
}
