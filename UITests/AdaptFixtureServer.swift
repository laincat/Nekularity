import Foundation
import Network
import UIKit

/// A loopback stand-in for a text model and an image model, for the adaptation
/// case. Like `LocalImageServer` it lives in the test runner, which shares
/// loopback with the app on the same simulator, so no host process, network or
/// real key is involved.
///
/// Routes (anything under `/v1`):
/// - `POST /v1/chat/completions` answers one scene with one panel, in the shape
///   Core's adaptation parser requires.
/// - `POST /v1/images/generations` answers a drawn PNG as `b64_json`.
///
/// Both require `Authorization: Bearer fixture-key`, so a pass also proves the key
/// went from the Keychain into the request. Request bodies are read in full by
/// `Content-Length` before answering: closing a socket with unread bytes can turn
/// into a reset that the client reports instead of the answer.
///
/// `@unchecked Sendable`: every stored property is a `let` and the counters sit
/// behind `lock`.
final class AdaptFixtureServer: @unchecked Sendable {
    static let port: UInt16 = 18751
    static var root: String { "http://127.0.0.1:\(port)/v1" }
    static let key = "fixture-key"

    private let queue = DispatchQueue(label: "adapt-fixture-server")
    private let lock = NSLock()
    private var listener: NWListener?
    private var counts: [String: Int] = [:]
    private var unauthorized = 0
    private let pngBase64: String

    init() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16))
        let image = renderer.image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        guard let data = image.pngData() else {
            throw NSError(domain: "AdaptFixtureServer", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "a drawn image produced no PNG"])
        }
        pngBase64 = data.base64EncodedString()
    }

    /// How many authorised requests reached a route ("chat" or "images").
    func count(_ route: String) -> Int { lock.withLock { counts[route] ?? 0 } }
    func unauthorizedCount() -> Int { lock.withLock { unauthorized } }

    func start(timeout: TimeInterval = 10) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: Self.port) else { return }
        var lastError: Error?
        for _ in 0..<20 {
            do {
                let made = try NWListener(using: parameters, on: port)
                let ready = DispatchSemaphore(value: 0)
                let failure = FailureBox()
                made.stateUpdateHandler = { state in
                    switch state {
                    case .ready: ready.signal()
                    case .failed(let error): failure.set(error); ready.signal()
                    default: break
                    }
                }
                made.newConnectionHandler = { [self] connection in
                    connection.start(queue: queue)
                    receive(connection, buffer: Data())
                }
                made.start(queue: queue)
                if ready.wait(timeout: .now() + timeout) == .timedOut {
                    made.cancel()
                    throw NSError(domain: "AdaptFixtureServer", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "the listener was not ready in time"])
                }
                if let error = failure.get() {
                    lastError = error
                    made.cancel()
                    Thread.sleep(forTimeInterval: 0.3)
                    continue
                }
                listener = made
                return
            } catch {
                lastError = error
                Thread.sleep(forTimeInterval: 0.3)
            }
        }
        throw lastError ?? NSError(domain: "AdaptFixtureServer", code: 3,
                                   userInfo: [NSLocalizedDescriptionKey: "port \(Self.port) stayed busy"])
    }

    func stop() {
        guard let listener else { return }
        self.listener = nil
        let done = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in if case .cancelled = state { done.signal() } }
        listener.newConnectionHandler = nil
        listener.cancel()
        _ = done.wait(timeout: .now() + 5)
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] chunk, _, isComplete, error in
            var buffer = buffer
            if let chunk { buffer.append(chunk) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let length = Self.header("content-length", in: head).flatMap(Int.init) ?? 0
                let have = buffer.count - end.upperBound
                if have >= length {
                    answer(connection, head: head)
                    return
                }
            }
            if isComplete || error != nil || buffer.count > 4 << 20 {
                connection.cancel()
                return
            }
            receive(connection, buffer: buffer)
        }
    }

    private static func header(_ name: String, in head: String) -> String? {
        for line in head.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == name {
                return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private func answer(_ connection: NWConnection, head: String) {
        let path = head.components(separatedBy: "\r\n").first?
            .split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        guard Self.header("authorization", in: head) == "Bearer \(Self.key)" else {
            lock.withLock { unauthorized += 1 }
            reply(connection, status: "401 Unauthorized", body: #"{"error":{"message":"use the fixture key"}}"#)
            return
        }
        switch path {
        case "/v1/chat/completions":
            lock.withLock { counts["chat", default: 0] += 1 }
            let content = #"{"scenes":[{"setting":"雨夜塔下","panels":[{"shot":"wide","action":"推门而出","characters":["文"],"prompt":"rainy tower"}]}],"newCharacters":[{"name":"文","appearance":"黑发"}]}"#
            let encoded = String(decoding: (try? JSONEncoder().encode(content)) ?? Data(), as: UTF8.self)
            reply(connection, status: "200 OK",
                  body: #"{"choices":[{"message":{"role":"assistant","content":\#(encoded)}}],"usage":{"prompt_tokens":10,"completion_tokens":10,"total_tokens":20}}"#)
        case "/v1/images/generations":
            lock.withLock { counts["images", default: 0] += 1 }
            reply(connection, status: "200 OK", body: #"{"data":[{"b64_json":"\#(pngBase64)"}]}"#)
        default:
            reply(connection, status: "404 Not Found", body: #"{"error":{"message":"unknown fixture route"}}"#)
        }
    }

    private func reply(_ connection: NWConnection, status: String, body: String) {
        let payload = Data(body.utf8)
        var response = Data("HTTP/1.1 \(status)\r\n".utf8)
        response.append(Data("Content-Type: application/json\r\n".utf8))
        response.append(Data("Content-Length: \(payload.count)\r\n".utf8))
        response.append(Data("Connection: close\r\n\r\n".utf8))
        response.append(payload)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}

private final class FailureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var error: Error?
    func set(_ value: Error) { lock.withLock { error = value } }
    func get() -> Error? { lock.withLock { error } }
}
