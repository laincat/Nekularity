import Darwin
import Foundation
import UIKit

/// A tiny HTTP server the app can fetch from, inside the simulator.
///
/// The reader takes its images from URLs, so checking that it draws pages used to
/// need a real site. The test runner and the app are two processes on the same
/// simulator, so they share loopback: a server here is reachable from the app at
/// 127.0.0.1 with no network, no site and no account.
///
/// It answers `/page.png` with a small PNG and `/clip.mp4` with the video fixture,
/// in ranges. Nothing about it is meant to be general — one port, one route per
/// case is what the reader and player cases need. The video route refuses a
/// request without the source's `Referer`, so a passing playback case also proves
/// the headers travelled from `video.loadPlay` to the engine.
///
/// The serial queue owns the listener and accepted descriptors. Request workers
/// share immutable fixture data and use `clipLock` for mutable fixture state.
final class LocalImageServer: @unchecked Sendable {
    /// The port the seeded fixtures name in their scripts.
    static let fixturePort: UInt16 = 18731

    /// The port this server listens on. Cases that install their own script take
    /// another one: two cases in a row both needing 18731 was a real failure, and a
    /// port is cheaper to divide than to serialize tests over.
    let port: UInt16

    /// Where the fixture's chapter points: `http://127.0.0.1:18731/page.png`.
    static var pageURL: String { "http://127.0.0.1:\(fixturePort)/page.png" }
    /// Where the video fixture's play answer points.
    static var clipURL: String { "http://127.0.0.1:\(fixturePort)/clip.mp4" }

    /// The script the batch-update case installs from, and then updates from. The
    /// body is fixed so the second fetch is the same version: "already current" is
    /// the answer that proves the replace path ran without an error.
    var scriptURL: String { "http://127.0.0.1:\(port)/source.js" }
    static let scriptBody = """
    class LocalBatch extends ComicSource {
        name = "Batch"
        key = "localbatch"
        version = "1.0.0"
        minAppVersion = "1.0.0"
        search = { load: async (keyword, options, page) => ({ comics: [], maxPage: 1 }) }
    }
    """
    /// The value the video route demands; the fixture sends it as `Referer`.
    static let clipReferer = "http://127.0.0.1:18731/"

    /// The HLS fixture's folder inside the test bundle. The project copies
    /// `UITests/Fixtures/media/hls-subs` as a folder reference, so the files
    /// keep their names and the playlists' relative URIs resolve.
    static var hlsDirectory: URL? {
        Bundle(for: LocalImageServer.self).url(forResource: "hls-subs", withExtension: nil)
    }

    /// Whether any request reached a subtitle file: a track listed in the menu
    /// and a track whose cues were fetched are different claims.
    func subtitleFilesRequested() -> [String] {
        clipLock.lock()
        defer { clipLock.unlock() }
        return clipLog.filter { $0.hasPrefix("hls ") && $0.contains(".vtt") }
    }

    private var listener: DispatchSourceRead?
    private var clients: Set<Int32> = []
    private let sockets = DispatchGroup()
    private let queue = DispatchQueue(label: "local-image-server")
    private let png: Data
    /// nil when the fixture is missing from the bundle; the route then answers 404
    /// rather than pretending the file is there.
    private let video: Data?
    /// Every answer the clip route gave, in order. A player that never asks and a
    /// player that asks and draws nothing look identical from the assertion alone.
    private var clipLog: [String] = []
    private let clipLock = NSLock()
    private var privacyLog: [String] = []
    private let privacyGate = DispatchSemaphore(value: 0)
    func releasePrivacyRequest() { privacyGate.signal() }

    func searchPrivacyEvents() -> [String] {
        clipLock.lock()
        defer { clipLock.unlock() }
        return privacyLog
    }
    /// Page requests to fail before answering, so a download can be made to fail
    /// once and then succeed on retry. Zero means answer normally.
    private var pagesToFail = 0
    /// Answer page requests with HTTP 200 and bytes that are not an image.
    /// A case flips this back to the real PNG to exercise retry after recovery.
    private var corruptPages: Bool

