import Foundation
import OSLog
import UIKit

// Diagnostic branch only. The simulator runner enables this by placing a marker
// in the seeded app container. Each process appends to the same file after launch.
enum BoardDropTrace {
    private static let log = Logger(subsystem: "com.laincat.nekularity", category: "BoardDropTrace")
    private static let directory = URL.documentsDirectory
    static let enabled = FileManager.default.fileExists(atPath: directory.appending(path: "enable-board-drop-trace").path)
    private static let file = directory.appending(path: "board-drop-events.log")
    private static let lock = NSLock()

    static func event(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        let line = "\(Date.now.timeIntervalSince1970) pid=\(ProcessInfo.processInfo.processIdentifier) \(message())"
        log.notice("\(line, privacy: .public)")
        lock.withLock {
            if !FileManager.default.fileExists(atPath: file.path) {
                _ = FileManager.default.createFile(atPath: file.path, contents: nil)
            }
            guard let writer = try? FileHandle(forWritingTo: file) else { return }
            defer { try? writer.close() }
            _ = try? writer.seekToEnd()
            try? writer.write(contentsOf: Data((line + "\n").utf8))
        }
    }

    // SwiftUI owns when this value is requested. This does not by itself prove
    // the platform started a drag session or delivered its data to a destination.
    static func payload(_ id: String) -> String {
        event("payload.evaluated id=\(id)")
        return id
    }
}

// Observe existing platform recognizers via additional target/actions. No gesture
// recognizer, delegate, interaction, preview, or hit-test surface is replaced.
@MainActor
final class BoardGestureObserver: NSObject {
    static let shared = BoardGestureObserver()
    private let observed = NSHashTable<UIGestureRecognizer>.weakObjects()

    func attach() {
        guard BoardDropTrace.enabled else { return }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var views: [UIView] = windows.map { $0 as UIView }
        var count = 0
        while let view = views.popLast() {
            views.append(contentsOf: view.subviews)
            for interaction in view.interactions where interaction is UIDragInteraction || interaction is UIDropInteraction {
                BoardDropTrace.event("interaction.installed type=\(type(of: interaction)) owner=\(type(of: view)) frame=\(view.convert(view.bounds, to: view.window))")
            }
            for recognizer in view.gestureRecognizers ?? [] {
                let name = String(describing: type(of: recognizer)).lowercased()
                guard recognizer is UILongPressGestureRecognizer || name.contains("drag") || name.contains("lift") ||
                        name.contains("drop") || (view as? UIScrollView)?.panGestureRecognizer === recognizer else { continue }
                guard !observed.contains(recognizer) else { continue }
                observed.add(recognizer)
                recognizer.addTarget(self, action: #selector(changed(_:)))
                count += 1
            }
        }
        BoardDropTrace.event("recognizers.observed count=\(count) total=\(observed.allObjects.count)")
    }

    @objc private func changed(_ recognizer: UIGestureRecognizer) {
        guard recognizer.state != .changed else { return }
        BoardDropTrace.event("gesture.state type=\(type(of: recognizer)) state=\(recognizer.state.rawValue) point=\(recognizer.location(in: recognizer.view?.window))")
    }
}
