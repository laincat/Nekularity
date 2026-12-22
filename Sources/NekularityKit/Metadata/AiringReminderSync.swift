import Foundation
import Observation

/// The platform owns permission, notification delivery and pending requests.
@MainActor
public protocol AiringReminderCenter: AnyObject {
    func requestAuthorisation() async throws -> Bool
    func isAuthorised() async -> Bool
    func pendingIDs() async -> [String]
    func remove(_ ids: [String])
    func add(_ item: PlannedReminder) async throws
}

/// One settings instance. Permission and show lookup can be superseded while
/// suspended. Only the final changes to the notification center are serialized.
@MainActor @Observable
public final class AiringReminderSync {
    public enum Action: Sendable { case enable, sync, cancelAll }

    public private(set) var authorised = false
    public private(set) var pending = 0
    public private(set) var message: String?

    private let center: any AiringReminderCenter
    @ObservationIgnored private var latest = UUID()
    @ObservationIgnored private var writing = false
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

    public init(center: any AiringReminderCenter) { self.center = center }

    /// Capture order at the tap, before creating the task. The opening check
    /// belongs to the caller and stays valid across ordinary view navigation.
    @discardableResult
    public func start(_ action: Action, valid: @escaping @MainActor () -> Bool,
                      plan: @escaping @MainActor () async -> [PlannedReminder]) -> Task<Void, Never> {
        guard valid() else { return Task {} }
        let id = UUID()
        latest = id
        message = nil
        return Task { @MainActor in
            let current: @MainActor () -> Bool = { self.latest == id && !Task.isCancelled && valid() }
            guard current() else { return }
            if action == .enable {
                do {
                    let granted = try await center.requestAuthorisation()
                    guard current() else { return }
                    authorised = granted
                    guard granted else { message = "通知权限被拒绝,提醒不会出现"; return }
                } catch {
                    if current() { message = error.localizedDescription }
                    return
                }
            }
            var requests: [PlannedReminder] = []
            if action != .cancelAll {
                guard authorised else { message = "还没有通知权限"; return }
                let items = await plan()
                guard current() else { return }
                requests = items.map { item in
                    var request = item
                    request.id = "airing:" + item.id
                    return request
                }
            }
            await submit(requests, cancelling: action == .cancelAll, current: current)
        }
    }

    private func pendingIDs() async -> [String] {
        await center.pendingIDs().filter { $0.hasPrefix("airing:") }
    }

    private func submit(_ requests: [PlannedReminder], cancelling: Bool, current: @MainActor () -> Bool) async {
        // A system add can still commit after a newer tap. Wait for it before
        // reading pending IDs, so a subsequent cancellation also removes it.
        if writing { await withCheckedContinuation { waiting.append($0) } }
        writing = true
        defer {
            if waiting.isEmpty { writing = false }
            else { waiting.removeFirst().resume() }
        }
        guard current() else { return }
        let existing = await pendingIDs()
        guard current() else { return }
        let stale = AiringPlan.stale(existing: existing, planned: requests)
        if !stale.isEmpty { center.remove(stale) }
        var accepted = 0, failed = 0
        for request in requests {
            do {
                try await center.add(request)
                accepted += 1
            } catch {
                failed += 1
            }
            guard current() else { return }
        }
        let granted = await center.isAuthorised()
        guard current() else { return }
        let remaining = await pendingIDs()
        guard current() else { return }
        authorised = granted
        pending = remaining.count
        // A previous version of a rejected replacement may still be pending.
        // Only successful adds count towards this submission's result.
        if cancelling { message = "已取消全部提醒" }
        else if requests.isEmpty { message = "现在没有需要提醒的剧集" }
        else if failed == 0 { message = "已安排 \(accepted) 条提醒" }
        else if accepted == 0 { message = "\(failed) 条提醒均未能安排，请重试" }
        else { message = "已安排 \(accepted) 条提醒，\(failed) 条未能安排，请重试" }
    }
}