    /// Makes the next `count` page requests fail, so the retry path can be driven.
    func failNextPageRequests(_ count: Int) {
        clipLock.lock()
        defer { clipLock.unlock() }
        pagesToFail = count
    }

    /// Switches between HTTP 200 garbage and the real PNG. The lock is shared
    /// with the request queue so a request cannot read a half-updated answer.
    func setCorruptPages(_ enabled: Bool) {
        clipLock.lock()
        defer { clipLock.unlock() }
        corruptPages = enabled
    }

    /// For a failure message: how many times the clip was asked for, and how each
    /// answer went.
    func clipSummary() -> String {
        clipLock.lock()
        defer { clipLock.unlock() }
        if clipLog.isEmpty { return "the clip was never requested" }
        return "the clip was requested " + "\(clipLog.count)x: " + clipLog.joined(separator: ", ")
    }

    private func recordClip(_ answer: String) {
        clipLock.lock()
        clipLog.append(answer)
        clipLock.unlock()
    }

    /// An opt-in source can control when a numbered strip image is sent.
    /// The synchronous reply stays on the worker that owns this connection.
    struct ReaderFixture: Sendable {
        let script: String
        let respond: @Sendable (String, (Int) -> Void) -> Void
    }

    private let reader: ReaderFixture?
    private let strip: [Data]
    private let resumePlaylist: String

