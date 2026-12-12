import SwiftUI
import CaffeineKit

/// The coach's analysis as cards (numbers, preparation, recipe changes), like the web app's panel. Falls back to the raw text.
struct ShotAnalysisView: View {
    let shot: ShotRecord
    let summary: String
    @Environment(AppSettings.self) private var settings
    @State private var applying: String?
    @State private var applied: Set<String> = []
    @State private var message: String?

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
                        if let change = item.change { applyButton(change) }
                    }
                }
            }
            if !parsed.suggestions.isEmpty {
                Text("Suggestions").font(.subheadline.bold())
                ForEach(parsed.suggestions, id: \.self) { Text("• ") + Text(ShotDetailView.markdown($0)) }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } else {
            Text(ShotDetailView.markdown(summary))
        }
    }

    @ViewBuilder private func applyButton(_ change: ProfileChange) -> some View {
        let key = change.title
        if applied.contains(key) {
            Label("Applied to the profile on your machine", systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.green)
        } else if applying == key {
            ProgressView()
        } else {
            Button(change.title) { Task { await apply(change, key: key) } }
                .buttonStyle(.bordered)
                .disabled(settings.machineClient == nil)
        }
    }

    /// Finds the shot's profile on the machine by name, applies the change and saves it back.
    private func apply(_ change: ProfileChange, key: String) async {
        guard let client = settings.machineClient else { return }
        applying = key
        defer { applying = nil }
        do {
            let list = try await client.profiles()
            guard let found = list.first(where: { $0.name.caseInsensitiveCompare(shot.profileName) == .orderedSame }) else {
                message = "The profile \"\(shot.profileName)\" isn't on your machine any more."
                return
            }
            let profile = try await client.profile(id: found.id)
            _ = try await client.save(try profile.applying(change))
            applied.insert(key)
            message = "Saved to \"\(found.name)\". Load it from the Profiles tab to use it."
        } catch let ProfileError.notFound(what) {
            message = "That profile has no \(what)."
        } catch {
            message = "Couldn't change the profile: \(error.localizedDescription)"
        }
    }
}
