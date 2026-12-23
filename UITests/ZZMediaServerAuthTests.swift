import Darwin
import Foundation
import UIKit
import XCTest

/// Offline loopback Emby/Jellyfin server for verifying header-based media
/// artwork and video playback auth without real accounts or public network.
/// Never logs or exposes the virtual token value; only reports booleans/counts.
private final class LoopbackEmbyServer: @unchecked Sendable {
    let port: UInt16
    let expectedToken: String
    let libraryName: String
    let itemTitle: String
    let rejectStreamWith401: Bool
    let rejectStreamStatus: Int?
    let redirectStreamTo: String?
    let initialPositionTicks: Int64
    let dynamicResumeFromUserData: Bool
    let forbiddenToken: String?

    private var listener: DispatchSourceRead?
    private var clients: Set<Int32> = []
    private let sockets = DispatchGroup()
    private let queue = DispatchQueue(label: "loopback-emby-server", qos: .userInitiated)
    private let lock = NSLock()
    private final class AtomicFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        func set() { lock.lock(); flag = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    }
    private let png: Data
    private let clip: Data
    private var _currentPositionTicks: Int64

    struct Stats: Sendable {
        var authCount = 0
        var viewsHits = 0
        var viewsAuthed = 0
        var itemsHits = 0
        var itemsAuthed = 0
        var artworkHits = 0
        var artworkAllHadAuth = true
        var streamGetHits = 0
        var streamGetRange206Count = 0
        var streamHeadHits = 0
        var streamAllHadAuth = true
        var streamAllHadEmbyAuth = true
        var stream401Count = 0
        var stream403Count = 0
        var userDataHits = 0
        var userDataAllAuthed = true
        var userDataTicks: [Int64] = []
        var notFoundCount = 0
        var lastReturnedItemTicks: Int64 = 0
        var anyURLContainedToken = false
        var anyForbiddenTokenSeen = false
        var anyRedirectReceivedToken = false
        var anyRedirectReceivedSensitiveHeader = false
        var redirectCount = 0
    }

    private var _stats = Stats()

    func stats() -> Stats {
        lock.lock()
        defer { lock.unlock() }
        return _stats
    }

    init(port: UInt16, expectedToken: String, libraryName: String = "测试影库",
         itemTitle: String = "本地探测片", rejectStreamWith401: Bool = false,
         rejectStreamStatus: Int? = nil,
         redirectStreamTo: String? = nil, initialPositionTicks: Int64 = 0,
         dynamicResumeFromUserData: Bool = false,
         forbiddenToken: String? = nil) throws {
        self.port = port
        self.expectedToken = expectedToken
        self.libraryName = libraryName
        self.itemTitle = itemTitle
        self.rejectStreamWith401 = rejectStreamWith401
        self.rejectStreamStatus = rejectStreamStatus ?? (rejectStreamWith401 ? 401 : nil)
        self.redirectStreamTo = redirectStreamTo
        self.initialPositionTicks = initialPositionTicks
        self.dynamicResumeFromUserData = dynamicResumeFromUserData
        self._currentPositionTicks = initialPositionTicks
        self.forbiddenToken = forbiddenToken

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let img = renderer.image { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        guard let pngData = img.pngData() else {
            throw NSError(domain: "LoopbackEmbyServer", code: 1)
        }
        self.png = pngData

        if let url = Bundle(for: LocalImageServer.self).url(forResource: "clip", withExtension: "mp4"),
           let data = try? Data(contentsOf: url) {
            self.clip = data
        } else {
            throw NSError(domain: "LoopbackEmbyServer", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "clip.mp4 fixture missing"])
        }
    }

