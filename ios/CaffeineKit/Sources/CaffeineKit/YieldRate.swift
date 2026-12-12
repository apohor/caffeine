import Foundation

/// How fast the cup is filling (g/s), worked out from the weight line: the web draws the same "yield" line from the machine's
/// gravimetric flow. Each point looks back `window` seconds, which smooths the scale's steps.
public enum YieldRate {
    public static func series(_ samples: [ShotSample], window: Double = 1.0) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(samples.count)
        var start = 0
        for (i, s) in samples.enumerated() {
            while start < i, samples[start].t < s.t - window { start += 1 }
            let dt = s.t - samples[start].t
            out.append(dt > 0.05 ? max(0, (s.w - samples[start].w) / dt) : 0)
        }
        return out
    }
}
