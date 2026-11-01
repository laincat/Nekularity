import Foundation
import Testing
@testable import NekularityKit

#if canImport(WebKit)
/// Which cookies a finished login hands to the source.
///
/// The login page also loads third parties, and their cookies are not part of a
/// login the source asked for. The desktop client applies the same rule, and both
/// are written here because getting it wrong is silent: the source simply carries
/// another site's cookie into every later request.
@Suite("Webview login cookies")
struct WebviewLoginCookieTests {
    private func cookie(_ name: String, domain: String) -> HTTPCookie {
        var props: [HTTPCookiePropertyKey: Any] = [.name: name, .value: "v", .path: "/"]
        if !domain.isEmpty { props[.domain] = domain }
        return HTTPCookie(properties: props)!
    }

    @Test func keepsTheLoginSiteAndDropsThirdParties() {
        let all = [cookie("session", domain: "forums.e-hentai.org"),
                   cookie("shared", domain: ".e-hentai.org"),
                   cookie("other", domain: "analytics.test"),
                   cookie("hostonly", domain: "")]
        let kept = WebviewLoginSession.cookiesForHosts(all, hosts: ["forums.e-hentai.org"])
        #expect(Set(kept.map(\.name)) == ["session", "shared", "hostonly"])
    }

    /// A leading dot covers the host and its subdomains and nothing that merely
    /// looks similar.
    @Test func theDotRuleIsExact() {
        let all = [cookie("sub", domain: ".nhentai.net"),
                   cookie("lookalike", domain: ".notnhentai.net"),
                   cookie("sibling", domain: "evilnhentai.net")]
        let kept = WebviewLoginSession.cookiesForHosts(all, hosts: ["nhentai.net"])
        #expect(kept.map(\.name) == ["sub"])
    }

    /// A login can finish on another host than it started on, so both count.
    @Test func coversTheStartingAndFinishingHost() {
        let all = [cookie("forum", domain: "forums.mangadex.org"),
                   cookie("site", domain: "mangadex.org"),
                   cookie("shared", domain: ".mangadex.org"),
                   cookie("other", domain: "analytics.test")]
        let kept = WebviewLoginSession.cookiesForHosts(all, hosts: ["forums.mangadex.org", "mangadex.org"])
        #expect(Set(kept.map(\.name)) == ["forum", "site", "shared"])
    }

    /// No host means no cookies, rather than all of them.
    @Test func noHostKeepsNothing() {
        let all = [cookie("a", domain: "x.test")]
        #expect(WebviewLoginSession.cookiesForHosts(all, hosts: []).isEmpty)
    }
}
#endif
