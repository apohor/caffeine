import Foundation

/// A weekly "time to preheat" reminder. The phone cannot wake itself to warm the machine, so each one is a notification the user
/// taps (it sends the preheat command when the app opens).
public struct PreheatSchedule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Calendar weekdays, 1 = Sunday ... 7 = Saturday.
    public var weekdays: Set<Int>
    public var hour: Int
    public var minute: Int
    public var enabled: Bool

    public init(id: UUID = UUID(), weekdays: Set<Int> = [2, 3, 4, 5, 6], hour: Int = 7, minute: Int = 0, enabled: Bool = true) {
        self.id = id
        self.weekdays = weekdays.filter { (1...7).contains($0) }.reduce(into: Set<Int>()) { $0.insert($1) }
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.enabled = enabled
    }

    /// The repeating trigger times: one per weekday.
    public var triggers: [(identifier: String, components: DateComponents)] {
        guard enabled else { return [] }
        return weekdays.sorted().map { ("preheat-\(id.uuidString)-\($0)", DateComponents(hour: hour, minute: minute, weekday: $0)) }
    }

    /// "Mon–Fri", "Every day", "Sat, Sun"...
    public var daysText: String {
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        if weekdays.count == 7 { return "Every day" }
        if weekdays == [2, 3, 4, 5, 6] { return "Mon–Fri" }
        if weekdays.isEmpty { return "No days" }
        return weekdays.sorted().map { names[$0 - 1] }.joined(separator: ", ")
    }
}
