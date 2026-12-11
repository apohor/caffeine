import Foundation
import Observation

/// The user's settings, kept in UserDefaults.
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var machineAddress: String { didSet { defaults.set(machineAddress, forKey: "machineAddress") } }
    /// The scale the app reconnects to, by its Bluetooth identifier.
    var scaleIdentifier: String? { didSet { defaults.set(scaleIdentifier, forKey: "scaleIdentifier") } }
    /// Dose put on a new scale shot when no other is known.
    var defaultDose: Double { didSet { defaults.set(defaultDose, forKey: "defaultDose") } }
    /// Ask the coach about every new shot automatically (uses the free allowance).
    var autoAnalyze: Bool { didSet { defaults.set(autoAnalyze, forKey: "autoAnalyze") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        machineAddress = defaults.string(forKey: "machineAddress") ?? "meticulous.local"
        scaleIdentifier = defaults.string(forKey: "scaleIdentifier")
        let dose = defaults.double(forKey: "defaultDose")
        defaultDose = dose > 0 ? dose : 18
        autoAnalyze = defaults.bool(forKey: "autoAnalyze")
    }

    /// The machine's base address: "meticulous.local", "192.168.1.20" or a full URL.
    var machineURL: URL? {
        let raw = machineAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return URL(string: raw.contains("://") ? raw : "http://\(raw)")
    }

    /// The coach service's address, from the build (COACH_URL). Empty in builds made without one.
    static var coachURL: URL? {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "CaffeineCoachURL") as? String,
              !s.isEmpty, let url = URL(string: s), url.scheme == "https" else { return nil }
        return url
    }
}
