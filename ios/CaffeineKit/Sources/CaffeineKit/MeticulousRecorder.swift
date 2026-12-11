import Foundation

/// A shot captured from the machine's live stream.
public struct RecordedShot: Equatable, Sendable {
    public var machineID: String
    public var startedAt: Date
    public var profileName: String
    /// The loaded profile's JSON, when the machine sent it.
    public var profileJSON: String?
    public var samples: [ShotSample]

    public init(machineID: String, startedAt: Date, profileName: String, profileJSON: String?, samples: [ShotSample]) {
        self.machineID = machineID
        self.startedAt = startedAt
        self.profileName = profileName
        self.profileJSON = profileJSON
        self.samples = samples
    }
}

/// Buffers the machine's status events per shot and hands back the shot when it ends. It follows the self-hosted server's recorder
/// (internal/live/recorder.go): a new shot id starts a shot, an ended state (or extraction stopping) finishes it, and traces under
/// `minSamples` are dropped as a purge or a tare.
public struct MeticulousRecorder {
    public static let minSamples = 20

    private var currentID: String?
    private var startedAt = Date()
    private var profileName = ""
    private var profileJSON: String?
    private var samples: [ShotSample] = []
    private var frozen = false

    public init() {}

    /// Feeds one status event. Returns a finished shot when this event ends one.
    public mutating func ingest(_ s: MachineStatus, now: Date = Date()) -> RecordedShot? {
        var finished: RecordedShot?
        if let id = s.id, !id.isEmpty, id != currentID {
            finished = snapshot()
            currentID = id
            startedAt = now
            profileName = s.loadedProfile ?? ""
            profileJSON = s.profile
            samples = []
            frozen = false
        }
        if !frozen, s.isEnded || (!s.extracting && !samples.isEmpty) {
            frozen = true
            let shot = snapshot()
            samples = []
            return shot ?? finished
        }
        if s.extracting, !frozen {
            let t = (s.profileTime ?? s.time ?? 0) / 1000
            samples.append(ShotSample(t: t, w: s.sensors.w ?? 0, f: s.sensors.f ?? s.sensors.g, p: s.sensors.p, temp: s.sensors.t))
        }
        return finished
    }

    /// The trace so far, for the live chart.
    public var liveSamples: [ShotSample] { frozen ? [] : samples }

    private func snapshot() -> RecordedShot? {
        guard let id = currentID, samples.count >= Self.minSamples else { return nil }
        return RecordedShot(machineID: id, startedAt: startedAt, profileName: profileName, profileJSON: profileJSON, samples: samples)
    }
}
