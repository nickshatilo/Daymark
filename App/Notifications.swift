import Foundation
import UserNotifications

enum AlertError: LocalizedError {
    case denied
    var errorDescription: String? {
        "Allow notifications for Daymark in System Settings or select None for the alert."
    }
}

final class AlertActions: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = AlertActions()
    static let category = "daymark.item"
    static let delays = [5, 15, 60]
    static func prepare() {
        let center = UNUserNotificationCenter.current()
        center.delegate = shared
        let actions = delays.map { minutes in
            UNNotificationAction(identifier: "later.\(minutes)", title: "Snooze \(minutes) min")
        }
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: category, actions: actions,
                intentIdentifiers: [], options: [])
        ])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async
    {
        let request = response.notification.request
        if let minutes = Self.delays.first(where: { response.actionIdentifier == "later.\($0)" }) {
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(minutes * 60), repeats: false)
            let id = request.identifier.hasPrefix("snooze.") ? request.identifier : "snooze." + request.identifier
            try? await center.add(UNNotificationRequest(identifier: id, content: request.content, trigger: trigger))
        } else if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let timestamp = request.content.userInfo["date"] as? Double
        {
            await MainActor.run {
                let plan = Planner.shared
                if plan.edit == nil {
                    plan.query = ""
                    plan.date = plan.c.startOfDay(for: Date(timeIntervalSince1970: timestamp))
                    plan.mode = .day
                }
            }
        }
    }
}

@MainActor
final class LocalNotifications {
    private var worker: Task<Void, Never>?
    private var pending: Library?
    private var last: [LocalAlert]?
    var onError: ((String?) -> Void)?

    @concurrent private static func upcoming(_ library: Library) async -> [LocalAlert] {
        LocalAlert.upcoming(library.items, muted: library.muted ?? [], now: .now)
    }

    func reconcile(_ library: Library) {
        pending = library
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while let next = pending {
                pending = nil
                let alerts = await Self.upcoming(next)
                guard pending == nil else { continue }
                guard alerts != last else { continue }
                do {
                    try await schedule(alerts)
                    last = alerts
                    onError?(nil)
                } catch {
                    last = nil
                    onError?(error.localizedDescription)
                }
            }
        }
    }

    private func schedule(_ alerts: [LocalAlert]) async throws {
        let center = UNUserNotificationCenter.current()
        let existing = await center.pendingNotificationRequests()
        let ids = Set(alerts.map(\.id))
        let obsolete = existing.map(\.identifier).filter { $0.hasPrefix("local.") && !ids.contains($0) }
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsolete) }
        guard !alerts.isEmpty else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { throw AlertError.denied }
        for alert in alerts where alert.fire > Date.now {
            let content = UNMutableNotificationContent()
            content.categoryIdentifier = AlertActions.category
            content.title = alert.title
            content.body =
                alert.leaving
                ? "Time to leave"
                : (alert.task ? "Due " : "Starts ")
                    + alert.start.formatted(date: .abbreviated, time: alert.allDay ? .omitted : .shortened)
            content.sound = .default
            content.userInfo = ["date": alert.start.timeIntervalSince1970]
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = .gmt
            let components = utc.dateComponents(
                [.timeZone, .year, .month, .day, .hour, .minute, .second], from: alert.fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger))
        }
    }
}
