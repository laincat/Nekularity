import Foundation
import NekularityKit

/// What one live-source pass saw, written where CI can read it.
///
/// A UI test drives the app, but it runs in another process: it can see that a
/// result card appeared, not that Core said "18 results"; it can see a page
/// drawn, not the pixel size and byte count it decoded from. Those numbers are
/// the difference between "did not crash" and "read the source", so the app
/// writes them down itself.
///
/// Off unless the tests pass `NK_SOURCE_PROBE=1` on launch, and compiled out of
/// release builds entirely. Nothing here changes what the app does: every line
/// is written after the work has already happened.
enum SourceProbe {
    /// Whether to record. A launch environment variable the interface tests set,
    /// and `false` in every build a person installs.
    static let isOn: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["NK_SOURCE_PROBE"] == "1"
        #else
        return false
        #endif
    }()

    private static let label = "source-probe"

    /// Appends one line to `Documents/source-probe.log`.
    ///
    /// Opened per line on purpose: this is written from the main actor and from
    /// the image loader's decode task, and a shared handle would need a lock for
    /// the few dozen lines one run produces.
    static func log(_ line: String) {
        guard isOn,
              let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        let url = folder.appendingPathComponent("\(label).log")
        let text = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: text)
        } else {
            try? text.write(to: url)
        }
    }

    /// Milliseconds since `start`, for the per-step times in the log.
    static func since(_ start: Date) -> Int {
        Int((Date().timeIntervalSince(start) * 1000).rounded())
    }

    /// Reports every page the loader decodes. Covers go through the same loader,
    /// so the report says which kind it was — a cover proves the network, not
    /// that a chapter's pages arrive.
    static func observeDecodes(_ loader: ImageLoader) {
        guard isOn else { return }
        Task {
            await loader.reportDecodes { key, width, height, bytes in
                let kind = key.isThumbnail ? "thumbnail" : "page"
                log("step=decode source=\(key.source) kind=\(kind) px=\(width)x\(height) bytes=\(bytes)")
            }
        }
    }

    /// One line per failed step, so a run that stops leaves the reason on disk
    /// rather than only in a screenshot.
    static func failed(_ step: String, source: String, error: Error) {
        log("step=\(step)-failed source=\(source) error=\(CoreError.readable(error.localizedDescription))")
    }
}
