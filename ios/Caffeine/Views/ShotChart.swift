import SwiftUI
import Charts
import CaffeineKit

/// Weight, flow, temperature and (machine shots) pressure over time. With `zoomable`, a picker narrows the window and the chart scrolls.
struct ShotChart: View {
    let samples: [ShotSample]
    var zoomable = false
    @State private var window: Double = 0

    private struct Point: Identifiable {
        let id: Int
        let t: Double
        let value: Double
        let series: String
    }

    private var points: [Point] {
        let thin = downsample(samples, limit: 300)
        var out: [Point] = []
        let yield = YieldRate.series(thin)
        for (i, s) in thin.enumerated() {
            out.append(Point(id: i * 4 + 2_000_000, t: s.t, value: yield[i] * 10, series: "Yield (g/s ×10)"))
            out.append(Point(id: i * 3, t: s.t, value: s.w, series: "Weight (g)"))
            if let f = s.f { out.append(Point(id: i * 3 + 1, t: s.t, value: f * 10, series: "Flow (g/s ×10)")) }
            if let p = s.p { out.append(Point(id: i * 3 + 2, t: s.t, value: p * 5, series: "Pressure (bar ×5)")) }
            if let c = s.temp { out.append(Point(id: i * 4 + 1_000_000, t: s.t, value: c, series: "Temperature (°C)")) }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading) {
            if zoomable {
                Picker("Zoom", selection: $window) {
                    Text("All").tag(0.0)
                    Text("30 s").tag(30.0)
                    Text("15 s").tag(15.0)
                    Text("8 s").tag(8.0)
                }
                .pickerStyle(.segmented)
            }
            chart
        }
    }

    @ViewBuilder private var chart: some View {
        let base = Chart(points) { p in
            LineMark(x: .value("Seconds", p.t), y: .value("Value", p.value))
                .foregroundStyle(by: .value("Series", p.series))
                .lineStyle(StrokeStyle(lineWidth: 2, dash: p.series.hasPrefix("Temperature") ? [4, 3] : []))
                .interpolationMethod(.monotone)
        }
        .chartXAxisLabel("seconds")
        .chartLegend(position: .bottom)
        .frame(minHeight: 200)
        .accessibilityLabel("Shot chart")
        if zoomable, window > 0 {
            base.chartScrollableAxes(.horizontal).chartXVisibleDomain(length: window)
        } else {
            base
        }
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

/// A tiny weight-over-time line for lists.
struct Sparkline: View {
    let samples: [ShotSample]

    var body: some View {
        let thin = downsample(samples, limit: 40)
        Chart(Array(thin.enumerated()), id: \.offset) { _, s in
            LineMark(x: .value("t", s.t), y: .value("g", s.w))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .foregroundStyle(.tint)
        .accessibilityHidden(true)
    }
}
