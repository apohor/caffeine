import SwiftUI
import CaffeineKit

/// Two shots side by side: their figures, then the coach's written comparison.
struct CompareView: View {
    let a: ShotRecord
    let b: ShotRecord
    @Environment(CoachModel.self) private var coach
    @Environment(\.dismiss) private var dismiss
    @State private var report: String?
    @State private var asking = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            Text("")
                            Text("A").bold(); Text("B").bold()
                        }
                        row("Duration", a.metrics.duration, b.metrics.duration, "%.0f s")
                        row("Yield", a.metrics.finalWeight, b.metrics.finalWeight, "%.1f g")
                        row("Peak flow", a.metrics.peakFlow, b.metrics.peakFlow, "%.1f g/s")
                        if let pa = a.metrics.peakPressure, let pb = b.metrics.peakPressure { row("Peak pressure", pa, pb, "%.1f bar") }
                        if a.doseGrams > 0 || b.doseGrams > 0 { row("Dose", a.doseGrams, b.doseGrams, "%.1f g") }
                    }
                    .font(.callout.monospacedDigit())
                } header: {
                    Text("\(a.name) (A) and \(b.name) (B)")
                }
                Section {
                    if let report {
                        ShotAnalysisView.sections(report)
                    } else if asking {
                        HStack { ProgressView(); Text("Asking the coach…") }
                    } else {
                        Button("Ask the coach to compare", systemImage: "sparkles") { Task { await ask() } }
                    }
                } header: {
                    Text("Coach")
                } footer: {
                    Text("Comparing sends both shots in full (readings, notes, rating, taste, dose, grind, bag and profile) to Caffeine's coach service and its AI provider (Caffeine Pro). The service doesn't store them.")
                }
            }
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func row(_ title: String, _ x: Double, _ y: Double, _ format: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).gridColumnAlignment(.leading)
            Text(String(format: format, x))
            Text(String(format: format, y))
        }
    }

    private func ask() async {
        asking = true
        defer { asking = false }
        report = await coach.compare(a, b)
    }
}