    func start() throws {
        try queue.sync {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            do {
                var reuse: Int32 = 1
                guard setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size)) == 0,
                      fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = port.bigEndian
                addr.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
                let len = socklen_t(addr.sin_len)
                guard withUnsafePointer(to: &addr, {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) }
                }) == 0, listen(fd, SOMAXCONN) == 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
            } catch {
                close(fd)
                throw error
            }
            let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            sockets.enter()
            src.setCancelHandler { [sockets] in close(fd); sockets.leave() }
            src.setEventHandler { [weak self] in self?.acceptClient(fd) }
            listener = src
            src.resume()
        }
    }

    func stop() {
        let finished = AtomicFlag()
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            for fd in clients { shutdown(fd, SHUT_RDWR) }
            sockets.notify(queue: queue) {
                finished.set()
            }
        }
        let deadline = Date().addingTimeInterval(10)
        while !finished.isSet && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        if !finished.isSet {
            XCTFail("回环服务器关闭超时，监听或连接未完全释放")
        }
    }

    private func acceptClient(_ lfd: Int32) {
        let fd = accept(lfd, nil, nil)
        guard fd >= 0 else { return }
        var on: Int32 = 1
        _ = fcntl(fd, F_SETFL, 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        clients.insert(fd)
        sockets.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            handle(fd)
            queue.async { [self] in
                clients.remove(fd)
                close(fd)
                sockets.leave()
            }
        }
    }

    private func handle(_ fd: Int32) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while buffer.count <= 65_536 {
            let n = chunk.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return }
            buffer.append(contentsOf: chunk.prefix(n))
            if let sep = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<sep.lowerBound], as: UTF8.self)
                // Drain POST body if Content-Length is declared so URLSession
                // never receives a TCP RST before reading our response.
                let bodyHave = buffer.count - sep.upperBound
                let contentLength = head.components(separatedBy: "\r\n").compactMap { line -> Int? in
                    let low = line.lowercased()
                    guard low.hasPrefix("content-length:") else { return nil }
                    return Int(low.dropFirst(15).trimmingCharacters(in: .whitespaces))
                }.first ?? 0
                var bodyData = Data(buffer[sep.upperBound...])
                var remaining = max(0, contentLength - bodyHave)
                while remaining > 0 {
                    let m = chunk.withUnsafeMutableBytes { recv(fd, $0.baseAddress, min($0.count, remaining), 0) }
                    if m < 0 && errno == EINTR { continue }
                    guard m > 0 else { break }
                    bodyData.append(contentsOf: chunk.prefix(m))
                    remaining -= m
                }
                respond(fd, head: head, body: bodyData)
                shutdown(fd, SHUT_WR)
                return
            }
        }
    }

    private func respond(_ fd: Int32, head: String, body: Data) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        let method = parts.first.map(String.init) ?? "GET"
        let target = parts.dropFirst().first.map(String.init) ?? "/"
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let idx = line.firstIndex(of: ":") else { continue }
            let k = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
            let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
            headers[k] = v
        }
        let tokenInURL = target.contains(expectedToken)
        let embyAuth = headers["x-emby-authorization"]?.contains(expectedToken) == true
        let hasAuth = headers.values.contains { $0.contains(expectedToken) }
        let sensitiveNames = ["x-emby-authorization", "x-emby-token", "x-mediabrowser-token", "authorization"]
        let hasSensitiveHeaderName = sensitiveNames.contains { headers[$0] != nil }

        if tokenInURL {
            lock.lock(); _stats.anyURLContainedToken = true; lock.unlock()
        }
        if let forbiddenToken, target.contains(forbiddenToken) || headers.values.contains(where: { $0.contains(forbiddenToken) }) {
            lock.lock(); _stats.anyForbiddenTokenSeen = true; lock.unlock()
        }

        if target.hasPrefix("/redirect-target") {
            lock.lock()
            _stats.redirectCount += 1
            if hasAuth { _stats.anyRedirectReceivedToken = true }
            if hasSensitiveHeaderName { _stats.anyRedirectReceivedSensitiveHeader = true }
            lock.unlock()
            send(fd, status: "200 OK", type: "video/mp4", body: clip, range: headers["range"],
                 extra: ["Accept-Ranges": "bytes"])
            return
        }

        if method == "POST", target.hasPrefix("/Users/AuthenticateByName") {
            lock.lock(); _stats.authCount += 1; lock.unlock()
            let json = "{\"AccessToken\":\"\(expectedToken)\",\"User\":{\"Id\":\"u1\",\"Name\":\"tester\"}}"
            send(fd, status: "200 OK", type: "application/json", body: Data(json.utf8))
            return
        }

        if method == "POST", target == "/Users/u1/Items/item-7/UserData" {
            let ticks: Int64? = {
                guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                      let n = obj["PlaybackPositionTicks"] as? NSNumber,
                      CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
                let d = n.doubleValue
                let i = n.int64Value
                guard d.isFinite, d == Double(i), i >= 0 else { return nil }
                return i
            }()
            lock.lock()
            _stats.userDataHits += 1
            if !embyAuth { _stats.userDataAllAuthed = false }
            if let ticks {
                _stats.userDataTicks.append(ticks)
                if dynamicResumeFromUserData && embyAuth {
                    _currentPositionTicks = ticks
                }
            }
            lock.unlock()
            guard embyAuth else { send(fd, status: "401 Unauthorized", type: "text/plain", body: Data()); return }
            send(fd, status: "204 No Content", type: "text/plain", body: Data())
            return
        }

        if method == "GET", target.hasPrefix("/Users/u1/Views") {
            lock.lock(); _stats.viewsHits += 1; if hasAuth { _stats.viewsAuthed += 1 }; lock.unlock()
            guard hasAuth else { send(fd, status: "401 Unauthorized", type: "text/plain", body: Data()); return }
            let json = "{\"Items\":[{\"Id\":\"lib1\",\"Name\":\"\(libraryName)\",\"CollectionType\":\"movies\"}]}"
            send(fd, status: "200 OK", type: "application/json", body: Data(json.utf8))
            return
        }

        if method == "GET", target.hasPrefix("/Users/u1/Items"), !target.contains("/UserData") {
            lock.lock()
            _stats.itemsHits += 1
            if hasAuth { _stats.itemsAuthed += 1 }
            let reportedTicks = _currentPositionTicks
            if hasAuth { _stats.lastReturnedItemTicks = reportedTicks }
            lock.unlock()
            guard hasAuth else { send(fd, status: "401 Unauthorized", type: "text/plain", body: Data()); return }
            let userData = reportedTicks > 0
                ? ",\"UserData\":{\"PlaybackPositionTicks\":\(reportedTicks)}" : ""
            let json = "{\"Items\":[{\"Id\":\"item-7\",\"Name\":\"\(itemTitle)\",\"Type\":\"Movie\",\"PrimaryImageTag\":\"t1\",\"RunTimeTicks\":6000000000\(userData)}]}"
            send(fd, status: "200 OK", type: "application/json", body: Data(json.utf8))
            return
        }

        if target.hasPrefix("/Items/item-7/Images/Primary") {
            lock.lock()
            _stats.artworkHits += 1
            if !embyAuth { _stats.artworkAllHadAuth = false }
            lock.unlock()
            guard embyAuth else { send(fd, status: "401 Unauthorized", type: "text/plain", body: Data()); return }
            send(fd, status: "200 OK", type: "image/png", body: png)
            return
        }

        if target.hasPrefix("/Videos/item-7/stream") {
            let isHead = method == "HEAD"
            let isGet = method == "GET"
            let hasRange = headers["range"]?.hasPrefix("bytes=") == true
            lock.lock()
            if isHead { _stats.streamHeadHits += 1 }
            else if isGet { _stats.streamGetHits += 1 }
            if !hasAuth { _stats.streamAllHadAuth = false }
            if !embyAuth { _stats.streamAllHadEmbyAuth = false }
            lock.unlock()
            if let status = rejectStreamStatus {
                let reason = status == 403 ? "403 Forbidden" : "401 Unauthorized"
                let sent = send(fd, status: reason, type: "text/plain", body: Data())
                if isGet && sent.completed {
                    lock.lock()
                    if status == 403 { _stats.stream403Count += 1 } else { _stats.stream401Count += 1 }
                    lock.unlock()
                }
                return
            }
            if !hasAuth {
                let sent = send(fd, status: "401 Unauthorized", type: "text/plain", body: Data())
                if isGet && sent.completed {
                    lock.lock(); _stats.stream401Count += 1; lock.unlock()
                }
                return
            }
            if let redirectStreamTo {
                _ = send(fd, status: "302 Found", type: "text/plain", body: Data(),
                         extra: ["Location": redirectStreamTo])
                return
            }
            let body = isHead ? Data() : clip
            let sent = send(fd, status: "200 OK", type: "video/mp4", body: body,
                            range: isHead ? nil : headers["range"],
                            extra: ["Accept-Ranges": "bytes"],
                            declaredLength: isHead ? clip.count : nil)
            if isGet && hasRange && hasAuth && sent.completed && sent.sent206NonEmpty {
                lock.lock(); _stats.streamGetRange206Count += 1; lock.unlock()
            }
            return
        }

        lock.lock(); _stats.notFoundCount += 1; lock.unlock()
        send(fd, status: "404 Not Found", type: "text/plain", body: Data())
    }

    @discardableResult
    private func send(_ fd: Int32, status: String, type: String, body: Data,
                      range: String? = nil, extra: [String: String] = [:],
                      declaredLength: Int? = nil) -> (completed: Bool, sent206NonEmpty: Bool) {
        var payload = body
        var code = status
        var contentRange = ""
        var sent206NonEmpty = false
        if code == "200 OK", let range, range.hasPrefix("bytes="), !body.isEmpty {
            let spec = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            let start = Int(spec.first ?? "") ?? -1
            let requestedEnd = spec.count > 1 && !spec[1].isEmpty ? (Int(spec[1]) ?? -1) : (body.count - 1)
            if start >= 0 && start < body.count && requestedEnd >= start {
                let last = min(requestedEnd, body.count - 1)
                payload = body.subdata(in: start..<(last + 1))
                code = "206 Partial Content"
                contentRange = "Content-Range: bytes \(start)-\(last)/\(body.count)\r\n"
                sent206NonEmpty = !payload.isEmpty
            } else {
                payload = Data()
                code = "416 Range Not Satisfiable"
                contentRange = "Content-Range: bytes */\(body.count)\r\n"
            }
        }
        let length = declaredLength ?? payload.count
        var out = Data("HTTP/1.1 \(code)\r\nContent-Type: \(type)\r\nContent-Length: \(length)\r\n".utf8)
        for (k, v) in extra { out.append(Data("\(k): \(v)\r\n".utf8)) }
        out.append(Data(contentRange.utf8))
        out.append(Data("Connection: close\r\n\r\n".utf8))
        out.append(payload)
        let completed: Bool = out.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < out.count {
                let n = Darwin.send(fd, base.advanced(by: offset), out.count - offset, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                offset += n
            }
            return true
        }
        return (completed, completed && sent206NonEmpty)
    }
}

/// Loopback media server auth verification on isolated simulator:
/// - Artwork and video stream/Range requests carry auth headers and never embed tokens in URLs
/// - 401 stream denial does not fall back to a query-token URL
/// - Cross-origin redirect never forwards sensitive auth headers (distinguishing blocked vs stripped)
@MainActor
final class ZZMediaServerAuthTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openMediaServers(_ app: XCUIApplication) throws {
        let libraryTab = sectionControl(app, "资源库")
        XCTAssertTrue(libraryTab.waitForExistence(timeout: 30), "没有资源库标签")
        libraryTab.tap()
        let entry = try libraryAction(app, "library.serverSummary")
        entry.tap()
        XCTAssertTrue(app.navigationBars["媒体服务器"].waitForExistence(timeout: 15),
                      "应真实进入媒体服务器页面")
        XCTAssertTrue(app.buttons["media.add"].firstMatch.waitForExistence(timeout: 10),
                      "媒体服务器页工具栏应加载完成")
        // Confirm the list body has rendered either the empty state or at least one server row.
        let readyDeadline = Date().addingTimeInterval(10)
        var ready = false
        while Date() < readyDeadline {
            if app.staticTexts["还没有连接服务器"].exists
                || app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'media.server.'")).count > 0 {
                ready = true
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(ready, "媒体服务器列表应呈现空态或已有服务器行")
    }

    private func currentServerIDs(_ app: XCUIApplication) -> Set<String> {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'media.server.'"))
        var ids = Set<String>()
        for row in rows.allElementsBoundByAccessibilityElement where row.exists {
            let id = row.identifier
            if id.hasPrefix("media.server.") {
                ids.insert(id)
            }
        }
        return ids
    }

