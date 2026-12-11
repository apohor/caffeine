import Foundation

/// Where a shot's readings came from.
public enum ShotSource: String, Codable, CaseIterable, Sendable {
    case meticulous
    case decentScale = "decent_scale"
    case bookoo

    /// A scale gives weight and flow only: no pressure, no profile.
    public var isScale: Bool { self != .meticulous }

    public var displayName: String {
        switch self {
        case .meticulous: return "Meticulous"
        case .decentScale: return "Decent Scale"
        case .bookoo: return "Bookoo"
        }
    }
}

/// One reading of a shot: seconds since it started, grams in the cup, and flow (g/s), pressure (bar) and temperature (°C) when the source
/// measures them. The same shape goes to the coach service.
public struct ShotSample: Codable, Equatable, Sendable {
    public var t: Double
    public var w: Double
    public var f: Double?
    public var p: Double?
    public var temp: Double?

    public init(t: Double, w: Double, f: Double? = nil, p: Double? = nil, temp: Double? = nil) {
        self.t = t
        self.w = w
        self.f = f
        self.p = p
        self.temp = temp
    }
}

/// How the cup tasted, the one tap the app asks after a scale shot.
public enum Taste: String, Codable, CaseIterable, Sendable {
    case sour, balanced, bitter
}

/// Summary figures of a shot, worked out on the phone (no AI needed).
public struct ShotMetrics: Equatable, Sendable {
    public var duration: Double = 0
    public var finalWeight: Double = 0
    public var peakFlow: Double = 0
    public var averageFlow: Double = 0
    public var firstDrip: Double?
    public var peakPressure: Double?

    public init() {}

    /// Weight above which the first drop counts as having reached the cup.
    public static let firstDripGrams = 0.5

    public init(samples: [ShotSample]) {
        guard let first = samples.first, let last = samples.last else { return }
        duration = max(0, last.t - first.t)
        finalWeight = samples.map(\.w).max() ?? 0
        let flows = samples.compactMap(\.f)
        peakFlow = flows.max() ?? 0
        if let drip = samples.first(where: { $0.w >= Self.firstDripGrams }) {
            firstDrip = drip.t - first.t
            let pouring = max(0, last.t - drip.t)
            averageFlow = pouring > 0 ? finalWeight / pouring : 0
        }
        let pressures = samples.compactMap(\.p)
        if !pressures.isEmpty { peakPressure = pressures.max() }
    }

    /// Brew ratio (1:x) when the dose is known.
    public func ratio(dose: Double) -> Double? {
        guard dose > 0, finalWeight > 0 else { return nil }
        return finalWeight / dose
    }
}

/// Thins a trace to at most `limit` points, keeping the first and last, so a long shot stays small to store and send.
public func downsample(_ samples: [ShotSample], limit: Int) -> [ShotSample] {
    guard limit >= 2, samples.count > limit else { return samples }
    let step = Double(samples.count - 1) / Double(limit - 1)
    return (0..<limit).map { samples[Int((Double($0) * step).rounded())] }
}
