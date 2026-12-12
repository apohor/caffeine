import Foundation

/// A shot the machine remembers, read from its /api/v1/history.
public struct HistoryShot: Equatable, Sendable {
    public var id: String
    public var startedAt: Date
    public var name: String
    public var profileName: String
    public var profileJSON: String?
    public var samples: [ShotSample]
}

public enum MachineHistory {
    /// The most points kept per shot. The machine logs several per second; a chart and the coach don't need more.
    public static let maxSamples = 1500

    /// Two records closer than this (seconds) are the same extraction (the server merges them the same way).
    public static let sameShotWindow: Double = 30

    /// Reads the history payload and returns the newest `limit` shots whose id is not in `known`, newest first.
    /// The machine sends every shot with every point in one blob, so this works on the parsed tree once and drops what it does not keep.
    public static func parse(_ data: Data, known: Set<String> = [], knownTimes: [Date] = [], limit: Int = 30) throws -> [HistoryShot] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["history"] as? [[String: Any]] else { throw MachineClient.Failure.badResponse }
        let fresh = rows.compactMap { row -> (Double, [String: Any])? in
            guard let id = row["id"] as? String, !id.isEmpty, !known.contains(id), let t = (row["time"] as? NSNumber)?.doubleValue else { return nil }
            // The live socket id is not the history id for the same shot: a shot within 30 s of one we hold is that shot.
            if knownTimes.contains(where: { abs($0.timeIntervalSince1970 - t) <= sameShotWindow }) { return nil }
            return (t, row)
        }
        .sorted { $0.0 > $1.0 }
        .prefix(limit)
        return fresh.compactMap { t, row in
            guard let id = row["id"] as? String else { return nil }
            let profile = row["profile"] as? [String: Any]
            let points = (row["data"] as? [[String: Any]]) ?? []
            let samples = downsample(points.map(sample), to: maxSamples)
            guard !samples.isEmpty else { return nil }
            let profileName = (profile?["name"] as? String) ?? ""
            let name = (row["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (profileName.isEmpty ? "Shot" : profileName)
            let json = profile.flatMap { try? JSONSerialization.data(withJSONObject: $0) }.map { String(decoding: $0, as: UTF8.self) }
            return HistoryShot(id: id, startedAt: Date(timeIntervalSince1970: t), name: name, profileName: profileName, profileJSON: json, samples: samples)
        }
    }

    static func sample(_ p: [String: Any]) -> ShotSample {
        let shot = p["shot"] as? [String: Any] ?? [:]
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        let ms = num(p["profile_time"]) ?? num(p["time"]) ?? 0
        return ShotSample(t: ms / 1000, w: num(shot["weight"]) ?? 0, f: num(shot["flow"]), p: num(shot["pressure"]), temp: num(shot["temperature"]))
    }

    /// Keeps `n` points spread evenly, always the first and the last.
    public static func downsample(_ s: [ShotSample], to n: Int) -> [ShotSample] {
        guard s.count > n, n >= 2 else { return s }
        let step = Double(s.count - 1) / Double(n - 1)
        return (0..<n).map { s[Int((Double($0) * step).rounded())] }
    }
}