    private func addServer(_ app: XCUIApplication, address: String, name: String) {
        let addBtn = app.buttons["media.add"].firstMatch.exists
            ? app.buttons["media.add"].firstMatch
            : app.buttons["添加媒体服务器"].firstMatch
        XCTAssertTrue(addBtn.waitForExistence(timeout: 15), "缺少添加媒体服务器按钮")
        addBtn.tap()

        let addressField = app.textFields["media.address"].firstMatch
        XCTAssertTrue(addressField.waitForExistence(timeout: 15), "缺少服务器地址输入框")
        addressField.tap()
        addressField.typeText(address)

        let nameField = app.textFields["名称(可留空)"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "缺少服务器名称输入框")
        nameField.tap()
        nameField.typeText(name)

        let userField = app.textFields["用户名"].firstMatch
        XCTAssertTrue(userField.waitForExistence(timeout: 5), "缺少用户名输入框")
        userField.tap()
        userField.typeText("tester")

        let connect = app.buttons["media.connect"].firstMatch
        for _ in 0..<4 where !(connect.exists && connect.isHittable) { app.swipeUp() }
        XCTAssertTrue(connect.waitForExistence(timeout: 10), "缺少连接按钮")
        connect.tap()
        // Wait for the add-server sheet to finish dismissing before interacting with the list.
        let dismissDeadline = Date().addingTimeInterval(15)
        while Date() < dismissDeadline && app.buttons["media.connect"].firstMatch.exists {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    private func openServerItem(_ app: XCUIApplication, beforeIDs: Set<String>,
                                serverName: String, address: String, itemTitle: String,
                                server: LoopbackEmbyServer,
                                onCreated: (String) -> Void) {
        let deadline = Date().addingTimeInterval(20)
        var addedID: String?
        while Date() < deadline {
            let diff = currentServerIDs(app).subtracting(beforeIDs)
            if diff.count == 1, let only = diff.first {
                addedID = only
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        guard let stableID = addedID else {
            XCTFail("添加后应出现唯一新增服务器行 (auth=\(server.stats().authCount), viewsHits=\(server.stats().viewsHits), viewsAuthed=\(server.stats().viewsAuthed))")
            return
        }
        let row = app.buttons[stableID].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "唯一新增服务器行应存在")
        XCTAssertTrue(row.label.contains(serverName) && row.label.contains(address),
                      "新增服务器行应匹配名称与回环地址")
        // Register cleanup handle immediately BEFORE attempting navigation.
        onCreated(stableID)

        // Wait for add-server sheet to finish dismissing and verify compact geometry.
        let sheetDeadline = Date().addingTimeInterval(10)
        while Date() < sheetDeadline && app.sheets.count > 0 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let appFrame = app.frame
        let rowFrame = row.frame
        let visible = rowFrame.intersection(appFrame)
        print("MEDIA_ROW_GEOM: id=\(stableID) row=\(NSCoder.string(for: rowFrame)) app=\(NSCoder.string(for: appFrame)) visible=\(NSCoder.string(for: visible)) hittable=\(row.isHittable) sheets=\(app.sheets.count)")
        XCTAssertFalse(visible.isNull || visible.width < 20 || visible.height < 10,
                       "新增服务器行不在可见窗口内：row=\(rowFrame) app=\(appFrame)")
        XCTAssertEqual(app.sheets.count, 0, "添加表单应已关闭，不应遮挡服务器行")

        if row.isHittable {
            row.tap()
        } else {
            // Tap the verified visible center of the row when iOS List+swipeActions
            // reports isHittable=false / hitPoint={-1,-1} despite a valid visible frame.
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: visible.midX, dy: visible.midY))
                .tap()
        }

        XCTAssertTrue(app.navigationBars[serverName].waitForExistence(timeout: 15),
                      "点击服务器行后应进入媒体浏览页 \(serverName)")

        let item = app.buttons["media.item.item-7"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 20),
                      "服务器浏览页应列出影片 (viewsHits=\(server.stats().viewsHits), viewsAuthed=\(server.stats().viewsAuthed), itemsHits=\(server.stats().itemsHits), itemsAuthed=\(server.stats().itemsAuthed), 404=\(server.stats().notFoundCount))")
        let itemVisible = item.frame.intersection(app.frame)
        if item.isHittable {
            item.tap()
        } else if !itemVisible.isNull && itemVisible.width >= 20 && itemVisible.height >= 10 {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: itemVisible.midX, dy: itemVisible.midY))
                .tap()
        } else {
            XCTFail("影片行不可见")
        }
    }

    @discardableResult
    private func removeServer(_ app: XCUIApplication, stableID: String?,
                              expectedName: String? = nil, expectedAddress: String? = nil,
                              strict: Bool = false) -> Bool {
        guard let stableID, !stableID.isEmpty else { return !strict }
        for _ in 0..<6 {
            if app.navigationBars["媒体服务器"].exists && app.buttons["media.add"].firstMatch.exists {
                let before = currentServerIDs(app)
                guard before.contains(stableID) else {
                    if strict { XCTFail("严格清理前目标服务器行不在当前列表中") }
                    return !strict
                }
                let list = app.collectionViews.firstMatch.exists
                    ? app.collectionViews.firstMatch : app.tables.firstMatch
                guard list.exists else {
                    if strict { XCTFail("媒体服务器列表容器不存在") }
                    return false
                }
                let matchingRows = list.buttons.matching(NSPredicate(format: "identifier == %@", stableID))
                guard matchingRows.count == 1 else {
                    if strict { XCTFail("列表内目标服务器行不唯一（count=\(matchingRows.count)）") }
                    return false
                }
                let targetRow = matchingRows.element(boundBy: 0)
                if let expectedName, !targetRow.label.contains(expectedName) {
                    if strict { XCTFail("目标行名称与预期不符") }
                    return false
                }
                if let expectedAddress, !targetRow.label.contains(expectedAddress) {
                    if strict { XCTFail("目标行地址与预期不符") }
                    return false
                }
                let matchingCells = list.cells.containing(NSPredicate(format: "identifier == %@", stableID))
                guard matchingCells.count == 1 else {
                    if strict { XCTFail("待删除目标服务器 Cell 不唯一（count=\(matchingCells.count)）") }
                    return false
                }
                let cell = matchingCells.element(boundBy: 0)
                let cellFrame = cell.frame
                let listFrame = list.frame
                cell.swipeLeft(velocity: .slow)
                // Full-swipe may already delete the row; otherwise require a UNIQUE
                // 移除 button inside this list whose frame overlaps this exact cell's
                // vertical span and appears in the revealed trailing action area.
                if currentServerIDs(app).contains(stableID) {
                    let inCell = cell.buttons.matching(NSPredicate(format: "label == '移除'"))
                        .allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
                    let candidates: [XCUIElement]
                    if !inCell.isEmpty {
                        candidates = inCell
                    } else {
                        candidates = list.buttons.matching(NSPredicate(format: "label == '移除'"))
                            .allElementsBoundByIndex.filter { btn in
                                guard btn.exists && btn.isHittable else { return false }
                                let f = btn.frame
                                let verticalOverlap = min(f.maxY, cellFrame.maxY) - max(f.minY, cellFrame.minY)
                                let inTrailingBand = f.midX >= listFrame.midX && f.maxX <= listFrame.maxX + 4
                                return verticalOverlap > 10 && inTrailingBand
                            }
                    }
                    guard candidates.count == 1 else {
                        if strict { XCTFail("列表内目标行移除按钮不唯一（candidates=\(candidates.count)）") }
                        return false
                    }
                    candidates[0].tap()
                }
                let expectedAfter = before.subtracting([stableID])
                let deadline = Date().addingTimeInterval(6)
                while Date() < deadline {
                    if currentServerIDs(app) == expectedAfter { return true }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                }
                if strict { XCTFail("删除目标服务器后集合未按预期收敛（仅应移除目标行且保留其余行）") }
                return false
            }
            let close = app.buttons["关闭"].firstMatch
            if close.exists && close.isHittable { close.tap(); continue }
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists && back.isHittable { back.tap() }
        }
        if strict { XCTFail("未能回到媒体服务器列表完成精确删除") }
        return false
    }

    func testLoopbackMediaServerHeaderAuthAndCleanURLs() throws {
        let marker = "vmk-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let name = "探测甲-" + String(UUID().uuidString.prefix(4))
        let address = "http://127.0.0.1:18741"
        let server = try LoopbackEmbyServer(port: 18741, expectedToken: marker)
        try server.start()
        defer { server.stop() }

        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launchEnvironment["NK_VIDEO_DIAGNOSTIC"] = "1"
        app.launch()
        var createdID: String?
        defer { removeServer(app, stableID: createdID) }

        try openMediaServers(app)
        let beforeIDs = currentServerIDs(app)
        addServer(app, address: address, name: name)
        openServerItem(app, beforeIDs: beforeIDs, serverName: name, address: address,
                       itemTitle: "本地探测片", server: server) { createdID = $0 }

        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            let s = server.stats()
            if s.streamGetHits > 0 && s.streamGetRange206Count > 0 && s.artworkHits > 0 { break }
            if app.staticTexts["media.browser.failure"].firstMatch.exists { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }

        let s = server.stats()
        let hasBrowserFailure = app.staticTexts["media.browser.failure"].firstMatch.exists
        let hasClose = app.buttons["video.close"].firstMatch.exists
        let hasPlayPause = app.buttons["video.playPause"].firstMatch.exists
        let hasFailure = app.staticTexts["video.failure"].firstMatch.exists
            || app.otherElements["video.failure"].firstMatch.exists
        XCTAssertGreaterThan(s.authCount, 0, "应完成认证请求")
        XCTAssertGreaterThan(s.artworkHits, 0, "应发起封面请求")
        XCTAssertTrue(s.artworkAllHadAuth, "封面请求均应携带鉴权头")
        XCTAssertGreaterThan(s.streamGetHits, 0,
                             "播放器应发起 GET 媒体流请求 (art=\(s.artworkHits), head=\(s.streamHeadHits), 404=\(s.notFoundCount), browserFail=\(hasBrowserFailure), close=\(hasClose), playPause=\(hasPlayPause), fail=\(hasFailure), sheets=\(app.sheets.count))")
        XCTAssertGreaterThan(s.streamGetRange206Count, 0, "播放器应发起带 Range 的 GET 请求并收到非空 206")
        XCTAssertTrue(s.streamAllHadAuth, "首请求与 Range 请求均应携带鉴权头")
        XCTAssertTrue(s.streamAllHadEmbyAuth, "原站流请求应明确携带 X-Emby-Authorization")
        XCTAssertFalse(s.anyURLContainedToken, "任何请求 URL 均不得包含凭据标记")
    }

    func testLoopbackMediaServer401RefusalHasNoURLFallback() throws {
        let marker = "vmk-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let name = "拒流-" + String(UUID().uuidString.prefix(4))
        let address = "http://127.0.0.1:18744"
        let server = try LoopbackEmbyServer(
            port: 18744, expectedToken: marker, itemTitle: "受限探测片", rejectStreamWith401: true
        )
        try server.start()
        defer { server.stop() }

        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()
        var createdID: String?
        defer { removeServer(app, stableID: createdID) }

        try openMediaServers(app)
        let beforeIDs = currentServerIDs(app)
        addServer(app, address: address, name: name)
        openServerItem(app, beforeIDs: beforeIDs, serverName: name, address: address,
                       itemTitle: "受限探测片", server: server) { createdID = $0 }

        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline {
            if server.stats().stream401Count > 0 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        // Wait briefly to confirm no retry falls back to a query-token URL.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))

        let s = server.stats()
        XCTAssertGreaterThan(s.stream401Count, 0, "服务器应实际返回 401")
        XCTAssertTrue(s.streamAllHadAuth, "请求应携带鉴权头")
        XCTAssertTrue(s.streamAllHadEmbyAuth, "401 场景请求应明确携带 X-Emby-Authorization")
        XCTAssertFalse(s.anyURLContainedToken, "401 后不得回退到带凭据的 URL")
    }

    func test403StreamRefusalDoesNotFallbackToURLToken() throws {
        let marker = "vmk-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let name = "禁流-" + String(UUID().uuidString.prefix(4))
        let address = "http://127.0.0.1:18748"
        let server = try LoopbackEmbyServer(
            port: 18748, expectedToken: marker, itemTitle: "禁播探测片", rejectStreamStatus: 403
        )
        try server.start()
        defer { server.stop() }

        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()
        var createdID: String?
        defer { removeServer(app, stableID: createdID) }

        try openMediaServers(app)
        let beforeIDs = currentServerIDs(app)
        addServer(app, address: address, name: name)
        openServerItem(app, beforeIDs: beforeIDs, serverName: name, address: address,
                       itemTitle: "禁播探测片", server: server) { createdID = $0 }

        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline {
            if server.stats().stream403Count > 0 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        // Wait briefly to confirm no retry falls back to a query-token URL.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))

        let s = server.stats()
        XCTAssertGreaterThan(s.stream403Count, 0, "服务器应实际返回 403")
        XCTAssertEqual(s.stream401Count, 0, "403 场景不应误计 401")
        XCTAssertTrue(s.streamAllHadAuth, "403 场景请求应携带鉴权头")
        XCTAssertTrue(s.streamAllHadEmbyAuth, "403 场景请求应明确携带 X-Emby-Authorization")
        XCTAssertFalse(s.anyURLContainedToken, "403 后不得回退到带凭据的 URL")
        XCTAssertEqual(s.notFoundCount, 0, "403 场景不应出现未知回退路径")
        XCTAssertTrue(removeServer(app, stableID: createdID, expectedName: name,
                                   expectedAddress: address, strict: true))
        createdID = nil
        print("MEDIA_403_VERIFIED: stream403=\(s.stream403Count) allAuthed=\(s.streamAllHadEmbyAuth) urlClean=\(!s.anyURLContainedToken)")
    }

    func testActiveRewindAndReplayPersistsAndReopensAtRewoundPosition() throws {
        let marker = "vmk-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let name = "回退-" + String(UUID().uuidString.prefix(4))
        let address = "http://127.0.0.1:18749"
        let server = try LoopbackEmbyServer(
            port: 18749, expectedToken: marker, itemTitle: "回退探测片",
            initialPositionTicks: 65_000_000, dynamicResumeFromUserData: true
        )
        try server.start()
        defer { server.stop() }

        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launchEnvironment["NK_VIDEO_DIAGNOSTIC"] = "1"
        app.launch()
        var createdID: String?
        defer { removeServer(app, stableID: createdID) }

        func parseClockSeconds(_ text: String) -> Int? {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2 { return parts[0] * 60 + parts[1] }
            if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
            return nil
        }

        func readElapsed() -> Int? {
            let el = app.staticTexts["video.elapsed"].firstMatch
            if !el.exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            guard el.waitForExistence(timeout: 6) else { return nil }
            return parseClockSeconds(el.label)
        }

        func readRequestedStart() -> Double? {
            let diag = app.staticTexts["video.diagnostic"].firstMatch
            if !diag.exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            guard diag.waitForExistence(timeout: 6) else { return nil }
            for token in diag.label.split(separator: " ") where token.hasPrefix("start=") {
                if let val = Double(token.dropFirst(6)) { return val }
            }
            return nil
        }

        func closePlayer() {
            let closeBtn = app.buttons["video.close"].firstMatch
            if !closeBtn.exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            if closeBtn.waitForExistence(timeout: 8), closeBtn.isHittable {
                closeBtn.tap()
            } else {
                app.swipeDown()
            }
        }

        try openMediaServers(app)
        let beforeIDs = currentServerIDs(app)
        addServer(app, address: address, name: name)
        openServerItem(app, beforeIDs: beforeIDs, serverName: name, address: address,
                       itemTitle: "回退探测片", server: server) { createdID = $0 }

        // 1. Confirm requestedStart=6.0 (truncated from 65_000_000 ticks), non-empty 206, and clock strictly > 6s.
        var start1: Double?
        var clock1 = -1
        let startDeadline = Date().addingTimeInterval(15)
        while Date() < startDeadline {
            if start1 == nil { start1 = readRequestedStart() }
            if let c = readElapsed(), c > 6 { clock1 = c }
            if start1 != nil && clock1 > 6 && server.stats().streamGetRange206Count > 0 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertEqual(start1 ?? -1, 6.0, accuracy: 0.1, "首轮请求起点应为 6.0s（65_000_000 ticks 截断）")
        XCTAssertGreaterThan(server.stats().streamGetRange206Count, 0, "首轮应收到非空 206 媒体流")
        XCTAssertGreaterThan(clock1, 6, "首轮播放时钟应严格越过 6s 请求起点")

        // 2. Actively tap video.back15 (后退 15 秒) to rewind, observe clock <= 2s AND forward
        // advance (>= 1s, strictly > rewoundSec when starting at 0), then close.
        let back15 = app.buttons["video.back15"].firstMatch
        if !back15.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(back15.waitForExistence(timeout: 8), "播放器应提供后退 15 秒控件")
        back15.tap()
        var rewoundSec = 99
        let rewindDeadline = Date().addingTimeInterval(8)
        while Date() < rewindDeadline {
            if let s = readElapsed(), s <= 2 { rewoundSec = s; break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        XCTAssertLessThanOrEqual(rewoundSec, 2, "主动点击后退 15 秒后播放时钟应回退至 0-2s")
        var advancedAfterRewind: Int?
        let advDeadline = Date().addingTimeInterval(5)
        while Date() < advDeadline {
            if let s = readElapsed(), s > rewoundSec, s >= 1 {
                advancedAfterRewind = s
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        let confirmedAdvanced = try XCTUnwrap(
            advancedAfterRewind,
            "回退后必须观测到严格大于首读(\(rewoundSec)s)且 >= 1s 的第二个正向推进样本"
        )
        closePlayer()

        let ud1Deadline = Date().addingTimeInterval(12)
        while Date() < ud1Deadline {
            if server.stats().userDataHits > 0 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let s1 = server.stats()
        XCTAssertGreaterThan(s1.userDataHits, 0, "回退关闭后应回写 UserData")
        XCTAssertEqual(s1.userDataTicks.count, s1.userDataHits, "首轮不得存在未解析的 UserData 报告")
        XCTAssertTrue(s1.userDataAllAuthed, "回退 UserData 须带鉴权头")
        let rewoundTicks = s1.userDataTicks.last ?? -1
        XCTAssertGreaterThanOrEqual(rewoundTicks, 10_000_000, "回退推进后上报 ticks(\(rewoundTicks)) 应 >= 1s")
        XCTAssertLessThan(rewoundTicks, 40_000_000,
                          "回退推进后上报 ticks(\(rewoundTicks)) 应 < 4s（远低于原 6.5s 起点）")

        // 3. Navigate back to MediaServersView and re-enter the same stable-ID server so
        // MediaBrowserView fetches a fresh authenticated directory returning the updated low ticks.
        let backToServers = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backToServers.waitForExistence(timeout: 10), "应能从媒体浏览页返回服务器列表")
        backToServers.tap()
        XCTAssertTrue(app.navigationBars["媒体服务器"].waitForExistence(timeout: 15), "应返回媒体服务器列表")
        guard let stableID = createdID else { XCTFail("缺少服务器稳定 ID"); return }
        let itemsBeforeReenter = server.stats().itemsHits
        let itemsAuthedBeforeReenter = server.stats().itemsAuthed
        let serverRow = app.buttons[stableID].firstMatch
        XCTAssertTrue(serverRow.waitForExistence(timeout: 10), "重新进入前应能找到目标服务器行")
        serverRow.tap()

        let reloadDeadline = Date().addingTimeInterval(15)
        while Date() < reloadDeadline {
            let cur = server.stats()
            if cur.itemsHits > itemsBeforeReenter && cur.itemsAuthed > itemsAuthedBeforeReenter { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let reloaded = server.stats()
        XCTAssertGreaterThan(reloaded.itemsHits, itemsBeforeReenter, "重进服务器应重新拉取目录")
        XCTAssertGreaterThan(reloaded.itemsAuthed, itemsAuthedBeforeReenter, "重进目录请求须带鉴权头")
        XCTAssertEqual(reloaded.lastReturnedItemTicks, rewoundTicks, "重进目录应返回刚回写的低位 ticks")

        let itemRow = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH 'media.item.' AND label CONTAINS %@", "回退探测片"))
            .firstMatch
        XCTAssertTrue(itemRow.waitForExistence(timeout: 15), "重进媒体浏览页后应能再次看到目标影片")
        let beforeReopen = server.stats()
        let expectedReopenStart = Double(rewoundTicks / 10_000_000)
        itemRow.tap()

        var start2: Double?
        var reopenClock = -1
        let reopenDeadline = Date().addingTimeInterval(15)
        while Date() < reopenDeadline {
            let cur = server.stats()
            if cur.streamGetHits > beforeReopen.streamGetHits && cur.streamGetRange206Count > beforeReopen.streamGetRange206Count {
                if start2 == nil { start2 = readRequestedStart() }
                if let c = readElapsed(), c > Int(expectedReopenStart) { reopenClock = c }
                if start2 != nil && reopenClock > Int(expectedReopenStart) { break }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertEqual(start2 ?? -1, expectedReopenStart, accuracy: 0.1,
                       "重开请求起点应等于低位 ticks 截断值(\(expectedReopenStart)s，且书架 5s 门槛不拉回 6.5s)")
        XCTAssertGreaterThan(server.stats().streamGetHits, beforeReopen.streamGetHits, "重开应发起新增 GET 流请求")
        XCTAssertGreaterThan(server.stats().streamGetRange206Count, beforeReopen.streamGetRange206Count, "重开应收到新增非空 206")
        XCTAssertGreaterThan(reopenClock, Int(expectedReopenStart), "重开播放时钟应严格越过本轮请求起点")
        closePlayer()

        let ud2Deadline = Date().addingTimeInterval(12)
        while Date() < ud2Deadline {
            if server.stats().userDataHits > beforeReopen.userDataHits { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let s2 = server.stats()
        XCTAssertGreaterThan(s2.userDataHits, beforeReopen.userDataHits, "重播关闭后应产生新一轮 UserData 回写")
        XCTAssertEqual(s2.userDataTicks.count, s2.userDataHits, "全程不得存在未解析的 UserData 报告")
        let newTicks2 = Array(s2.userDataTicks.dropFirst(beforeReopen.userDataTicks.count))
        XCTAssertFalse(newTicks2.isEmpty, "第二轮必须产生新增有效 userDataTicks")
        let secondReportedTicks = newTicks2.last ?? -1
        XCTAssertGreaterThan(secondReportedTicks, Int64(expectedReopenStart * 10_000_000),
                             "第二轮上报 ticks(\(secondReportedTicks)) 须严格超过本轮请求起点(\(Int64(expectedReopenStart * 10_000_000)))")
        XCTAssertTrue(s2.userDataAllAuthed && s2.streamAllHadEmbyAuth && !s2.anyURLContainedToken)

        // 4. Strict cleanup.
        XCTAssertTrue(removeServer(app, stableID: createdID, expectedName: name,
                                   expectedAddress: address, strict: true))
        createdID = nil
        print("MEDIA_REWIND_VERIFIED: start1=\(start1 ?? -1) clock1=\(clock1)s rewound=\(rewoundSec)s->\(confirmedAdvanced)s ticks1=\(rewoundTicks) start2=\(start2 ?? -1) reopenClock=\(reopenClock)s ticks2=\(secondReportedTicks) itemsAuthed=\(reloaded.itemsAuthed) userData=\(s2.userDataHits)/\(s2.userDataTicks.count) allAuthed=\(s2.streamAllHadEmbyAuth) urlClean=\(!s2.anyURLContainedToken)")
    }

    func testLoopbackMediaServerCrossOriginRedirectNeverLeaksAuth() throws {
        let marker = "vmk-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let name = "跳转-" + String(UUID().uuidString.prefix(4))
        let address = "http://127.0.0.1:18742"
        let target = try LoopbackEmbyServer(port: 18743, expectedToken: marker)
        let origin = try LoopbackEmbyServer(
            port: 18742, expectedToken: marker, itemTitle: "跳转探测片",
            redirectStreamTo: "http://127.0.0.1:18743/redirect-target"
        )
        try target.start()
        try origin.start()
        defer { origin.stop(); target.stop() }

        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launch()
        var createdID: String?
        defer { removeServer(app, stableID: createdID) }

        try openMediaServers(app)
        let beforeIDs = currentServerIDs(app)
        addServer(app, address: address, name: name)
        openServerItem(app, beforeIDs: beforeIDs, serverName: name, address: address,
                       itemTitle: "跳转探测片", server: origin) { createdID = $0 }

        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if origin.stats().streamGetHits > 0 && target.stats().redirectCount > 0 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }

        let os = origin.stats()
        let ts = target.stats()
        XCTAssertGreaterThan(os.streamGetHits, 0, "源服务器应收到 GET 流请求")
        XCTAssertTrue(os.streamAllHadAuth, "源服务器流请求应携带鉴权头")
        XCTAssertTrue(os.streamAllHadEmbyAuth, "源服务器应明确收到 X-Emby-Authorization")
        XCTAssertGreaterThan(ts.redirectCount, 0, "跨源跳转目标应实际收到跳转请求，不能以 0 次到达冒充剥离验证")
        XCTAssertFalse(os.anyURLContainedToken, "源服务器 URL 不得含凭据标记")
        XCTAssertFalse(ts.anyURLContainedToken, "跨源跳转 URL 不得含凭据标记")
        XCTAssertFalse(ts.anyRedirectReceivedToken, "跨源跳转不得转发凭据标记")
        XCTAssertFalse(ts.anyRedirectReceivedSensitiveHeader, "跨源跳转不得出现任何敏感鉴权头名")
        print("MEDIA_REDIRECT_OUTCOME: originGetStreams=\(os.streamGetHits) originHead=\(os.streamHeadHits) targetRedirects=\(ts.redirectCount) targetAuthLeaked=\(ts.anyRedirectReceivedToken) targetSensitiveHeader=\(ts.anyRedirectReceivedSensitiveHeader)")
    }

    func testLoopbackMediaHubAndContinueWatchingWithProgressWriteback() throws {
        let marker = "vmk-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let name = "中心-" + String(UUID().uuidString.prefix(4))
        let address = "http://127.0.0.1:18745"
        // Start at 5.5s (> PlaybackProgress.startGrace = 5s, well below 95% of 10s clip.mp4)
        // so advancing playback produces a strictly greater, still-resumable position.
        let initialTicks: Int64 = 55_000_000
        let server = try LoopbackEmbyServer(port: 18745, expectedToken: marker,
                                            itemTitle: "中心探测片", initialPositionTicks: initialTicks)
        try server.start()
        defer { server.stop() }

        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launchEnvironment["NK_VIDEO_DIAGNOSTIC"] = "1"
        app.launch()
        var createdID: String?
        defer { removeServer(app, stableID: createdID) }

        // 1. Add loopback server and capture its stable ID.
        try openMediaServers(app)
        let beforeIDs = currentServerIDs(app)
        addServer(app, address: address, name: name)
        let addDeadline = Date().addingTimeInterval(20)
        while Date() < addDeadline {
            let diff = currentServerIDs(app).subtracting(beforeIDs)
            if diff.count == 1, let only = diff.first { createdID = only; break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertNotNil(createdID, "应记录新增服务器唯一 ID")

        // 2. Navigate back to 资源库 -> MediaHubView (`library.mediaHub`) and play from Hub.
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.waitForExistence(timeout: 10), back.isHittable { back.tap() }
        let hubEntry = try libraryAction(app, "library.mediaHub", returningUp: true)
        hubEntry.tap()

        let hubRow = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH 'mediaHub.entry.' AND label CONTAINS %@", "中心探测片"))
            .firstMatch
        XCTAssertTrue(hubRow.waitForExistence(timeout: 20), "媒体中心应列出服务器探测片")
        let hubVisible = hubRow.frame.intersection(app.frame)
        if hubRow.isHittable {
            hubRow.tap()
        } else if !hubVisible.isNull && hubVisible.width >= 20 && hubVisible.height >= 10 {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: hubVisible.midX, dy: hubVisible.midY))
                .tap()
        } else {
            XCTFail("媒体中心影片行不可见")
        }

        // Wait for authenticated GET + non-empty 206 Range stream from MediaHubView.
        let streamDeadline = Date().addingTimeInterval(15)
        while Date() < streamDeadline {
            let s = server.stats()
            if s.streamGetHits > 0 && s.streamGetRange206Count > 0 && s.artworkHits > 0 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let s1 = server.stats()
        XCTAssertGreaterThan(s1.artworkHits, 0, "MediaHubView 应发起鉴权封面请求")
        XCTAssertTrue(s1.artworkAllHadAuth)
        XCTAssertGreaterThan(s1.streamGetHits, 0, "MediaHubView 应发起 GET 媒体流请求")
        XCTAssertGreaterThan(s1.streamGetRange206Count, 0, "MediaHubView 应收到非空 206 Range")
        XCTAssertTrue(s1.streamAllHadEmbyAuth, "MediaHubView 流请求应携带 X-Emby-Authorization")
        XCTAssertFalse(s1.anyURLContainedToken, "MediaHubView URL 不得含凭据标记")

        // Let playback advance past 5.5s (while staying under 95% of 10s clip.mp4),
        // then close player to trigger UserData writeback.
        RunLoop.current.run(until: Date().addingTimeInterval(2.0))
        let closeBtn = app.buttons["video.close"].firstMatch
        if !closeBtn.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        if closeBtn.waitForExistence(timeout: 8), closeBtn.isHittable {
            closeBtn.tap()
        } else {
            app.swipeDown()
        }

        // Strictly assert POST /Users/u1/Items/item-7/UserData with X-Emby-Authorization & PlaybackPositionTicks > initialTicks.
        let reportDeadline = Date().addingTimeInterval(12)
        while Date() < reportDeadline {
            if server.stats().userDataHits > 0 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let s2 = server.stats()
        XCTAssertGreaterThan(s2.userDataHits, 0, "关闭播放器后应实际发起 POST /Users/u1/Items/item-7/UserData")
        XCTAssertTrue(s2.userDataAllAuthed, "每次 UserData 写入均须携带 X-Emby-Authorization")
        XCTAssertEqual(s2.userDataTicks.count, s2.userDataHits, "每次 UserData 请求体均须包含合法非负整型 PlaybackPositionTicks")
        let firstReportedTicks = s2.userDataTicks.last ?? 0
        XCTAssertGreaterThan(firstReportedTicks, initialTicks,
                             "首轮播放应实际推进并超过注入点 5.5s（\(firstReportedTicks) > \(initialTicks)）")
        XCTAssertLessThan(firstReportedTicks, 95_000_000, "首轮结束点应在 95% 片尾之前以保持可续播")
        XCTAssertFalse(s2.anyURLContainedToken, "任何请求 URL 均不得包含凭据标记")

        // 3. Switch to 发现 tab and tap RexContinueWatching row, sampling baseline right before tap.
        let discoverTab = sectionControl(app, "发现")
        XCTAssertTrue(discoverTab.waitForExistence(timeout: 20), "缺少发现标签")
        discoverTab.tap()

        let rexRow = app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH 'rex.continueWatching.row.' AND label CONTAINS %@", "中心探测片"))
            .firstMatch
        for _ in 0..<6 where !(rexRow.exists && rexRow.isHittable) { app.swipeUp() }
        XCTAssertTrue(rexRow.waitForExistence(timeout: 20), "发现页继续观看应显示刚播过的服务器影片")
        let beforeRex = server.stats()
        rexRow.tap()

        let rexStreamDeadline = Date().addingTimeInterval(15)
        while Date() < rexStreamDeadline {
            let cur = server.stats()
            if cur.streamGetHits > beforeRex.streamGetHits && cur.streamGetRange206Count > beforeRex.streamGetRange206Count { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let s3 = server.stats()
        XCTAssertGreaterThan(s3.streamGetHits, beforeRex.streamGetHits, "点击 RexContinueWatching 应发起新增 GET 续播流请求")
        XCTAssertGreaterThan(s3.streamGetRange206Count, beforeRex.streamGetRange206Count, "续播应发起带 Range 的 GET 并返回非空 206")
        XCTAssertTrue(s3.streamAllHadEmbyAuth, "续播流请求应携带 X-Emby-Authorization")
        XCTAssertFalse(s3.anyURLContainedToken, "续播 URL 不得含凭据标记")

        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        if !closeBtn.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        if closeBtn.waitForExistence(timeout: 8), closeBtn.isHittable {
            closeBtn.tap()
        } else {
            app.swipeDown()
        }
        let rexReportDeadline = Date().addingTimeInterval(12)
        while Date() < rexReportDeadline {
            if server.stats().userDataHits > beforeRex.userDataHits { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let s4 = server.stats()
        XCTAssertGreaterThan(s4.userDataHits, beforeRex.userDataHits, "续播关闭后应发起新增 UserData 进度回写")
        XCTAssertTrue(s4.userDataAllAuthed, "续播 UserData 回写须携带 X-Emby-Authorization")
        XCTAssertTrue(s4.streamAllHadEmbyAuth, "全程流请求均须携带 X-Emby-Authorization")
        XCTAssertFalse(s4.anyURLContainedToken, "全程任何请求 URL 均不得包含凭据标记")
        XCTAssertEqual(s4.userDataTicks.count, s4.userDataHits)
        XCTAssertGreaterThanOrEqual(s4.userDataTicks.last ?? 0, firstReportedTicks,
                                    "续播上报刻度应不早于首轮结束点")
        print("MEDIA_HUB_AND_REX_VERIFIED: hubUserData=\(s2.userDataHits) firstTicks=\(firstReportedTicks) rexDeltaGet=\(s3.streamGetHits - beforeRex.streamGetHits) rexDelta206=\(s3.streamGetRange206Count - beforeRex.streamGetRange206Count) rexDeltaUserData=\(s4.userDataHits - beforeRex.userDataHits) lastTicks=\(s4.userDataTicks.last ?? 0) allAuthed=\(s4.userDataAllAuthed && s4.streamAllHadEmbyAuth) urlClean=\(!s4.anyURLContainedToken)")
    }

    private func requestedStart(_ app: XCUIApplication) -> Double? {
        let line = app.descendants(matching: .any)
            .matching(identifier: "video.diagnostic").firstMatch
        guard line.waitForExistence(timeout: 15) else { return nil }
        guard let range = line.label.range(of: "start=") else { return nil }
        return Double(line.label[range.upperBound...].split(separator: " ").first ?? "")
    }

    private func playedSeconds(_ app: XCUIApplication) -> Int? {
        let duration = app.descendants(matching: .any)
            .matching(identifier: "video.duration").firstMatch
        if !duration.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            guard duration.waitForExistence(timeout: 10) else { return nil }
        }
        let clock = duration.value as? String ?? ""
        let parts = clock.split(separator: ":")
        let numbers = parts.compactMap { Int($0) }
        guard !numbers.isEmpty, numbers.count == parts.count else { return nil }
        return numbers.reduce(0) { $0 * 60 + $1 }
    }

    private func closePlayer(_ app: XCUIApplication) {
        let closeBtn = app.buttons["video.close"].firstMatch
        if !closeBtn.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        if closeBtn.waitForExistence(timeout: 8), closeBtn.isHittable {
            closeBtn.tap()
        } else {
            app.swipeDown()
        }
    }

    private func openServerByStableID(_ app: XCUIApplication, stableID: String,
                                      displayName: String, server: LoopbackEmbyServer) {
        let row = app.buttons[stableID].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "应存在目标服务器行")
        let visible = row.frame.intersection(app.frame)
        if row.isHittable {
            row.tap()
        } else if !visible.isNull && visible.width >= 20 && visible.height >= 10 {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: visible.midX, dy: visible.midY))
                .tap()
        } else {
            XCTFail("目标服务器行不可见")
        }
        XCTAssertTrue(app.navigationBars[displayName].waitForExistence(timeout: 15),
                      "应进入媒体浏览页")
        let item = app.buttons["media.item.item-7"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 20),
                      "媒体浏览页应列出 item-7 (viewsAuthed=\(server.stats().viewsAuthed), itemsAuthed=\(server.stats().itemsAuthed))")
        let itemVisible = item.frame.intersection(app.frame)
        if item.isHittable {
            item.tap()
        } else if !itemVisible.isNull && itemVisible.width >= 20 && itemVisible.height >= 10 {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: itemVisible.midX, dy: itemVisible.midY))
                .tap()
        } else {
            XCTFail("影片行不可见")
        }
    }

    /// Two servers sharing the exact same display name and `item-7`, on dedicated
    /// loopback ports 18746 & 18747 with distinct virtual tokens and distinguishable
    /// start positions. Verifies `video.diagnostic` `start=`, clock advancement,
    /// per-server UserData writeback isolation, and identity preservation across relaunch.
    func testSameNameDualServersResumeAndWritebackIsolation() throws {
        let markerA = "vmk-a-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let markerB = "vmk-b-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let sharedName = "同名双库-" + String(UUID().uuidString.prefix(4))
        let addrA = "http://127.0.0.1:18746"
        let addrB = "http://127.0.0.1:18747"

        // Server A starts at 5.1s (truncated to 5s); Server B starts at 7.1s (7s).
        // Each server also watches for the other server's virtual token in any URL or header.
        let serverA = try LoopbackEmbyServer(port: 18746, expectedToken: markerA,
                                             itemTitle: "同ID片", initialPositionTicks: 51_000_000,
                                             forbiddenToken: markerB)
        let serverB = try LoopbackEmbyServer(port: 18747, expectedToken: markerB,
                                             itemTitle: "同ID片", initialPositionTicks: 71_000_000,
                                             forbiddenToken: markerA)
        try serverA.start()
        defer { serverA.stop() }
        try serverB.start()
        defer { serverB.stop() }

        let app = XCUIApplication()
        app.launchEnvironment["NK_INTERFACE_DIR"] = "interface-" + UUID().uuidString.lowercased()
        app.launchEnvironment["NK_VIDEO_DIAGNOSTIC"] = "1"
        app.launch()
        var idA: String?
        var idB: String?
        defer {
            removeServer(app, stableID: idB)
            removeServer(app, stableID: idA)
        }

        // 1. Add both servers with the SAME display name, verify unique ID + display name + address before registering cleanup.
        try openMediaServers(app)
        let initialIDs = currentServerIDs(app)
        let beforeA = initialIDs
        addServer(app, address: addrA, name: sharedName)
        let dA = Date().addingTimeInterval(20)
        var foundA: String?
        while Date() < dA {
            let diff = currentServerIDs(app).subtracting(beforeA)
            if diff.count == 1, let only = diff.first { foundA = only; break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        guard let stableA = foundA else { XCTFail("未获取服务器 A 唯一 ID"); return }
        let rowA = app.buttons[stableA].firstMatch
        XCTAssertTrue(rowA.waitForExistence(timeout: 10))
        XCTAssertTrue(rowA.label.contains(sharedName) && rowA.label.contains(addrA),
                      "服务器 A 行应匹配共享名称与端口 18746")
        idA = stableA

        let beforeB = currentServerIDs(app)
        addServer(app, address: addrB, name: sharedName)
        let dB = Date().addingTimeInterval(20)
        var foundB: String?
        while Date() < dB {
            let diff = currentServerIDs(app).subtracting(beforeB)
            if diff.count == 1, let only = diff.first { foundB = only; break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        guard let stableB = foundB else { XCTFail("未获取服务器 B 唯一 ID"); return }
        let rowB = app.buttons[stableB].firstMatch
        XCTAssertTrue(rowB.waitForExistence(timeout: 10))
        XCTAssertTrue(rowB.label.contains(sharedName) && rowB.label.contains(addrB),
                      "服务器 B 行应匹配共享名称与端口 18747")
        idB = stableB
        XCTAssertNotEqual(stableA, stableB, "同名双服务器应拥有不同唯一 ID")

        // 2. Play item-7 on Server A: assert start=5.0, observed clock >= 6s, GET+206+UserData ONLY to A.
        openServerByStableID(app, stableID: stableA, displayName: sharedName, server: serverA)
        let startA1 = requestedStart(app)
        XCTAssertEqual(startA1, 5.0, "服务器 A 首播起点应由 51_000_000 ticks 截整为 5.0s")
        var clockA1: Int?
        let advA = Date().addingTimeInterval(15)
        while Date() < advA {
            if let sec = playedSeconds(app), sec >= 6 { clockA1 = sec; break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertGreaterThanOrEqual(clockA1 ?? -1, 6, "服务器 A 首轮播放时钟应明确推进至 >= 6s")
        closePlayer(app)

        let waitUA = Date().addingTimeInterval(12)
        while Date() < waitUA {
            if serverA.stats().userDataHits > 0 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let sA1 = serverA.stats()
        let sB0 = serverB.stats()
        XCTAssertGreaterThan(sA1.streamGetHits, 0, "服务器 A 首轮应收到 GET 流请求")
        XCTAssertGreaterThan(sA1.streamGetRange206Count, 0, "服务器 A 首轮应收到非空 206 Range")
        XCTAssertGreaterThan(sA1.userDataHits, 0, "服务器 A 应收到 UserData 回写")
        XCTAssertEqual(sA1.userDataTicks.count, sA1.userDataHits, "服务器 A 每次 UserData 均须含合法非负整型刻度")
        XCTAssertTrue(sA1.userDataAllAuthed && sA1.streamAllHadEmbyAuth)
        let savedTicksA = sA1.userDataTicks.last ?? 0
        XCTAssertGreaterThan(savedTicksA, 51_000_000, "服务器 A 回写刻度应严格高于服务端原值 5.1s")
        let expectedResumeA = Double((Double(savedTicksA) / 10_000_000.0).rounded())
        XCTAssertGreaterThan(expectedResumeA, 5.0, "服务器 A 四舍五入保存点应严格高于服务端原值 5.0s，避免 max 掩盖未保存")
        XCTAssertLessThan(expectedResumeA, 9.5, "服务器 A 保存点应低于 95% 片尾保持可续播")
        XCTAssertEqual(sB0.streamGetHits, 0, "播放 A 时服务器 B 不应收到流请求")
        XCTAssertEqual(sB0.userDataHits, 0, "播放 A 时服务器 B 不应收到 UserData 写入")

        // Back to MediaServersView, play item-7 on Server B: assert start=7.0, observed clock >= 8s, ONLY to B.
        let backBtn = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backBtn.waitForExistence(timeout: 10))
        backBtn.tap()
        openServerByStableID(app, stableID: stableB, displayName: sharedName, server: serverB)
        let startB1 = requestedStart(app)
        XCTAssertEqual(startB1, 7.0, "服务器 B 首播起点应由 71_000_000 ticks 截整为 7.0s")
        var clockB1: Int?
        let advB = Date().addingTimeInterval(15)
        while Date() < advB {
            if let sec = playedSeconds(app), sec >= 8 { clockB1 = sec; break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertGreaterThanOrEqual(clockB1 ?? -1, 8, "服务器 B 首轮播放时钟应明确推进至 >= 8s")
        closePlayer(app)

        let waitUB = Date().addingTimeInterval(12)
        while Date() < waitUB {
            if serverB.stats().userDataHits > 0 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let sA_afterB = serverA.stats()
        let sB1 = serverB.stats()
        XCTAssertGreaterThan(sB1.streamGetHits, 0, "服务器 B 首轮应收到 GET 流请求")
        XCTAssertGreaterThan(sB1.streamGetRange206Count, 0, "服务器 B 首轮应收到非空 206 Range")
        XCTAssertGreaterThan(sB1.userDataHits, 0, "服务器 B 应收到 UserData 回写")
        XCTAssertEqual(sB1.userDataTicks.count, sB1.userDataHits, "服务器 B 每次 UserData 均须含合法非负整型刻度")
        XCTAssertTrue(sB1.userDataAllAuthed && sB1.streamAllHadEmbyAuth)
        let savedTicksB = sB1.userDataTicks.last ?? 0
        XCTAssertGreaterThan(savedTicksB, 71_000_000, "服务器 B 回写刻度应严格高于服务端原值 7.1s")
        let expectedResumeB = Double((Double(savedTicksB) / 10_000_000.0).rounded())
        XCTAssertGreaterThan(expectedResumeB, 7.0, "服务器 B 四舍五入保存点应严格高于服务端原值 7.0s，避免 max 掩盖未保存")
        XCTAssertLessThan(expectedResumeB, 9.5, "服务器 B 保存点应低于 95% 片尾保持可续播")
        XCTAssertNotEqual(expectedResumeA, expectedResumeB, "A 与 B 的保存续播点应彼此可区分")
        XCTAssertEqual(sA_afterB.streamGetHits, sA1.streamGetHits, "播放 B 时服务器 A 不应收到新增流请求")
        XCTAssertEqual(sA_afterB.userDataHits, sA1.userDataHits, "播放 B 时服务器 A 不应收到新增 UserData")

        // 3. Cold relaunch: verify both same-name servers resume at their own saved start=, advance clock, and isolate writebacks.
        app.terminate()
        app.launch()
        try openMediaServers(app)

        let preResumeA_A = serverA.stats()
        let preResumeA_B = serverB.stats()
        openServerByStableID(app, stableID: stableA, displayName: sharedName, server: serverA)
        let startA2 = requestedStart(app)
        XCTAssertEqual(startA2, expectedResumeA,
                       "重启后服务器 A 续播 start= 应精确匹配 A 的四舍五入保存点（非原 5s 或 B 进度）")
        var clockA2: Int?
        let waitStreamA2 = Date().addingTimeInterval(15)
        while Date() < waitStreamA2 {
            let cur = serverA.stats()
            if cur.streamGetHits > preResumeA_A.streamGetHits && cur.streamGetRange206Count > preResumeA_A.streamGetRange206Count,
               let sec = playedSeconds(app), sec >= Int(expectedResumeA) {
                clockA2 = sec
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertNotNil(clockA2, "重启续播 A 应观测到实际播放时钟")
        // Allow brief sub-second playback advancement past requested start before closing.
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        closePlayer(app)
        let waitUA2 = Date().addingTimeInterval(12)
        while Date() < waitUA2 {
            if serverA.stats().userDataHits > preResumeA_A.userDataHits { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let postResumeA_A = serverA.stats()
        let postResumeA_B = serverB.stats()
        let newTicksA2 = Array(postResumeA_A.userDataTicks.dropFirst(preResumeA_A.userDataTicks.count))
        XCTAssertGreaterThan(postResumeA_A.streamGetHits, preResumeA_A.streamGetHits)
        XCTAssertGreaterThan(postResumeA_A.streamGetRange206Count, preResumeA_A.streamGetRange206Count)
        XCTAssertGreaterThan(postResumeA_A.userDataHits, preResumeA_A.userDataHits)
        XCTAssertEqual(postResumeA_A.userDataTicks.count, postResumeA_A.userDataHits)
        XCTAssertTrue(newTicksA2.contains { $0 > Int64((startA2 ?? 0) * 10_000_000) },
                      "重启续播 A 的新增 UserData 刻度应严格大于起播点 \(Int64((startA2 ?? 0) * 10_000_000))，实际 \(newTicksA2)")
        XCTAssertEqual(postResumeA_B.streamGetHits, preResumeA_B.streamGetHits, "重启续播 A 不得向 B 发流请求")
        XCTAssertEqual(postResumeA_B.userDataHits, preResumeA_B.userDataHits, "重启续播 A 不得向 B 写 UserData")

        // Back and resume Server B after relaunch.
        let backBtn2 = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(backBtn2.waitForExistence(timeout: 10))
        backBtn2.tap()
        let preResumeB_A = serverA.stats()
        let preResumeB_B = serverB.stats()
        openServerByStableID(app, stableID: stableB, displayName: sharedName, server: serverB)
        let startB2 = requestedStart(app)
        XCTAssertEqual(startB2, expectedResumeB,
                       "重启后服务器 B 续播 start= 应精确匹配 B 的四舍五入保存点（非原 7s 或 A 进度）")
        var clockB2: Int?
        let waitStreamB2 = Date().addingTimeInterval(15)
        while Date() < waitStreamB2 {
            let cur = serverB.stats()
            if cur.streamGetHits > preResumeB_B.streamGetHits && cur.streamGetRange206Count > preResumeB_B.streamGetRange206Count,
               let sec = playedSeconds(app), sec >= Int(expectedResumeB) {
                clockB2 = sec
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertNotNil(clockB2, "重启续播 B 应观测到实际播放时钟")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        closePlayer(app)
        let waitUB2 = Date().addingTimeInterval(12)
        while Date() < waitUB2 {
            if serverB.stats().userDataHits > preResumeB_B.userDataHits { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let postResumeB_A = serverA.stats()
        let postResumeB_B = serverB.stats()
        let newTicksB2 = Array(postResumeB_B.userDataTicks.dropFirst(preResumeB_B.userDataTicks.count))
        XCTAssertGreaterThan(postResumeB_B.streamGetHits, preResumeB_B.streamGetHits)
        XCTAssertGreaterThan(postResumeB_B.streamGetRange206Count, preResumeB_B.streamGetRange206Count)
        XCTAssertGreaterThan(postResumeB_B.userDataHits, preResumeB_B.userDataHits)
        XCTAssertEqual(postResumeB_B.userDataTicks.count, postResumeB_B.userDataHits)
        XCTAssertTrue(newTicksB2.contains { $0 > Int64((startB2 ?? 0) * 10_000_000) },
                      "重启续播 B 的新增 UserData 刻度应严格大于起播点 \(Int64((startB2 ?? 0) * 10_000_000))，实际 \(newTicksB2)")
        XCTAssertEqual(postResumeB_A.streamGetHits, preResumeB_A.streamGetHits, "重启续播 B 不得向 A 发流请求")
        XCTAssertEqual(postResumeB_A.userDataHits, preResumeB_A.userDataHits, "重启续播 B 不得向 A 写 UserData")
        XCTAssertTrue(postResumeB_A.streamAllHadEmbyAuth && postResumeB_A.userDataAllAuthed)
        XCTAssertTrue(postResumeB_B.streamAllHadEmbyAuth && postResumeB_B.userDataAllAuthed)
        XCTAssertFalse(postResumeB_A.anyURLContainedToken || postResumeB_B.anyURLContainedToken)
        XCTAssertFalse(postResumeB_A.anyForbiddenTokenSeen, "服务器 A 不得在任何 URL 或请求头收到 B 的虚拟令牌")
        XCTAssertFalse(postResumeB_B.anyForbiddenTokenSeen, "服务器 B 不得在任何 URL 或请求头收到 A 的虚拟令牌")

        // 4. Return to MediaServersView, prove both A & B exist, remove B (keeping A),
        // remove A (restoring initialIDs), then cold-relaunch and confirm list readiness + original set.
        let backToList = app.navigationBars.buttons.element(boundBy: 0)
        if !app.navigationBars["媒体服务器"].exists, backToList.waitForExistence(timeout: 10) {
            backToList.tap()
        }
        XCTAssertTrue(app.navigationBars["媒体服务器"].waitForExistence(timeout: 15))
        let beforeCleanup = currentServerIDs(app)
        XCTAssertTrue(beforeCleanup.contains(stableA) && beforeCleanup.contains(stableB),
                      "严格清理前应同时存在服务器 A 与 B")

        XCTAssertTrue(removeServer(app, stableID: stableB, expectedName: sharedName,
                                   expectedAddress: addrB, strict: true))
        idB = nil
        XCTAssertEqual(currentServerIDs(app), initialIDs.union([stableA]), "删除 B 后应仅少 B 且保留 A 与原集合")
        XCTAssertTrue(removeServer(app, stableID: stableA, expectedName: sharedName,
                                   expectedAddress: addrA, strict: true))
        idA = nil
        XCTAssertEqual(currentServerIDs(app), initialIDs, "删除 A 后应恢复原服务器集合")

        app.terminate()
        app.launch()
        try openMediaServers(app)
        let afterRelaunch = currentServerIDs(app)
        XCTAssertEqual(afterRelaunch, initialIDs, "冷启后应恢复原服务器集合且无本轮行")
        if initialIDs.isEmpty {
            XCTAssertTrue(app.staticTexts["还没有连接服务器"].waitForExistence(timeout: 10),
                          "原集合为空时冷启后应明确呈现空态")
        }

        print("DUAL_SERVER_VERIFIED: startA=\(startA1 ?? -1)->\(startA2 ?? -1) clockA=\(clockA1 ?? -1)/\(clockA2 ?? -1) newTicksA2=\(newTicksA2) startB=\(startB1 ?? -1)->\(startB2 ?? -1) clockB=\(clockB1 ?? -1)/\(clockB2 ?? -1) newTicksB2=\(newTicksB2) userDataA=\(postResumeB_A.userDataHits) userDataB=\(postResumeB_B.userDataHits) crossTokenLeaked=false allAuthed=true urlClean=true")
    }
}
