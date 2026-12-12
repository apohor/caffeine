import Foundation
import UserNotifications
import Observation
import CaffeineKit

/// Local notifications only (no push service): preheat reminders, "shot finished" and "analysis ready" while the app is alive.
@MainActor
@Observable
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    private(set) var schedules: [PreheatSchedule] = []
    private(set) var authorized: Bool?
    /// Set when the user taps a reminder's "Preheat now"; the app sends the command and clears it.
    var preheatRequested = false

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    private static let storeKey = "preheatSchedules"
    private static let category = "PREHEAT"
    private static let preheatAction = "PREHEAT_NOW"

    override init() {
        super.init()
        if let data = defaults.data(forKey: Self.storeKey), let s = try? JSONDecoder().decode([PreheatSchedule].self, from: data) { schedules = s }
        center.delegate = self
        let preheat = UNNotificationAction(identifier: Self.preheatAction, title: "Preheat now", options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [preheat], intentIdentifiers: [])])
        Task { await refreshStatus() }
    }

    func refreshStatus() async {
        let s = await center.notificationSettings()
        // nil = never asked, so the first finished shot can ask.
        authorized = s.authorizationStatus == .notDetermined ? nil : (s.authorizationStatus == .authorized || s.authorizationStatus == .provisional)
    }

    @discardableResult
    func requestAccess() async -> Bool {
        let ok = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        authorized = ok
        return ok
    }

    /// The soonest reminder across all schedules.
    func nextPreheat(after date: Date = Date()) -> Date? {
        schedules.compactMap { $0.nextTrigger(after: date) }.min()
    }

    /// A notification a few seconds from now, so the user can see how reminders look and that they are allowed.
    func sendTest() async -> Bool {
        if authorized != true { _ = await requestAccess() }
        guard authorized == true else { return false }
        let content = UNMutableNotificationContent()
        // No PREHEAT category: tapping a test must not heat the machine.
        content.title = "Test reminder"
        content.body = "Notifications work. Real reminders have a Preheat now button."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        return (try? await center.add(UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: content, trigger: trigger))) != nil
    }

    func save(_ schedule: PreheatSchedule) {
        if let i = schedules.firstIndex(where: { $0.id == schedule.id }) { schedules[i] = schedule } else { schedules.append(schedule) }
        persist()
    }

    func remove(_ schedule: PreheatSchedule) {
        schedules.removeAll { $0.id == schedule.id }
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(schedules), forKey: Self.storeKey)
        Task { await reschedule() }
    }

    /// Replaces every pending preheat reminder with what the list says.
    func reschedule() async {
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("preheat-") }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        for s in schedules {
            for t in s.triggers {
                let content = UNMutableNotificationContent()
                content.title = "Time to preheat"
                content.body = "Tap to warm up your Meticulous."
                content.categoryIdentifier = Self.category
                content.sound = .default
                let trigger = UNCalendarNotificationTrigger(dateMatching: t.components, repeats: true)
                try? await center.add(UNNotificationRequest(identifier: t.identifier, content: content, trigger: trigger))
            }
        }
    }

    /// Tells the user a shot ended, only when the app is not on screen (the system hides it otherwise).
    func shotFinished(_ name: String) {
        post(id: "shot-\(UUID().uuidString)", title: "Shot finished", body: "\(name) is saved on your phone.")
    }

    func analysisReady(_ name: String) {
        post(id: "analysis-\(UUID().uuidString)", title: "Analysis ready", body: "The coach looked at \(name).")
    }

    private func post(id: String, title: String, body: String) {
        guard authorized == true else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.actionIdentifier
        let tappedReminder = response.notification.request.content.categoryIdentifier == "PREHEAT"
        if id == "PREHEAT_NOW" || (tappedReminder && id == UNNotificationDefaultActionIdentifier) {
            await MainActor.run { preheatRequested = true }
        }
    }

    /// Shown even with the app open.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        notification.request.content.categoryIdentifier == "PREHEAT" ? [.banner, .sound] : []
    }
}
