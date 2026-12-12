import Foundation

/// The web's "Preheating" badge: the machine was told to preheat in the last 10 minutes and the group is still cold.
public enum PreheatState {
    public static let cycle: TimeInterval = 10 * 60
    public static let readyTemperature = 85.0

    public static func isPreheating(lastSent: Date?, temperature: Double?, now: Date = Date()) -> Bool {
        guard let lastSent else { return false }
        let elapsed = now.timeIntervalSince(lastSent)
        return elapsed >= 0 && elapsed < cycle && (temperature.map { $0 < readyTemperature } ?? true)
    }
}
