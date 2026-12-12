import SwiftUI
import CaffeineKit

/// The coach's analysis as cards (numbers, preparation, recipe changes), like the web app's panel. Falls back to the raw text.
struct ShotAnalysisView: View {
    let shot: ShotRecord
    let summary: String

    var body: some View {
        let parsed = ParsedAnalysis(markdown: summary)
        if parsed.ok {
            if !parsed.tldr.isEmpty { Text(ShotDetailView.markdown(parsed.tldr)) }
            if !parsed.observations.isEmpty {
                Text("The numbers").font(.subheadline.bold())
                ForEach(Array(parsed.observations.enumerated()), id: \.offset) { _, o in
                    VStack(alignment: .leading, spacing: 2) {
                        if !o.label.isEmpty { Text(o.label).font(.caption.bold()).foregroundStyle(.secondary) }
                        Text(ShotDetailView.markdown(o.body))
                    }
                }
            }
            if !parsed.preparation.isEmpty {
                Text("Preparation").font(.subheadline.bold())
                ForEach(parsed.preparation, id: \.self) { Text("• ") + Text(ShotDetailView.markdown($0)) }
            }
            if !parsed.recipe.isEmpty {
                Text("Recipe changes").font(.subheadline.bold())
                ForEach(Array(parsed.recipe.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(ShotDetailView.markdown(item.body))
                        if let change = item.change { ApplyChangeButton(change: change, profileName: shot.profileName, profileJSON: shot.profileJSON) }
                    }
                }
            }
            if !parsed.suggestions.isEmpty {
                Text("Suggestions").font(.subheadline.bold())
                ForEach(parsed.suggestions, id: \.self) { Text("• ") + Text(ShotDetailView.markdown($0)) }
            }
        } else {
            Text(ShotDetailView.markdown(summary))
        }
    }
}

extension ShotAnalysisView {
    /// The comparison report: its `##` sections as headed paragraphs.
    @ViewBuilder static func sections(_ markdown: String) -> some View {
        let blocks = markdown.components(separatedBy: "\n## ").enumerated().map { i, b in
            i == 0 ? b.replacingOccurrences(of: "## ", with: "", options: .anchored) : b
        }
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                let lines = block.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                if lines.count == 2 {
                    Text(String(lines[0])).font(.subheadline.bold())
                    Text(ShotDetailView.markdown(String(lines[1]).trimmingCharacters(in: .whitespacesAndNewlines)))
                } else {
                    Text(ShotDetailView.markdown(block))
                }
            }
        }
    }
}
