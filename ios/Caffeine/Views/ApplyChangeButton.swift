import SwiftUI
import CaffeineKit

/// A button that applies one recipe change to a profile on the machine: finds the profile by name, changes it, saves it back.
struct ApplyChangeButton: View {
    let change: ProfileChange
    let profileName: String
    var profileJSON: String? = nil
    @Environment(AppSettings.self) private var settings
    @State private var working = false
    @State private var done = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if done {
                Label("Applied to the profile on your machine", systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.green)
            } else if working {
                ProgressView()
            } else {
                Button(change.title) { Task { await apply() } }
                    .buttonStyle(.bordered)
                    .disabled(settings.machineClient == nil)
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    static func profileID(in json: String?) -> String? {
        guard let data = json?.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = o["id"] as? String, !id.isEmpty else { return nil }
        return id
    }

    private func apply() async {
        guard let client = settings.machineClient else { return }
        working = true
        defer { working = false }
        do {
            let list = try await client.profiles()
            // Names are not unique: use the profile the shot ran when we have its id.
            let wantID = Self.profileID(in: profileJSON)
            let match = wantID.flatMap { id in list.first { $0.id == id } }
                ?? list.first { $0.name.caseInsensitiveCompare(profileName) == .orderedSame }
            guard let found = match else {
                message = "The profile \"\(profileName)\" isn't on your machine any more."
                return
            }
            let profile = try await client.profile(id: found.id)
            _ = try await client.save(try profile.applying(change))
            done = true
            message = "Saved to \"\(found.name)\". Load it from the Profiles tab to use it."
        } catch let ProfileError.notFound(what) {
            message = "That profile has no \(what)."
        } catch {
            message = "Couldn't change the profile: \(error.localizedDescription)"
        }
    }
}
