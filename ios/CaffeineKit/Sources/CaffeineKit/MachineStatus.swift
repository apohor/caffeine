import Foundation

/// The machine's "status" event, sent several times a second. Firmware versions differ in which fields they send and whether numbers come
/// as numbers or strings, so every field is optional and read leniently.
public struct MachineStatus: Decodable, Equatable, Sendable {
    public var id: String?
    public var state: String?
    public var extracting: Bool
    public var time: Double?
    /// Milliseconds since the shot started.
    public var profileTime: Double?
    public var loadedProfile: String?
    /// The loaded profile as a JSON string, when the firmware includes it.
    public var profile: String?
    public var sensors: Sensors

    public struct Sensors: Decodable, Equatable, Sendable {
        /// Pressure, bar.
        public var p: Double?
        /// Flow, ml/s.
        public var f: Double?
        /// Weight, g.
        public var w: Double?
        /// Temperature, °C.
        public var t: Double?
        /// Gravimetric flow, g/s.
        public var g: Double?

        public init(p: Double? = nil, f: Double? = nil, w: Double? = nil, t: Double? = nil, g: Double? = nil) {
            self.p = p; self.f = f; self.w = w; self.t = t; self.g = g
        }

        enum CodingKeys: String, CodingKey { case p, f, w, t, g }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            p = c.lenientDouble(.p); f = c.lenientDouble(.f); w = c.lenientDouble(.w)
            t = c.lenientDouble(.t); g = c.lenientDouble(.g)
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, state, extracting, time, sensors, profile
        case profileTime = "profile_time"
        case loadedProfile = "loaded_profile"
    }

    public init(id: String? = nil, state: String? = nil, extracting: Bool = false, time: Double? = nil, profileTime: Double? = nil,
                loadedProfile: String? = nil, profile: String? = nil, sensors: Sensors = Sensors()) {
        self.id = id; self.state = state; self.extracting = extracting; self.time = time; self.profileTime = profileTime
        self.loadedProfile = loadedProfile; self.profile = profile; self.sensors = sensors
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id)
        state = c.lenientString(.state)
        extracting = (try? c.decode(Bool.self, forKey: .extracting)) ?? false
        time = c.lenientDouble(.time)
        profileTime = c.lenientDouble(.profileTime)
        loadedProfile = c.lenientString(.loadedProfile)
        profile = c.lenientString(.profile)
        sensors = (try? c.decode(Sensors.self, forKey: .sensors)) ?? Sensors()
    }

    /// States that mean the shot is over.
    public static let endedStates: Set<String> = ["purge", "end", "ended", "finished", "done", "retract", "retracting", "idle"]

    public var isEnded: Bool { Self.endedStates.contains((state ?? "").lowercased()) }
}

extension KeyedDecodingContainer {
    func lenientDouble(_ key: Key) -> Double? {
        if let d = try? decode(Double.self, forKey: key) { return d.isFinite ? d : nil }
        if let s = try? decode(String.self, forKey: key) { return Double(s) }
        return nil
    }

    func lenientString(_ key: Key) -> String? {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        if let d = try? decode(Double.self, forKey: key) { return String(d) }
        return nil
    }
}
