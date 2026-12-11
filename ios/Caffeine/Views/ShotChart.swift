import SwiftUI
import Charts
import CaffeineKit

/// Weight, flow and (machine shots) pressure over time.
struct ShotChart: View {
    let samples: [ShotSample]

    private struct Point: Identifiable {
        let id: Int
        let t: Double
        let value: Double
        let series: String
    }

    private var points: [Point] {
        let thin = downsample(samples, limit: 300)
        var out: [Point] = []
        for (i, s) in thin.enumerated() {
            out.append(Point(id: i * 3, t: s.t, value: s.w, series: "Weight (g)"))
            if let f = s.f { out.append(Point(id: i * 3 + 1, t: s.t, value: f * 10, series: "Flow (g/s ×10)")) }
            if let p = s.p { out.append(Point(id: i * 3 + 2, t: s.t, value: p * 5, series: "Pressure (bar ×5)")) }
        }
        return out
    }

    var body: some View {
        Chart(points) { p in
            LineMark(x: .value("Seconds", p.t), y: .value("Value", p.value))
                .foregroundStyle(by: .value("Series", p.series))
                .interpolationMethod(.monotone)
        }
        .chartXAxisLabel("seconds")
        .chartLegend(position: .bottom)
        .frame(minHeight: 200)
        .accessibilityLabel("Shot chart")
    }
}

struct MetricsRow: View {
    let metrics: ShotMetrics
    var dose: Double = 0

    var body: some View {
        HStack {
            metric("Time", String(format: "%.0f s", metrics.duration))
            metric("Out", String(format: "%.1f g", metrics.finalWeight))
            if let r = metrics.ratio(dose: dose) { metric("Ratio", String(format: "1:%.1f", r)) }
            if let p = metrics.peakPressure { metric("Peak", String(format: "%.1f bar", p)) }
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack {
            Text(value).font(.headline.monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
