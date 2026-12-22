#if DEBUG && targetEnvironment(simulator)
import Foundation
import Observation
import SwiftUI
import WebKit
@testable import NekularityKit

/// Test only the production prompt presenter. Do not construct AppModel,
/// open a profile, or share a persistent WebKit store with the app.
struct SourcePromptFixture: App {
    static let mode = ProcessInfo.processInfo.environment["NK_SOURCE_PROMPT_TEST"]
    @State private var run = PromptRun()

    var body: some Scene {
        WindowGroup {
            VStack {
                if let receipt = run.receipt {
                    Text(verbatim: receipt)
                        .accessibilityIdentifier("prompt.fixture.receipt")
                        .accessibilityValue(Text(verbatim: run.diagnostics))
                } else { Text("Prompt fixture") }
            }
            .sourcePrompts(run.center)
            .onChange(of: run.center.queue.current?.id) { _, _ in run.presented() }
            .task { run.start() }
        }
    }
}

@MainActor @Observable
private final class PromptRun {
    private let cookies = CookieJars(file: nil)
    @ObservationIgnored lazy var center = PromptCenter(cookies: cookies, userAgent: "Nekularity-Prompt-UI-Test")
    private let partition = CookiePartition.comic("prompt_fixture")
    private let url = URL(string: "http://127.0.0.1:18731/login")!
    private var replies: [String] = []
    private var started = false
    private var restored = false
    private var failure: String?
    private(set) var diagnostics = ""
    @ObservationIgnored private var sawFollow = false
    @ObservationIgnored private var ignoredOldReply = false
    @ObservationIgnored private var expiredGeneration: Int?
    @ObservationIgnored private var previous: PromptCenter.Prompt?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private var decorated: UUID?

    var receipt: String? {
        if let failure { return failure }
        let expected = SourcePromptFixture.mode == "queue" ? 3 : 6
        guard replies.count >= expected, center.queue.current == nil else { return nil }
        return replies.sorted().joined(separator: ",")
    }

    private func answer(_ key: String, _ value: Int?) {
        replies.append(key + "=" + (value.map { String($0) } ?? "nil"))
    }

    func start() {
        guard !started else { return }
        started = true
        if SourcePromptFixture.mode == "queue" {
            Task { @MainActor in
                let result = await center.askChoice(title: "选择章节", options: ["第一章", "第二章"], initialIndex: 0)
                answer("choice", result)
            }
        } else {
            Task { @MainActor in await verify(fresh: false) }
        }
    }

    private func verify(fresh: Bool) async {
        do {
            let json = #"{"url":"\#(url.absoluteString)","kind":"webview","partition":"\#(partition)","sameHost":true,"requiredCookies":["prompt_clearance"]}"#
            let challenge = try OrderedJSONDecoder.decode(Challenge.self, from: json)
            let generation = cookies.generation(partition)
            let result = await center.verify(challenge)
            if fresh {
                let returned = result != nil
                let received = cookies.header(partition: partition, url: url) == "prompt_clearance=fresh"
                let renewed = expiredGeneration.map { $0 != generation } == true
                let current = cookies.accepts(partition, generation: generation)
                diagnostics = "returned=\(returned),cookie=\(received),renewed=\(renewed),current=\(current)"
                let passed = returned && received && renewed && current
                replies.append(passed ? "fresh=accepted" : "fresh=failed")
            } else { replies.append(result == nil ? "old=nil" : "old=unexpected") }
        } catch { failure = error.localizedDescription }
    }

    /// Start the next request while its predecessor is still visible. Replaying
    /// the displaced reply also exercises the ID check after a sheet changes.
    func presented() {
        guard let item = center.queue.current else { return }
        if let prior = previous, prior.id != item.id {
            switch prior.kind {
            case .choice(_, _, _, let reply): reply(99)
            case .text(_, _, _, let reply): reply("late")
            case .verify(_, let reply): reply(VerificationOutcome(userAgent: "late"))
            case .dialog: break
            }
            center.queue.cancel(id: prior.id)
            guard center.queue.current?.id == item.id else { failure = "Stale callback advanced the queue"; return }
            if case .text = prior.kind { ignoredOldReply = true }
        }
        previous = item
        switch item.kind {
        case .choice(let title, _, _, _) where title == "选择章节":
            Task { @MainActor in
                let result = await center.askText(title: "填写备注", imageURL: nil, errorMessage: nil)
                replies.append("text=" + (result ?? "nil"))
            }
        case .text:
            Task { @MainActor in await follow() }
        case .choice(let title, _, _, _) where title == "下一步":
            sawFollow = true
        case .verify(let session, _):
            if !restored {
                Task { @MainActor in
                    let result = await center.askChoice(title: "不应显示", options: ["Queued"], initialIndex: nil)
                    answer("queued", result)
                }
            }
            let id = item.id
            observation = session.webView.observe(\.title, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in await self?.pageChanged(id) }
            }
        default: break
        }
    }

    private func follow() async {
        let result = await center.askChoice(title: "下一步", options: ["继续阅读"], initialIndex: nil)
        if SourcePromptFixture.mode == "queue" {
            diagnostics = "queued=\(sawFollow),oldIgnored=\(ignoredOldReply),taskCancelled=\(Task.isCancelled),accepting=\(center.queue.accepting)"
        }
        answer("follow", result)
        if restored { await verify(fresh: true) }
    }

    /// Add controls only to LegacyBaselineHTTP's local /login page. The
    /// positive control goes through the real WKNavigationDelegate and rule.
    private func pageChanged(_ id: UUID) async {
        guard let item = center.queue.current, item.id == id, case .verify(let session, _) = item.kind,
              session.webView.url == url else { return }
        let web = session.webView
        do {
            if web.title == "Callback Probe", decorated != id {
                decorated = id
                let label = restored ? "Complete fresh verification" : "Expire fixture session"
                let action = restored ? "document.cookie='prompt_clearance=fresh; path=/'; location.reload()" : "document.title='Expire'"
                _ = try await web.evaluateJavaScript("""
                    (() => {
                      function mount() {
                        const button = document.createElement('button');
                        button.innerText = '\(label)'; button.style = 'font-size:18px;padding:20px';
                        button.onclick = () => { \(action) };
                        document.body.prepend(button);
                      }
                      if (document.body) mount();
                      else document.addEventListener('DOMContentLoaded', mount, {once:true});
                      return true;
                    })()
                    """) as? Bool
            } else if web.title == "Expire", !restored {
                observation = nil
                let oldGeneration = cookies.generation(partition)
                expiredGeneration = oldGeneration
                try cookies.beginRemoval(partition)
                center.suspendForSwitch()
                let blocked = await center.askChoice(title: "不应显示", options: ["Blocked"], initialIndex: nil)
                answer("blocked", blocked)
                try cookies.finishRemoval(partition, commit: false)
                center.resumeAfterFailedSwitch()
                restored = true
                _ = try await web.evaluateJavaScript("document.cookie='prompt_clearance=late; path=/'; true") as? Bool
                let late = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard late.contains(where: { $0.name == "prompt_clearance" && $0.value == "late" }),
                      !cookies.importCookies(partition: partition, late, generation: oldGeneration),
                      cookies.header(partition: partition, url: url) == nil else {
                    failure = "Stale cookie was missing or accepted"
                    return
                }
                replies.append("stale=rejected")
                await follow()
            }
        } catch { failure = error.localizedDescription }
    }
}
#endif