    init(port: UInt16 = LocalImageServer.fixturePort, corruptPages: Bool = false,
         resumePlaylist: String = "resume/main.m3u8", reader: ReaderFixture? = nil) throws {
        self.reader = reader
        self.resumePlaylist = resumePlaylist
        self.port = port
        self.corruptPages = corruptPages
        // Drawn rather than pasted as base64: a hand-typed blob is exactly the kind
        // of thing that decodes to nothing and looks like a client bug.
        let side: CGFloat = 8
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let image = renderer.image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        guard let data = image.pngData() else {
            throw NSError(domain: "LocalImageServer", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "a drawn image produced no PNG"])
        }
        png = data
        strip = (1...8).map { number in
            let size = CGSize(width: 120, height: 144 + CGFloat(number * 6))
            return UIGraphicsImageRenderer(size: size).pngData { context in
                UIColor(hue: CGFloat(number) / 9, saturation: 0.75, brightness: 0.85, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                NSString(string: String(number)).draw(at: CGPoint(x: 32, y: 28), withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: 80), .foregroundColor: UIColor.white
                ])
            }
        }
        // The runner's own bundle: `UITests/Fixtures/media/clip.mp4` is copied as a
        // resource of the test target.
        if let url = Bundle(for: LocalImageServer.self).url(forResource: "clip", withExtension: "mp4"),
           let clip = try? Data(contentsOf: url) {
            video = clip
        } else {
            video = nil
        }

    }

    func start(timeout: TimeInterval = 10) throws {
        try queue.sync {
            guard listener == nil else { return }
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw socketError() }
            do {
                var reuse: Int32 = 1
                // A completed video response can leave its TCP tuple in TIME_WAIT.
                // Set reuse on the actual listening socket before binding it.
                guard setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size)) == 0,
                      fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw socketError() }
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                address.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
                let length = socklen_t(address.sin_len)
                let deadline = DispatchTime.now() + timeout
                while withUnsafePointer(to: &address, { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
                }) != 0 {
                    guard errno == EADDRINUSE, DispatchTime.now() < deadline else { throw socketError() }
                    Thread.sleep(forTimeInterval: 0.05)
                }
                guard listen(fd, SOMAXCONN) == 0 else { throw socketError() }
            } catch {
                close(fd)
                throw error
            }
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            sockets.enter()
            source.setCancelHandler { [sockets] in
                close(fd)
                sockets.leave()
            }
            source.setEventHandler { [weak self] in self?.acceptClient(on: fd) }
            listener = source
            source.resume()
        }
    }

    private func socketError() -> NSError {
        let code = errno
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSLocalizedDescriptionKey: "127.0.0.1:\(port): \(String(cString: strerror(code)))"
        ])
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            // Wake workers blocked on a partial header or a slow video reader.
            // Each worker retains ownership of its descriptor until it finishes.
            for fd in clients { shutdown(fd, SHUT_RDWR) }
        }
        sockets.wait()
    }

    private func acceptClient(on listenerFD: Int32) {
        guard listener?.handle == UInt(listenerFD) else { return }
        let fd = accept(listenerFD, nil, nil)
        guard fd >= 0 else { return }
        var enabled: Int32 = 1
        guard fcntl(fd, F_SETFL, 0) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            close(fd)
            return
        }
        clients.insert(fd)
        sockets.enter()
        DispatchQueue.global().async { [self] in
            receiveHead(fd)
            queue.async { [self] in
                clients.remove(fd)
                close(fd)
                sockets.leave()
            }
        }
    }

    private func receiveHead(_ connection: Int32) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while buffer.count <= 32_768 {
            let count = chunk.withUnsafeMutableBytes { recv(connection, $0.baseAddress, $0.count, 0) }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return }
            buffer.append(contentsOf: chunk.prefix(count))
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                send(connection, head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
                return
            }
        }
    }

    private func send(_ connection: Int32, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let route = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        if let reader, route.hasPrefix("/reader/") {
            reader.respond(route) { number in
                guard (1...strip.count).contains(number) else {
                    reply(connection, status: "404 Not Found", body: Data())
                    return
                }
                reply(connection, status: "200 OK", body: strip[number - 1], type: "image/png")
            }
            return
        }

        switch route {
        case "/visual-cover-1.jpg", "/visual-cover-2.jpg", "/visual-cover-3.jpg", "/visual-cover-4.jpg",
             "/visual-cover-5.jpg", "/visual-cover-6.jpg", "/visual-cover-7.jpg", "/visual-cover-8.jpg", "/visual-coast.jpg":
            let name = String(route.dropFirst().dropLast(4))
            guard let url = Bundle(for: Self.self).url(forResource: name, withExtension: "jpg"),
                  let data = try? Data(contentsOf: url) else {
                reply(connection, status: "404 Not Found", body: Data())
                return
            }
            reply(connection, status: "200 OK", body: data, type: "image/jpeg")
        case _ where route.hasPrefix("/strip/"):
            guard let number = Int(route.dropFirst(7)), (1...8).contains(number) else { return }
            reply(connection, status: "200 OK", body: strip[number - 1], type: "image/png")
        case _ where route.hasPrefix("/privacy-search/"):
            clipLock.lock()
            let event = String(route.dropFirst("/privacy-search/".count))
            privacyLog.append(event)
            clipLock.unlock()
            if event == "comic/delay" || event == "owner/delay" {
                if privacyGate.wait(timeout: .now() + 45) == .timedOut {
                    clipLock.lock(); privacyLog.append("timeout"); clipLock.unlock()
                }
            }
            reply(connection, status: "200 OK", body: Data())
            if event == "comic/delay" || event == "owner/delay" {
                clipLock.lock(); privacyLog.append(event + "/released"); clipLock.unlock()
            }
        case "/source.js":
            reply(connection, status: "200 OK", body: Data((reader?.script ?? Self.scriptBody).utf8),
                  type: "application/javascript")
        case _ where route.hasPrefix("/hls/"):
            // An HLS rendition with two subtitle groups (中文 default, English
            // alternate), fMP4 byte ranges and WebVTT. Same Referer rule as the
            // clip: a playlist that reaches the engine without the source's
            // headers would fail on every segment of a real site.
            let name = String(route.dropFirst("/hls/".count))
            guard headers["referer"] == Self.clipReferer else {
                recordClip("hls \(name) 403 (referer=\(headers["referer"] ?? "none"))")
                reply(connection, status: "403 Forbidden", body: Data())
                return
            }
            // One nested folder is allowed: the 30 s resume fixture lives in
            // `resume/` beside the 10 s subtitle one, and its playlists use the
            // same relative URIs. `..` stays refused either way.
            let resource = name == "resume/main.m3u8" ? resumePlaylist : name
            guard !resource.contains(".."), !resource.hasPrefix("/"),
                  let url = Self.hlsDirectory?.appendingPathComponent(resource),
                  let body = try? Data(contentsOf: url) else {
                recordClip("hls \(name) 404")
                reply(connection, status: "404 Not Found", body: Data())
                return
            }
            let type = name.hasSuffix(".m3u8") ? "application/vnd.apple.mpegurl"
                : name.hasSuffix(".vtt") ? "text/vtt; charset=utf-8" : "video/mp4"
            recordClip("hls \(name) \(headers["range"] == nil ? "200" : "206")")
            reply(connection, status: "200 OK", body: body, type: type,
                  range: headers["range"], extra: ["Accept-Ranges": "bytes"])
        case "/clip.mp4":
            // The header the source declared. Without it the request fails, which is
            // the whole point of the case.
            guard headers["referer"] == Self.clipReferer else {
                // Naming the header it saw turns "403" into "the Referer never left
                // the client", which are different bugs.
                recordClip("403 (referer=\(headers["referer"] ?? "none"))")
                reply(connection, status: "403 Forbidden", body: Data())
                return
            }
            guard let video else {
                recordClip("404 (no fixture in the test bundle)")
                reply(connection, status: "404 Not Found", body: Data())
                return
            }
            recordClip(headers["range"] == nil ? "200" : "206")
            reply(connection, status: "200 OK", body: video, type: "video/mp4",
                  range: headers["range"], extra: ["Accept-Ranges": "bytes"])
        default:
            // Only the chapter's own page path may fail: a cover request would
            // otherwise spend the failure budget and the download would succeed
            // on its first attempt, which is the opposite of what the test means.
            clipLock.lock()
            let failing = route == "/page.png" && pagesToFail > 0
            if failing { pagesToFail -= 1 }
            clipLock.unlock()
            if failing {
                reply(connection, status: "500 Internal Server Error", body: Data())
                return
            }
            clipLock.lock()
            let corrupt = corruptPages
            clipLock.unlock()
            if corrupt, route == "/page.png" {
                reply(connection, status: "200 OK", body: Data("not a decodable image".utf8), type: "image/png")
                return
            }
            reply(connection, status: "200 OK", body: png, type: "image/png")
        }
    }

    /// Answers with the whole body, or with the requested range of it. AVFoundation
    /// and FFmpeg both ask for ranges, and a server that ignores the header can make
    /// a perfectly good file look unplayable.
    private func reply(_ connection: Int32, status: String, body: Data,
                       type: String = "application/octet-stream", range: String? = nil,
                       extra: [String: String] = [:]) {
        var payload = body
        var status = status
        var resume = ""
        if status == "200 OK", let range, range.hasPrefix("bytes=") {
            let spec = range.dropFirst("bytes=".count).split(separator: "-")
            let start = Int(spec.first ?? "") ?? 0
            let end = spec.count > 1 ? (Int(spec[1]) ?? body.count - 1) : body.count - 1
            if start < body.count {
                let last = min(end, body.count - 1)
                payload = body.subdata(in: start..<(last + 1))
                status = "206 Partial Content"
                resume = "Content-Range: bytes \(start)-\(last)/\(body.count)\r\n"
            }
        }
        var response = Data("HTTP/1.1 \(status)\r\n".utf8)
        response.append(Data("Content-Type: \(type)\r\n".utf8))
        response.append(Data("Content-Length: \(payload.count)\r\n".utf8))
        for (name, value) in extra {
            response.append(Data("\(name): \(value)\r\n".utf8))
        }
        response.append(Data(resume.utf8))
        response.append(Data("Connection: close\r\n\r\n".utf8))
        response.append(payload)
        response.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.send(connection, base.advanced(by: offset), bytes.count - offset, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return }
                offset += count
            }
        }
    }
}
