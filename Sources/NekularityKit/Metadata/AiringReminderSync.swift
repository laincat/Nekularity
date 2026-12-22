import Foundation
import Observation

@MainActor
public protocol AiringReminderCenter: AnyObject {
    func requestAuthorisation() async throws -> Bool
    func isAuthorised() async -> Bool
    func pendingIDs() async -> [String]
    func remove(_ ids: [String])
    func add(_ item: PlannedReminder) async throws
}

/// One coordinator per app model. Preparing a candidate has no effect on the
/// active writer or notification center. Activate only after a committed switch.
@MainActor
public final class AiringReminderCoordinator {
    fileprivate let center: any AiringReminderCenter
    fileprivate weak var current: AiringReminderSync?
    private var writing = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init(center: any AiringReminderCenter) { self.center = center }

    public func prepare(directory: URL) -> AiringReminderSync {
        AiringReminderSync(owner: self, directory: directory)
    }

    @discardableResult
    public func activate(_ session: AiringReminderSync,
                         plan: @escaping @MainActor () async throws -> [PlannedReminder]) -> Task<Void, Never> {
        guard session.owner === self, !session.opened else { return Task {} }
        session.opened = true
        current?.makePlan = nil
        session.makePlan = plan
        current = session
        return session.restore(plan: plan)
    }

    /// Serialize device writes across openings. An already accepted add cannot
    /// be recalled until it has returned to the caller and can be enumerated.
    fileprivate func acquire() async {
        if writing { await withCheckedContinuation { waiting.append($0) } }
        writing = true
    }

    fileprivate func release() {
        if waiting.isEmpty { writing = false }
        else { waiting.removeFirst().resume() }
    }

    static func ownedProfile(_ id: String) -> String? {
        let parts = id.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "airing.v2", !parts[1].isEmpty, !parts[2].isEmpty,
              parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        return String(parts[1])
    }
}

@MainActor @Observable
public final class AiringReminderSync {
    public enum Action: Sendable { case enable, sync, cancelAll }
    public private(set) var enabled = false
    public private(set) var authorised = false
    public private(set) var pending = 0
    public private(set) var message: String?

    fileprivate let owner: AiringReminderCoordinator
    @ObservationIgnored fileprivate var opened = false
    @ObservationIgnored fileprivate var makePlan: (@MainActor () async throws -> [PlannedReminder])?
    @ObservationIgnored private var latest = UUID()
    private let preference: URL?
    private let profile: String
    private var center: any AiringReminderCenter { owner.center }
    private var prefix: String { "airing.v2:" + profile + ":" }

    fileprivate init(owner: AiringReminderCoordinator, directory: URL) {
        self.owner = owner
        profile = directory.lastPathComponent
        let file = directory.appending(path: "airing-enabled.json")
        preference = file
        if let bytes = try? Data(contentsOf: file) {
            enabled = (try? JSONDecoder().decode(Bool.self, from: bytes)) == true
        }
    }

    /// Standalone clients have a separate namespace and never claim legacy IDs.
    public init(center: any AiringReminderCenter) {
        owner = AiringReminderCoordinator(center: center)
        preference = nil
        profile = "standalone"
        opened = true
        owner.current = self
    }

    fileprivate func restore(plan: @escaping @MainActor () async throws -> [PlannedReminder]) -> Task<Void, Never> {
        let id = latest
        return Task { @MainActor in
            // Do this even if the user has already tapped sync in the new
            // opening. No user action may cancel cleanup of the old account.
            await owner.acquire()
            let ids = await center.pendingIDs()
            if owner.current === self {
                let stale = ids.filter { key in
                    guard let source = AiringReminderCoordinator.ownedProfile(key) else { return false }
                    return source != profile || !enabled
                }
                if !stale.isEmpty { center.remove(stale) }
            }
            owner.release()
            guard owner.current === self, latest == id, enabled else { return }
            let allowed = await center.isAuthorised()
            guard owner.current === self, latest == id else { return }
            authorised = allowed
            guard allowed else { message = "还没有通知权限"; return }
            await run(.sync, plan: plan, current: { self.owner.current === self && self.latest == id })
        }
    }

    /// The settings page submits only an intent to its environment's planner.
    public func update(_ action: Action) {
        guard let makePlan else { return }
        start(action, plan: makePlan)
    }

    /// Capture intent in the button callback before starting asynchronous work.
    @discardableResult
    public func start(_ action: Action, valid: @escaping @MainActor () -> Bool = { true },
                      plan: @escaping @MainActor () async throws -> [PlannedReminder]) -> Task<Void, Never> {
        guard owner.current === self, valid() else { return Task {} }
        let id = UUID()
        if action != .sync {
            let desired = action == .enable
            do {
                if let preference {
                    try FileManager.default.createDirectory(at: preference.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try JSONEncoder().encode(desired).write(to: preference, options: .atomic)
                }
                enabled = desired
            } catch {
                message = "提醒设置未能保存，请重试"
                return Task {}
            }
        }
        latest = id
        message = nil
        return Task { @MainActor in
            await run(action, plan: plan, current: {
                self.owner.current === self && self.latest == id && !Task.isCancelled && valid()
            })
        }
    }

    private func run(_ action: Action, plan: @MainActor () async throws -> [PlannedReminder],
                     current: @MainActor () -> Bool) async {
        guard current() else { return }
        var requests: [PlannedReminder] = []
        do {
            if action == .enable {
                let granted = try await center.requestAuthorisation()
                guard current() else { return }
                authorised = granted
                guard granted else { message = "通知权限被拒绝,提醒不会出现"; return }
            }
            if action != .cancelAll {
                guard enabled, authorised else { message = "还没有通知权限"; return }
                let items = try await plan()
                guard current() else { return }
                requests = items.prefix(AiringPlan.limit).map { item in
                    var request = item
                    request.id = prefix + item.id
                    return request
                }
            }
        } catch {
            if current() { message = error.localizedDescription }
            return
        }
        await owner.acquire()
        defer { owner.release() }
        guard current() else { return }
        let existing = await center.pendingIDs().filter { $0.hasPrefix(prefix) }
        guard current() else { return }
        let stale = AiringPlan.stale(existing: existing, planned: requests)
        if !stale.isEmpty { center.remove(stale) }
        var accepted = 0, failed = 0
        for request in requests {
            do { try await center.add(request); accepted += 1 }
            catch { failed += 1 }
            guard current() else { return }
        }
        let granted = await center.isAuthorised()
        guard current() else { return }
        let remaining = await center.pendingIDs().filter { $0.hasPrefix(prefix) }
        guard current() else { return }
        authorised = granted
        pending = remaining.count
        if action == .cancelAll { message = "已取消全部提醒" }
        else if requests.isEmpty { message = "现在没有需要提醒的剧集" }
        else if failed == 0 { message = "已安排 \(accepted) 条提醒" }
        else if accepted == 0 { message = "\(failed) 条提醒均未能安排，请重试" }
        else { message = "已安排 \(accepted) 条提醒，\(failed) 条未能安排，请重试" }
    }
}
