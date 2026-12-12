import Foundation

/// The machine settings the app edits, in the web app's order. Anything else the machine reports is shown read-only.
public struct MachineSettingField: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case text, toggle, number
        case choice([String])
    }
    public var key: String
    public var label: String
    public var kind: Kind
    public var hint: String?
    public var id: String { key }
}

public enum MachineSettingsSchema {
    public static let fields: [MachineSettingField] = [
        .init(key: "time_zone", label: "Time zone", kind: .text),
        .init(key: "timezone_sync", label: "Time-zone sync", kind: .choice(["automatic", "manual"])),
        .init(key: "update_channel", label: "Update channel", kind: .text),
        .init(key: "enable_sounds", label: "Sounds", kind: .toggle),
        .init(key: "heat_on_boot", label: "Heat on boot", kind: .toggle),
        .init(key: "auto_preheat", label: "Auto-preheat hold (°C)", kind: .number),
        .init(key: "heating_timeout", label: "Heating timeout (min)", kind: .number, hint: "Minutes before the boiler gives up trying to reach target"),
        .init(key: "auto_purge_after_shot", label: "Auto-purge after shot", kind: .toggle),
        .init(key: "auto_start_shot", label: "Auto-start shot", kind: .toggle),
        .init(key: "allow_stage_skipping", label: "Allow stage skipping", kind: .toggle, hint: "Tap to advance past a profile stage mid-shot"),
        .init(key: "partial_retraction", label: "Partial retraction (mm)", kind: .number),
        .init(key: "clock_format_24_hour", label: "24-hour clock", kind: .toggle),
        .init(key: "idle_screen", label: "Idle screen", kind: .choice(["metCat", "clock", "off"])),
        .init(key: "save_debug_shot_data", label: "Save debug shot data", kind: .toggle),
        .init(key: "debug_shot_data_retention_days", label: "Debug data retention (days)", kind: .number),
        .init(key: "allow_debug_sending", label: "Send debug reports", kind: .toggle, hint: "Upload crash and debug data to Meticulous"),
        .init(key: "ssh_enabled", label: "SSH access", kind: .toggle),
        .init(key: "hostname_override", label: "Hostname override", kind: .text, hint: "Leave blank for the machine's default"),
        .init(key: "usb_mode", label: "USB mode", kind: .choice(["host", "device"])),
        .init(key: "telemetry_service_enabled", label: "Telemetry", kind: .toggle),
    ]

    /// Settings the machine reported that have no field here, sorted by key.
    public static func advanced(_ all: [String: JSONValue]) -> [(key: String, value: String)] {
        let known = Set(fields.map(\.key))
        return all.filter { !known.contains($0.key) }.sorted { $0.key < $1.key }.map { ($0.key, display($0.value)) }
    }

    public static func display(_ v: JSONValue) -> String {
        switch v {
        case .null: return "–"
        case let .bool(b): return b ? "on" : "off"
        case let .number(n): return n == n.rounded() ? String(Int(n)) : String(n)
        case let .string(s): return s
        case .array, .object: return v.jsonString(pretty: false)
        }
    }
}
