import Foundation
import NekularityKit
import UserNotifications

/// Device adapter shared by the active profile and its settings page.
@MainActor
final class AiringReminders: AiringReminderCenter {
    private let center = UNUserNotificationCenter.current()

    static func plan(metadata: MetadataStore, bangumi: BangumiStore) async throws -> [PlannedReminder] {
        var shows = metadata.upcoming(within: 30, from: Date()).map(\.info)
        if bangumi.hasToken {
            // This separate read must not replace the user's collection filter.
            await bangumi.refresh(type: .doing)
            if let failure = bangumi.failure {
                throw NSError(domain: "AiringReminders", code: 1, userInfo: [NSLocalizedDescriptionKey: failure])
            }
            shows += await bangumi.airingShows()
        }
        return AiringPlan.plan(shows, days: 30)
    }

    func requestAuthorisation() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func isAuthorised() async -> Bool {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
    }

    func pendingIDs() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    func remove(_ ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    func add(_ item: PlannedReminder) async throws {
        let request = UNNotificationRequest(identifier: item.id, content: content(for: item), trigger: trigger(for: item))
        try await center.add(request)
    }

    private func content(for reminder: PlannedReminder) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        return content
    }

    private func trigger(for reminder: PlannedReminder) -> UNCalendarNotificationTrigger {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute],
                                                    from: reminder.fireAt)
        return UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
    }
}
