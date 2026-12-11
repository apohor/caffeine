import Foundation

/// Records a shot from a scale's weight readings alone. It works out flow from the weight, starts by itself when coffee starts to land
/// in the cup (or when the user taps start), and stops by itself when the flow has stopped for a few seconds, the cup comes off, or the
/// shot runs too long.
public struct ScaleShotRecorder {
    public enum Phase: Equatable, Sendable {
        case waiting
        case brewing(startedAt: Date)
    }

    public enum Outcome: Equatable, Sendable {
        case started
        case finished([ShotSample])
        /// Too short or too light to be a shot (a tap on the scale, a test pour).
        case discarded
    }

    public struct Settings: Equatable, Sendable {
        /// Flow (g/s) that counts as coffee landing in the cup.
        public var startFlow = 0.3
        /// Flow below which the shot counts as over, once it has lasted `stopAfter` seconds.
        public var stopFlow = 0.1
        public var stopAfter: TimeInterval = 3
        /// A drop this large (g) means the cup came off the scale.
        public var cupRemovedDrop = 5.0
        public var maxDuration: TimeInterval = 120
        public var minDuration: TimeInterval = 5
        public var minWeight = 3.0
        /// Window (s) the flow is fitted over.
        public var flowWindow: TimeInterval = 1.0
        public init() {}
    }

    public var settings: Settings
    public private(set) var phase: Phase = .waiting
    public private(set) var samples: [ShotSample] = []
    /// The latest smoothed flow, g/s.
    public private(set) var flow: Double = 0
    public private(set) var weight: Double = 0

    private var recent: [(at: Date, grams: Double)] = []
    private var quietSince: Date?
    private var peakWeight = 0.0

    public init(settings: Settings = Settings()) {
        self.settings = settings
    }

    /// Starts recording now, whatever the flow (the user tapped start as the pump began).
    public mutating func start(at now: Date = Date()) {
        phase = .brewing(startedAt: now)
        samples = [ShotSample(t: 0, w: max(0, weight), f: 0)]
        quietSince = nil
        peakWeight = max(0, weight)
    }

    /// Stops now and returns the shot (the user tapped stop).
    public mutating func stop() -> Outcome {
        guard case .brewing = phase else { return .discarded }
        return finish(samples)
    }

    /// Clears everything, for a new shot.
    public mutating func reset() {
        phase = .waiting
        samples = []
        recent = []
        quietSince = nil
        flow = 0
        peakWeight = 0
    }

    public mutating func ingest(grams: Double, at now: Date) -> Outcome? {
        let previousWeight = weight
        weight = grams
        recent.append((at: now, grams: grams))
        recent.removeAll { now.timeIntervalSince($0.at) > settings.flowWindow * 2 }
        flow = max(0, Self.slope(recent.filter { now.timeIntervalSince($0.at) <= settings.flowWindow }))

        switch phase {
        case .waiting:
            guard flow >= settings.startFlow, grams > Self.noise else { return nil }
            // Back-date the start to when the weight first began to rise in the window.
            let base = recent.first?.grams ?? 0
            let rise = recent.first(where: { $0.grams > base + Self.noise })?.at ?? now
            phase = .brewing(startedAt: rise)
            samples = recent.filter { $0.at >= rise }.map { ShotSample(t: $0.at.timeIntervalSince(rise), w: $0.grams, f: 0) }
            samples[samples.count - 1].f = flow
            peakWeight = grams
            quietSince = nil
            return .started

        case .brewing(let startedAt):
            let t = now.timeIntervalSince(startedAt)
            if previousWeight - grams >= settings.cupRemovedDrop || peakWeight - grams >= settings.cupRemovedDrop {
                return finish(samples)
            }
            samples.append(ShotSample(t: t, w: grams, f: flow))
            peakWeight = max(peakWeight, grams)
            if t >= settings.maxDuration { return finish(samples) }
            if flow < settings.stopFlow, peakWeight >= settings.minWeight {
                if quietSince == nil { quietSince = now }
                if let q = quietSince, now.timeIntervalSince(q) >= settings.stopAfter {
                    // Keep the trace up to when the flow stopped, not the quiet tail.
                    let end = q.timeIntervalSince(startedAt)
                    return finish(samples.filter { $0.t <= end })
                }
            } else {
                quietSince = nil
            }
            return nil
        }
    }

    private static let noise = 0.2

    private mutating func finish(_ trace: [ShotSample]) -> Outcome {
        phase = .waiting
        quietSince = nil
        let duration = trace.last?.t ?? 0
        let heaviest = trace.map(\.w).max() ?? 0
        samples = []
        recent = []
        if duration < settings.minDuration || heaviest < settings.minWeight { return .discarded }
        return .finished(trace)
    }

    /// Least-squares slope (g/s) of weight over time.
    static func slope(_ pts: [(at: Date, grams: Double)]) -> Double {
        guard pts.count >= 3, let t0 = pts.first?.at else { return 0 }
        let xs = pts.map { $0.at.timeIntervalSince(t0) }
        let ys = pts.map(\.grams)
        let n = Double(pts.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        var num = 0.0, den = 0.0
        for i in 0..<pts.count {
            num += (xs[i] - mx) * (ys[i] - my)
            den += (xs[i] - mx) * (xs[i] - mx)
        }
        return den > 0 ? num / den : 0
    }
}
