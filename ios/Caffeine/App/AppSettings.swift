import Foundation
import Observation
import CaffeineKit

/// The user's settings, kept in UserDefaults.
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var machineAddress: String { didSet { defaults.set(machineAddress, forKey: "machineAddress") } }
    /// The serial of the machine the app found by itself, so a later search picks the same one. Nil when the address was typed.
    var machineSerial: String? { didSet { defaults.set(machineSerial, forKey: "machineSerial") } }
    /// The found machine's name, shown in Settings.
    var machineName: String? { didSet { defaults.set(machineName, forKey: "machineName") } }
    /// The scale the app reconnects to, by its Bluetooth identifier.
    var scaleIdentifier: String? { didSet { defaults.set(scaleIdentifier, forKey: "scaleIdentifier") } }
    /// Dose put on a new scale shot when no other is known.
    var defaultDose: Double { didSet { defaults.set(defaultDose, forKey: "defaultDose") } }
    /// Ask the coach about every new shot automatically (uses the free allowance).
    var autoAnalyze: Bool { didSet { defaults.set(autoAnalyze, forKey: "autoAnalyze") } }

    /// When the app last read the machine's history, and what that did. The message is for the screen only.
    var lastHistorySync: Date? { didSet { defaults.set(lastHistorySync, forKey: "lastHistorySync") } }
    var historySyncMessage: String?
    /// When the app last sent "preheat" (the machine itself does not say), for the Preheating badge.
    var lastPreheatSent: Date? { didSet { defaults.set(lastPreheatSent, forKey: "lastPreheatSent") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Empty: not set up yet, so the app searches the Wi-Fi for the machine (see MachineFinder).
        machineAddress = defaults.string(forKey: "machineAddress") ?? ""
        machineSerial = defaults.string(forKey: "machineSerial")
        machineName = defaults.string(forKey: "machineName")
        scaleIdentifier = defaults.string(forKey: "scaleIdentifier")
        let dose = defaults.double(forKey: "defaultDose")
        defaultDose = dose > 0 ? dose : 18
        autoAnalyze = defaults.bool(forKey: "autoAnalyze")
        lastHistorySync = defaults.object(forKey: "lastHistorySync") as? Date
        lastPreheatSent = defaults.object(forKey: "lastPreheatSent") as? Date
    }

    /// Whether the app may look for the machine by itself and replace the address: nothing set, the old default "meticulous.local"
    /// (which many networks don't have), or an address an earlier search found. A typed address is left alone.
    var mayDiscoverMachine: Bool {
        let raw = machineAddress.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return raw.isEmpty || raw == "meticulous.local" || machineSerial != nil
    }

    /// Uses a machine the search found.
    func use(_ machine: DiscoveredMachine) {
        machineAddress = machine.host
        machineSerial = machine.info.serial
        machineName = machine.info.name
    }

    /// The machine's base address: "192.168.1.20", "meticulous.local" or a full URL.
    var machineURL: URL? {
        let raw = machineAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return URL(string: raw.contains("://") ? raw : "http://\(raw)")
    }

    /// Sends a machine command and remembers a preheat for the badge.
    @MainActor func send(_ action: String) async throws {
        guard let client = machineClient else { return }
        try await client.action(action)
        if action == "preheat" { lastPreheatSent = Date() }
    }

    /// The machine's HTTP API, when an address is set.
    var machineClient: MachineClient? { machineURL.map { MachineClient(baseURL: $0) } }

    /// The coach service's address, from the build (COACH_URL). Empty in builds made without one.
    static var coachURL: URL? {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "CaffeineCoachURL") as? String,
              !s.isEmpty, let url = URL(string: s), url.scheme == "https" else { return nil }
        return url
    }
}
