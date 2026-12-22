import Foundation

/// Cancellation during cookie setup can precede the WebView's wait. Latch it
/// so a later start cannot leave a continuation waiting for a stopped page.
@MainActor
final class VerificationWait {
    private var continuation: CheckedContinuation<VerificationOutcome?, Never>?
    private(set) var finished = false

    func wait(start: () -> Void) async -> VerificationOutcome? {
        await withCheckedContinuation { waiter in
            guard !finished, continuation == nil else { waiter.resume(returning: nil); return }
            continuation = waiter
            start()
        }
    }

    func finish(_ outcome: VerificationOutcome?, stop: () -> Void) {
        guard !finished else { return }
        finished = true
        stop()
        continuation?.resume(returning: outcome)
        continuation = nil
    }
}

#if canImport(WebKit)
import WebKit

/// Drives a WKWebView through a human-verification page.
///
/// The view shows `challenge.url`; after each navigation it checks Core's
/// done rule: none of `absentMarkers` in the page HTML, every
/// `requiredCookies` present, and every `requiredQueryParams` in the URL —
/// whichever of those the rule actually lists. Then it copies the WebView's cookies for the
/// challenge host into the partition's jar and reports the WebView's
/// User-Agent, which Cloudflare binds clearance to.
///
/// Each verification uses a non-persistent data store, so pages never see
/// another source's cookies.
@MainActor
public final class VerificationSession: NSObject, WKNavigationDelegate {
    public let challenge: Challenge
    public let webView: WKWebView
    private let cookies: CookieJars
    private let completion = VerificationWait()
    private var finished: Bool { completion.finished }

    private let generation: Int

    public init(challenge: Challenge, cookies: CookieJars, userAgent: String?) {
        self.challenge = challenge
        self.cookies = cookies
        generation = cookies.generation(challenge.partition)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        if let userAgent { webView.customUserAgent = userAgent }
    }

    /// Loads the page and waits until it is passed (what the clearance carries)
    /// or `cancel()` is called (nil).
    public func run() async -> VerificationOutcome? {
        guard !finished, let url = URL(string: challenge.url),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        // Send the cookies the partition already has, so a session the
        // source started is continued rather than replaced.
        let store = webView.configuration.websiteDataStore.httpCookieStore
        for c in cookies.cookies(partition: challenge.partition, url: url) {
            var props: [HTTPCookiePropertyKey: Any] = [.name: c.name, .value: c.value, .path: c.path ?? "/",
                                                       .domain: c.domain ?? url.host() ?? ""]
            if let e = c.expires, e > 0 { props[.expires] = Date(timeIntervalSince1970: TimeInterval(e) / 1000) }
            if c.secure == true { props[.secure] = "TRUE" }
            if let hc = HTTPCookie(properties: props) { await store.setCookie(hc) }
            guard !finished else { return nil }
        }
        return await completion.wait { webView.load(URLRequest(url: url)) }
    }

    public func cancel() { finish(nil) }

    private func finish(_ outcome: VerificationOutcome?) {
        completion.finish(outcome) { webView.stopLoading() }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { await check() }
    }

    /// Some challenges finish with script instead of a navigation, so the
    /// check also repeats briefly after each load.
    private func check() async {
        for _ in 0..<10 where !finished {
            if await passed() { return }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func passed() async -> Bool {
        guard let url = webView.url, let host = url.host()?.lowercased() else { return false }
        let html = (try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? ""
        guard !finished else { return true }
        let all = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        guard !finished else { return true }
        let relevant = all.filter { c in
            let d = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return host == d || host.hasSuffix("." + d)
        }
        let guardedHost = URL(string: challenge.url)?.host()
        let conditions = ChallengeRule.Conditions(html: html, url: url,
                                                  cookieNames: Set(relevant.map(\.name)),
                                                  guardedHost: guardedHost)
        guard conditions.satisfied(absentMarkers: challenge.absentMarkers ?? [],
                                   requiredCookies: challenge.requiredCookies ?? [],
                                   requiredQueryParams: challenge.requiredQueryParams ?? [],
                                   sameHost: challenge.sameHost ?? false)
        else { return false }
        let ua = webView.customUserAgent?.isEmpty == false ? webView.customUserAgent
            : (try? await webView.evaluateJavaScript("navigator.userAgent") as? String)
        guard !finished else { return true }
        guard cookies.importCookies(partition: challenge.partition, relevant, generation: generation) else { return false }
        // A rule that names parameters means the clearance is in the URL: the
        // retry has to repeat them, so they travel back with the User-Agent.
        var query: [String: String] = [:]
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        for want in challenge.requiredQueryParams ?? [] {
            if let v = items.first(where: { $0.name == want })?.value, !v.isEmpty { query[want] = v }
        }
        finish(VerificationOutcome(userAgent: ua ?? "", query: query))
        return true
    }
}
#endif
