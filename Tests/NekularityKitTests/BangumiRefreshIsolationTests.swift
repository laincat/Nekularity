import Foundation
import Testing
@testable import NekularityKit

/// The delayed transport intentionally ignores cancellation. These cases drive
/// the real client decoders and store through a controlled order of completions.
@MainActor
@Suite("Bangumi refresh isolation")
struct BangumiRefreshIsolationTests {
    private actor Pause {
        private var waiting: CheckedContinuation<Void, Never>?
        private var entered: CheckedContinuation<Void, Never>?
        private var used = false

        func holdFirst() async -> Bool {
            guard !used else { return false }
            used = true
            await withCheckedContinuation { continuation in
                waiting = continuation
                entered?.resume()
                entered = nil
            }
            return true
        }

        func wait() async {
            if !used { await withCheckedContinuation { entered = $0 } }
        }

        func release() { waiting?.resume(); waiting = nil }
    }

    private actor Endpoint {
        let account = Pause()
        let collection = Pause()
        let replacement = Pause()
        private(set) var filters: [Int?] = []
        private let pauseAccount: Bool
        private let pauseReplacement: Bool
        private let failOld: Bool
        private let failReplacement: Bool

        init(pauseAccount: Bool = false, pauseReplacement: Bool = false, failOld: Bool = false, failReplacement: Bool = false) {
            self.pauseAccount = pauseAccount
            self.pauseReplacement = pauseReplacement
            self.failOld = failOld
            self.failReplacement = failReplacement
        }

        func send(_ request: BangumiClient.Request) async throws -> BangumiClient.Response {
            let parts = try #require(URLComponents(string: request.url))
            let auth = request.headers["Authorization"]
            let user = auth == "Bearer fixture-B" ? 2 : 1
            switch parts.path {
            case "/calendar":
                #expect(auth == nil)
                return .init(status: 200, body: Data(#"[{"weekday":{"id":1,"cn":"Monday"},"items":[]}]"#.utf8))
            case "/v0/me":
                if pauseAccount, await account.holdFirst(), failOld { return .init(status: 401) }
                if auth == "Bearer rejected" { return .init(status: 403) }
                return .init(status: 200, body: Data("{\"id\":\(user),\"username\":\"u\(user)\"}".utf8))
            case "/v0/users/-/collections":
                let rawFilter = parts.queryItems?.first { $0.name == "type" }?.value
                let filter = rawFilter.flatMap { Int($0) }
                filters.append(filter)
                let number = filters.count
                if !pauseAccount, await collection.holdFirst(), failOld { return .init(status: 401) }
                if number == 2, pauseReplacement { _ = await replacement.holdFirst() }
                if number == 2, failReplacement { return .init(status: 403) }
                let json = "{\"data\":[{\"subject_id\":\(100 * user + number),\"type\":\(filter ?? 3)}]}"
                return .init(status: 200, body: Data(json.utf8))
            case "/v0/users/-/collections/12", "/v0/users/-/collections/12/episodes":
                return .init(status: 204)
            default:
                Issue.record("Unexpected fixture request")
                return .init(status: 404)
            }
        }
    }

    private func makeStore(_ endpoint: Endpoint) -> BangumiStore {
        BangumiStore(tokens: MemoryBangumiTokenStore(token: "fixture-A")) { token in
            BangumiClient(token: token) { try await endpoint.send($0) }
        }
    }

    @Test func signOutWhileReadingAccountNeverStartsCollections() async {
        for failure in [false, true] {
            let endpoint = Endpoint(pauseAccount: true, failOld: failure)
            let store = makeStore(endpoint)
            let request = Task { await store.refresh(type: .doing) }
            await endpoint.account.wait()
            store.signOut()
            #expect(!store.busy)
            await endpoint.account.release()
            await request.value
            let filters = await endpoint.filters
            #expect(filters.isEmpty)
            #expect(!store.hasToken && store.user == nil && store.collections.isEmpty)
            #expect(store.failure == nil && !store.busy)
        }
    }

    @Test func signedOutCollectionReplyCannotReviveAccountOrOverwriteCalendar() async {
        for failure in [false, true] {
            let endpoint = Endpoint(failOld: failure)
            let store = makeStore(endpoint)
            let request = Task { await store.refresh(type: .doing) }
            await endpoint.collection.wait()
            store.signOut()
            await store.loadCalendar()
            await endpoint.collection.release()
            await request.value
            #expect(store.user == nil && store.collections.isEmpty && !store.hasToken)
            #expect(store.failure == nil && !store.busy)
            #expect(store.calendar.first?.label == "Monday")
        }
    }

    @Test func returningToTheSameTokenCannotReviveItsFirstRefresh() async {
        for failure in [false, true] {
            let endpoint = Endpoint(failOld: failure)
            let store = makeStore(endpoint)
            let request = Task { await store.refresh(type: .wish) }
            await endpoint.collection.wait()
            await store.signIn(token: "fixture-B")
            #expect(store.user?.id == 2 && store.collections.first?.subjectID == 202)
            await store.signIn(token: "fixture-A")
            #expect(store.user?.id == 1 && store.collections.first?.subjectID == 103)
            await endpoint.collection.release()
            await request.value
            #expect(store.user?.id == 1 && store.collections.first?.subjectID == 103)
            #expect(store.failure == nil && !store.busy)
        }
    }

    @Test func olderFilterCannotEndTheNewerRequestOrPublishItsFailure() async {
        for failure in [false, true] {
            let endpoint = Endpoint(pauseReplacement: true, failOld: failure)
            let store = makeStore(endpoint)
            let old = Task { await store.refresh(type: .doing) }
            await endpoint.collection.wait()
            let newest = Task { await store.refresh(type: .done) }
            await endpoint.replacement.wait()
            await endpoint.collection.release()
            await old.value
            #expect(store.busy && store.user == nil && store.collections.isEmpty && store.failure == nil)
            await endpoint.replacement.release()
            await newest.value
            #expect(!store.busy && store.user?.id == 1)
            #expect(store.collections.first?.type == .done && store.collections.first?.subjectID == 102)
        }
    }

    @Test func lateSuccessCannotClearTheNewAccountsCurrentFailure() async {
        let endpoint = Endpoint(failReplacement: true)
        let store = makeStore(endpoint)
        let old = Task { await store.refresh(type: .doing) }
        await endpoint.collection.wait()
        await store.signIn(token: "fixture-B")
        let latest = store.failure
        #expect(latest?.contains("拒绝") == true)
        await endpoint.collection.release()
        await old.value
        #expect(store.failure == latest && store.user?.id == 2 && store.collections.isEmpty && !store.busy)
    }

    @Test func cancellationBetweenRequestsPreventsTheCollectionCall() async {
        let endpoint = Endpoint(pauseAccount: true)
        let store = makeStore(endpoint)
        let request = Task { await store.refresh(type: .doing) }
        await endpoint.account.wait()
        request.cancel()
        await endpoint.account.release()
        await request.value
        let filters = await endpoint.filters
        #expect(filters.isEmpty)
        #expect(!store.busy && store.failure == nil && store.user == nil)
    }

    @Test func latestFilterAndPostEditRefreshRemainSelected() async {
        let endpoint = Endpoint()
        let store = makeStore(endpoint)
        let old = Task { await store.refresh(type: .doing) }
        await endpoint.collection.wait()
        await store.refresh(type: .onHold)
        await endpoint.collection.release()
        await old.value
        #expect(store.collections.first?.type == .onHold)
        await store.set(type: .wish, for: 12)
        await store.markWatched(subjectID: 12, episodeID: 8)
        let filters = await endpoint.filters
        #expect(filters == [3, 4, 4, 4])
        #expect(store.collections.first?.type == .onHold && !store.busy)
    }

    @Test func cancelledCurrentRequestDoesNotPublishSuccessOrErrorAndCanRetry() async {
        for failure in [false, true] {
            let endpoint = Endpoint(failOld: failure)
            let store = makeStore(endpoint)
            let old = Task { await store.refresh(type: .doing) }
            await endpoint.collection.wait()
            old.cancel()
            await endpoint.collection.release()
            await old.value
            #expect(store.user == nil && store.collections.isEmpty && store.failure == nil && !store.busy)
            await store.refresh()
            #expect(store.user?.id == 1 && store.collections.first?.subjectID == 102)
        }
    }

    @Test func lateTokenValidationCannotUndoSignOutOrSupersedeNewLogin() async {
        for replace in [false, true] {
            let endpoint = Endpoint(pauseAccount: true)
            let store = makeStore(endpoint)
            let old = Task { await store.signIn(token: "fixture-A") }
            await endpoint.account.wait()
            if replace { await store.signIn(token: "fixture-B") } else { store.signOut() }
            await endpoint.account.release()
            await old.value
            #expect(store.hasToken == replace)
            #expect(store.user?.id == (replace ? 2 : nil))
            #expect(store.collections.count == (replace ? 1 : 0))
            #expect(store.failure == nil && !store.busy)
        }
    }

    @Test func changedPackageCredentialBetweenAccountAndCollectionsStopsTheRefresh() async throws {
        let pause = Pause()
        let accounts = MemoryServiceAccounts()
        let id = KnownServiceID.bangumi
        try accounts.set(service: id, key: "access_token", value: "fixture-A")
        let bridge = ServicePackageBridge(accounts: accounts, find: { _ in
            ServiceRecord(id: id, name: id, version: "1", origin: "fixture", sha256: nil,
                          installed: "fixture", dir: "", permissions: ["network", "secrets"])
        }, grants: { _ in ["network", "secrets"] }, run: { _, method, _, _, _ in
            guard method == "account.me" else {
                Issue.record("A stale account triggered a second request with another credential")
                return #"{"items":[]}"#
            }
            _ = await pause.holdFirst()
            return #"{"id":1,"username":"old"}"#
        })
        let store = BangumiStore(tokens: MemoryBangumiTokenStore(), serviceBridge: bridge) { token in
            BangumiClient(token: token) { _ in Issue.record("Unexpected native request"); return .init(status: 500) }
        }
        let old = Task { await store.refresh(type: .doing) }
        await pause.wait()
        try accounts.set(service: id, key: "access_token", value: "fixture-B")
        await pause.release()
        await old.value
        #expect(store.user == nil && store.collections.isEmpty && !store.busy && store.failure == nil)
    }

    @Test func failedReplacementKeepsLastConfirmedAccountAndItsCollections() async {
        let endpoint = Endpoint()
        let store = makeStore(endpoint)
        let initial = Task { await store.refresh(type: .doing) }
        await endpoint.collection.wait()
        await endpoint.collection.release()
        await initial.value
        await store.signIn(token: "rejected")
        #expect(store.user?.id == 1 && store.collections.first?.subjectID == 101)
        #expect(store.failure?.contains("拒绝") == true && !store.busy)
        await store.refresh(type: .doing)
        #expect(store.user?.id == 1 && store.collections.first?.subjectID == 102 && store.failure == nil)
    }

    @Test func currentFailureIsVisibleAndNextRefreshRecovers() async {
        let endpoint = Endpoint(failOld: true)
        let store = makeStore(endpoint)
        let current = Task { await store.refresh(type: .wish) }
        await endpoint.collection.wait()
        await endpoint.collection.release()
        await current.value
        #expect(store.failure?.contains("令牌") == true && !store.busy)
        await store.refresh(type: .done)
        #expect(store.failure == nil && store.collections.first?.type == .done)
    }
}
