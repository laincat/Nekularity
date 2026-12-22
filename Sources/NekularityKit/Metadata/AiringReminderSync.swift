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

/// The device preference and serialized writer outlive individual settings
/// pages. Only a user action may save the preference or touch notifications.
@MainActor @Observable
public final class AiringReminderCoordinator {
    fileprivate let center: any AiringReminderCenter
    @ObservationIgnored fileprivate weak var current: AiringReminderSync?
    @ObservationIgnored private var writing = false
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var closing: [String: (id: UUID, task: Task<Removal, Never>)] = [:]
    private let preference: URL?
    fileprivate private(set) var enabled: Bool?

    public init(center: any AiringReminderCenter, preferences: URL? = nil) {
        self.center = center
        preference = preferences?.appending(path: "airing-enabled.json")
        if let preference, let data = try? Data(contentsOf: preference) {
            enabled = try? JSONDecoder().decode(Bool.self, from: data)
        }
    }

    fileprivate func choose(_ value: Bool) throws {
        if let preference {
            try FileManager.default.createDirectory(at: preference.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: preference, options: .atomic)
        }
        enabled = value
    }

    public func prepare(directory: URL) -> AiringReminderSync {
        AiringReminderSync(owner: self, directory: directory)
    }

    /// Bind the account's planner for the next explicit tap. No permission
    /// check, enumeration, reschedule or cancellation happens during binding.
    public func activate(_ session: AiringReminderSync,
                         plan: @escaping @MainActor () async throws -> [PlannedReminder]) {
        guard session.owner === self, !session.opened else { return }
        session.opened = true
        current?.makePlan = nil
        session.makePlan = plan
        current = session
    }

    fileprivate struct Removal: Sendable {
        let requested: Int
        let remaining: Int
        let pending: Int
    }

    /// Register a barrier at the tap, before any Task can be reordered. The
    /// accepted close belongs to its original scope even after rebinding.
    fileprivate func close(_ prefix: String) -> Task<Removal, Never> {
        let id = UUID(), prior = closing[prefix]?.task
        let task = Task<Removal, Never> { @MainActor in
            if let prior { _ = await prior.value }
            await acquire()
            defer {
                if closing[prefix]?.id == id { closing[prefix] = nil }
                release()
            }
            let original = await scheduled(prefix)
            if !original.isEmpty { center.remove(original.sorted()) }
            let after = await scheduled(prefix)
            return Removal(requested: original.count, remaining: original.intersection(after).count, pending: after.count)
        }
        closing[prefix] = (id, task)
        return task
    }

    fileprivate func waitForClose(_ prefix: String) async {
        if let task = closing[prefix]?.task { _ = await task.value }
    }

    /// Only the two series identifiers emitted by the current planner are
    /// ours. A similar prefix or an unknown older payload is not evidence.
    fileprivate func scheduled(_ prefix: String) async -> Set<String> {
        let ids = await center.pendingIDs()
        return Set(ids.filter { id in
            guard id.hasPrefix(prefix) else { return false }
            let parts = id.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == "tmdb" || parts[0] == "bangumi",
                  let number = Int(parts[1]), number > 0 else { return false }
            return String(number) == parts[1]
        })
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
}

@MainActor @Observable
public final class AiringReminderSync {
    public enum Action: Sendable { case enable, sync, cancelAll }
    public var enabled: Bool { owner.enabled ?? previousChoice }
    public private(set) var authorised = false
    public private(set) var pending = 0
    public private(set) var message: String?

    fileprivate let owner: AiringReminderCoordinator
    @ObservationIgnored fileprivate var opened = false
    @ObservationIgnored fileprivate var makePlan: (@MainActor () async throws -> [PlannedReminder])?
    @ObservationIgnored private var latest = UUID()
    private let previousChoice: Bool
    private let profile: String
    private var center: any AiringReminderCenter { owner.center }
    private var prefix: String { "airing.v2:" + profile + ":" }

    fileprivate init(owner: AiringReminderCoordinator, directory: URL) {
        self.owner = owner
        profile = directory.lastPathComponent
        let file = directory.appending(path: "airing-enabled.json")
        // Preserve an existing account's choice without copying it to other
        // accounts or writing anything on open.
        previousChoice = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Bool.self, from: $0) } ?? false
    }

    /// Standalone clients have a separate namespace and never claim legacy IDs.
    public init(center: any AiringReminderCenter) {
        owner = AiringReminderCoordinator(center: center)
        previousChoice = false
        profile = "standalone"
        opened = true
        owner.current = self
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
            do {
                try owner.choose(action == .enable)
            } catch {
                message = "提醒设置未能保存，请重试"
                return Task {}
            }
        }
        latest = id
        message = nil
        if action == .cancelAll {
            let cleanup = owner.close(prefix)
            return Task { @MainActor in
                let result = await cleanup.value
                guard owner.current === self, latest == id, !Task.isCancelled, valid() else { return }
                pending = result.pending
                if result.remaining > 0 { message = "本次仍有 \(result.remaining) 条追剧提醒未取消，请重试" }
                else if result.requested == 0 { message = "本次没有可取消的追剧提醒" }
                else { message = "本次已取消 \(result.requested) 条追剧提醒" }
            }
        }
        return Task { @MainActor in
            await run(action, plan: plan, current: {
                self.owner.current === self && self.latest == id && !Task.isCancelled && valid()
            })
        }
    }

    private func run(_ action: Action, plan: @MainActor () async throws -> [PlannedReminder],
                     current: @MainActor () -> Bool) async {
        guard current() else { return }
        let requests: [PlannedReminder]
        do {
            if action == .enable {
                let granted = try await center.requestAuthorisation()
                guard current() else { return }
                authorised = granted
                guard granted else { message = "通知权限被拒绝,提醒不会出现"; return }
            } else if action == .sync, enabled {
                let granted = await center.isAuthorised()
                guard current() else { return }
                authorised = granted
            }
            guard enabled, authorised else { message = "还没有通知权限"; return }
            let items = try await plan()
            guard current() else { return }
            requests = items.prefix(AiringPlan.limit).map { item in
                var request = item
                request.id = prefix + item.id
                return request
            }
        } catch {
            if current() { message = error.localizedDescription }
            return
        }
        await owner.waitForClose(prefix)
        guard current() else { return }
        await owner.acquire()
        defer { owner.release() }
        guard current() else { return }
        // A filtered or temporarily incomplete plan is not a deletion request.
        // Stable identifiers replace the submitted shows without clearing others.
        var reserved = await owner.scheduled(prefix)
        guard current() else { return }
        var accepted = 0, failed = 0
        for request in requests {
            guard reserved.contains(request.id) || reserved.count < AiringPlan.limit else {
                failed += 1
                continue
            }
            do {
                try await center.add(request)
                reserved.insert(request.id)
                accepted += 1
            } catch { failed += 1 }
            guard current() else { return }
        }
        let granted = await center.isAuthorised()
        guard current() else { return }
        let remaining = await owner.scheduled(prefix)
        guard current() else { return }
        authorised = granted
        pending = remaining.count
        if requests.isEmpty { message = "本次没有新增提醒" }
        else if failed == 0 { message = "已安排 \(accepted) 条提醒" }
        else if accepted == 0 { message = "\(failed) 条提醒均未能安排，请重试" }
        else { message = "已安排 \(accepted) 条提醒，\(failed) 条未能安排，请重试" }
    }
}
