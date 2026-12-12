import Foundation

/// A weekly "time to preheat" reminder. The phone cannot wake itself to warm the machine, so each one is a notification the user
/// taps (it sends the preheat command when the app opens).
public struct PreheatSchedule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// A label the user gave it ("Weekday", "Weekend"). May be empty.
    public var name: String
    /// Calendar weekdays, 1 = Sunday ... 7 = Saturday.
    public var weekdays: Set<Int>
    public var hour: Int
    public var minute: Int
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String = "", weekdays: Set<Int> = [2, 3, 4, 5, 6], hour: Int = 7, minute: Int = 0, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.weekdays = weekdays.filter { (1...7).contains($0) }.reduce(into: Set<Int>()) { $0.insert($1) }
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.enabled = enabled
    }

    // Schedules saved by an earlier version have no name.
    private enum CodingKeys: String, CodingKey { case id, name, weekdays, hour, minute, enabled }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
                  weekdays: try c.decode(Set<Int>.self, forKey: .weekdays), hour: try c.decode(Int.self, forKey: .hour),
                  minute: try c.decode(Int.self, forKey: .minute), enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true)
    }

    /// The name, or "Preheat" when it has none.
    public var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? "Preheat" : name }

    /// The next time it is due after `date` (nil when off or no days).
    public func nextTrigger(after date: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        return weekdays.compactMap { calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, weekday: $0), matchingPolicy: .nextTime) }.min()
    }

    /// The last time it was due before `date` (a reminder was scheduled then; the phone does not know whether it was tapped).
    public func lastTrigger(before date: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        return weekdays.compactMap {
            calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, weekday: $0), matchingPolicy: .nextTime, direction: .backward)
        }.max()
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
