import Foundation
import Network
import XCTest

/// Loopback responses consumed by the production reader, login WebView and
/// Jellyfin client. The reader serves a bundled photograph through the chapter URL.
/// The only stored state is an immutable listener. XCTest teardown may call
/// its thread-safe cancel method from a different queue.
final class LegacyBaselineHTTP: @unchecked Sendable {
    private let listener: NWListener

    init(port: UInt16) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
        let ready = XCTestExpectation(description: "Baseline HTTP listener on \(port)")
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        let queue = DispatchQueue(label: "LegacyBaselineHTTP")
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Self.receive(connection, head: Data())
        }
        listener.start(queue: queue)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed else {
            listener.cancel()
            throw URLError(.cannotConnectToHost)
        }
    }

    func stop() { listener.cancel() }

    private static func receive(_ connection: NWConnection, head: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { bytes, _, finished, error in
            var head = head
            if let bytes { head.append(bytes) }
            guard head.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if finished || error != nil || head.count > 16384 { connection.cancel() }
                else { receive(connection, head: head) }
                return
            }
            let route = String(decoding: head, as: UTF8.self).split(separator: " ").dropFirst().first ?? ""
            let path = route.split(separator: "?").first
            if path == "/page.png", let url = Bundle(for: LegacyBaselineHTTP.self).url(forResource: "visual-cover-1", withExtension: "jpg"),
               let page = try? Data(contentsOf: url) {
                reply(connection, body: page, type: "image/jpeg", status: "200 OK")
                return
            }
            let body: String, type: String, status: String
            switch path {
            case "/login":
                type = "text/html; charset=utf-8"; status = "200 OK"
                body = "<meta charset=utf-8><meta name=viewport content='width=device-width'><title>Callback Probe</title><h1>Callback Probe 登录</h1><label>账号 <input></label>"
            case "/Users/viewer/Views":
                type = "application/json"; status = "200 OK"
                body = #"{"Items":[{"Id":"films","Name":"影片","CollectionType":"movies"}]}"#
            case "/Users/viewer/Items":
                type = "application/json"; status = "200 OK"
                body = #"{"TotalRecordCount":1,"Items":[{"Id":"clip","Name":"星塔夜雨 剧场版","ProductionYear":2026}]}"#
            default:
                type = "text/plain"; status = "404 Not Found"; body = ""
            }
            reply(connection, body: Data(body.utf8), type: type, status: status)
        }
    }

    private static func reply(_ connection: NWConnection, body: Data, type: String, status: String) {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(head.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}
