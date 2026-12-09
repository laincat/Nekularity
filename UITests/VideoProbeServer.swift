import Darwin
import Foundation

/// Serves the video-lines fixture and the one-entry list that installs it.
///
/// Two documents, because a video source is not installed from a bare script
/// URL: the 脚本链接 field on 添加 asks Core for a *comic*, so a video source
/// installed there is the wrong plugin type. The video path is a `vcvideo/1`
/// subscription — fill 视频订阅, read it, install the row — and that path needs
/// both documents to exist somewhere. The runner is the only place that can
/// serve them with no network, no site and no seeded container.
///
/// The script body comes from `UITests/Fixtures/video_lines_probe.js` in the
/// test bundle rather than being inlined here, so the fixture a person reads and
/// the body the app installs cannot drift apart.
///
/// The plumbing is the same shape as `LocalImageServer`: one loopback socket,
/// a serial queue that owns the listener and accepted descriptors, and request
/// workers that only touch immutable data.
final class VideoProbeServer: @unchecked Sendable {
    /// Its own port: `LocalImageServer` holds 18731 for the fixtures the player
    /// cases share, and two cases needing one port was a real failure.
    static let port: UInt16 = 18733
    static var indexURL: String { "http://127.0.0.1:\(port)/vcvideo.json" }
    static var scriptURL: String { "http://127.0.0.1:\(port)/video_lines_probe.js" }

    private let script: Data
    private let index: Data
    private var listener: DispatchSourceRead?
    private let queue = DispatchQueue(label: "video-probe-server")
    private let sockets = DispatchGroup()
    private let lock = NSLock()
    /// Every request this server answered, in order. A case that fails has to be
    /// able to say whether the app never asked, or asked and was refused.
    private var requests: [String] = []

    init(bundle: Bundle = Bundle(for: VideoProbeServer.self)) throws {
        guard let url = bundle.url(forResource: "video_lines_probe", withExtension: "js"),
              let body = try? Data(contentsOf: url) else {
            throw NSError(domain: "VideoProbeServer", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "video_lines_probe.js is missing from the test bundle",
            ])
        }
        script = body
        // No `sha256`: it is optional in the format, and a digest here would only
        // mean the fixture file cannot be edited without editing this string too.
        let document = """
        {
          "$schema": "vcvideo/1",
          "name": "Loopback video probe",
          "plugins": [
            {
              "type": "js",
              "key": "video_lines_probe",
              "name": "Video Lines Probe",
              "version": "1.0.0",
              "url": "\(Self.scriptURL)"
            }
          ]
        }
        """
        index = Data(document.utf8)
    }

    /// What was asked for and how it was answered, for a failure message.
    func summary() -> String {
        lock.lock()
        defer { lock.unlock() }
        if requests.isEmpty { return "the app never asked this server for anything" }
        return requests.joined(separator: ", ")
    }

    private func record(_ line: String) {
        lock.lock()
        requests.append(line)
        lock.unlock()
    }

    func start(timeout: TimeInterval = 10) throws {
        try queue.sync {
            guard listener == nil else { return }
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw socketError() }
            do {
                var reuse: Int32 = 1
                guard setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size)) == 0,
                      fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw socketError() }
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = Self.port.bigEndian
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

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            for fd in clients { shutdown(fd, SHUT_RDWR) }
        }
        sockets.wait()
    }

    private func socketError() -> NSError {
        let code = errno
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSLocalizedDescriptionKey: "127.0.0.1:\(Self.port): \(String(cString: strerror(code)))",
        ])
    }

    private var clients: Set<Int32> = []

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
                answer(connection, head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
                return
            }
        }
    }

    private func answer(_ connection: Int32, head: String) {
        let route = head.components(separatedBy: "\r\n").first?
            .split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        switch route {
        case "/vcvideo.json":
            record("GET /vcvideo.json 200")
            reply(connection, status: "200 OK", body: index, type: "application/json")
        case "/video_lines_probe.js":
            record("GET /video_lines_probe.js 200 (\(script.count) bytes)")
            reply(connection, status: "200 OK", body: script, type: "application/javascript")
        default:
            record("GET \(route) 404")
            reply(connection, status: "404 Not Found", body: Data())
        }
    }

    private func reply(_ connection: Int32, status: String, body: Data,
                       type: String = "application/octet-stream") {
        var response = Data("HTTP/1.1 \(status)\r\n".utf8)
        response.append(Data("Content-Type: \(type)\r\n".utf8))
        response.append(Data("Content-Length: \(body.count)\r\n".utf8))
        response.append(Data("Connection: close\r\n\r\n".utf8))
        response.append(body)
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
