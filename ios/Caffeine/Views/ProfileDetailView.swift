import SwiftUI
import PhotosUI
import CaffeineKit

/// One profile: its name, temperature, variables and stages, editable, plus the raw JSON and its picture.
struct ProfileDetailView: View {
    let summary: ProfileSummary
    var onChanged: () -> Void = {}
    @Environment(AppSettings.self) private var settings
    @Environment(MachineConnection.self) private var machine
    @State private var original: MachineProfile?
    @State private var draft: MachineProfile?
    @State private var error: String?
    @State private var saved = false
    @State private var busy = false
    @State private var photo: PhotosPickerItem?
    @State private var imageVersion = 0
    @State private var showJSON = false

    private var dirty: Bool { draft != nil && draft != original }

    var body: some View {
        Form {
            if let d = draft {
                Section {
                    HStack {
                        Spacer()
                        ProfileArt(profileID: d.id, imagePath: d.image, client: settings.machineClient, version: imageVersion)
                            .frame(width: 120, height: 120)
                        Spacer()
                    }
                    PhotosPicker("Choose a picture", selection: $photo, matching: .images)
                    if ProfileImageStore.load(d.id) != nil {
                        Button("Use the machine's picture", role: .destructive) {
                            ProfileImageStore.remove(d.id); imageVersion += 1
                        }
                    }
                } footer: { Text("Your picture is shown in Caffeine only. The machine keeps its own.") }

                Section("Profile") {
                    TextField("Name", text: Binding(get: { d.name }, set: { draft = d.renamed($0) }))
                    numberRow("Temperature", unit: "°C", path: [.key("temperature")], value: d.temperature, in: d)
                    numberRow("Final weight", unit: "g", path: [.key("final_weight")], value: d.finalWeight, in: d)
                }

                if !d.variables.isEmpty {
                    Section("Variables") {
                        ForEach(Array(d.variables.enumerated()), id: \.offset) { i, v in
                            numberRow(v["name"]?.stringValue ?? v["key"]?.stringValue ?? "Variable", unit: "",
                                      path: [.key("variables"), .index(i), .key("value")], value: v["value"]?.numberValue, in: d)
                        }
                    }
                }

                ForEach(Array(d.stages.enumerated()), id: \.offset) { i, stage in
                    Section {
                        ForEach(d.fields(ofStage: i), id: \.label) { f in
                            numberRow(f.label, unit: "", path: f.path, value: f.value, in: d)
                        }
                    } header: {
                        Text("\(i + 1). \(stage["name"]?.stringValue ?? "Stage") · \(stage["type"]?.stringValue ?? "")")
                    }
                }

                Section {
                    Button("Edit the raw JSON", systemImage: "curlybraces") { showJSON = true }
                    Button("Load on the machine", systemImage: "arrow.down.to.line") { Task { await load(d) } }
                        .disabled(busy || dirty)
                } footer: {
                    if dirty { Text("Save your changes before loading.") }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                if saved && !dirty { Section { Label("Saved on the machine.", systemImage: "checkmark.circle").foregroundStyle(.green) } }
            } else if let error {
                Section { Text(error).foregroundStyle(.red) }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(summary.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(busy ? "Saving…" : "Save") { Task { await save() } }.disabled(!dirty || busy)
            }
        }
        .task { await fetch() }
        .onChange(of: photo) { _, item in
            guard let item, let id = draft?.id else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: data),
                   let jpeg = ui.preparingThumbnail(of: CGSize(width: 600, height: 600))?.jpegData(compressionQuality: 0.8) {
                    ProfileImageStore.save(jpeg, for: id)
                    imageVersion += 1
                }
                photo = nil
            }
        }
        .sheet(isPresented: $showJSON) {
            if let d = draft { ProfileJSONView(profile: d) { draft = $0 } }
        }
    }

    private func numberRow(_ label: String, unit: String, path: [JSONValue.Step], value: Double?, in d: MachineProfile) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("", value: Binding(get: { value ?? 0 }, set: { draft = d.setting(path, to: .number($0)) }),
                      format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
    }

    private func fetch() async {
        guard let client = settings.machineClient else { error = "Set up your machine first."; return }
        do {
            let p = try await client.profile(id: summary.id)
            original = p; draft = p; error = nil
        } catch {
            self.error = "Couldn't read the profile from the machine."
        }
    }

    private func save() async {
        guard let client = settings.machineClient, let d = draft else { return }
        busy = true; saved = false
        defer { busy = false }
        do {
            try await client.save(d)
            original = d; saved = true; error = nil
            onChanged()
        } catch {
            self.error = "The machine didn't accept the change."
        }
    }

    private func load(_ d: MachineProfile) async {
        guard let client = settings.machineClient else { return }
        busy = true
        defer { busy = false }
        do { try await client.load(id: d.id); error = nil } catch { self.error = "The machine wouldn't load it. Stop any shot in progress and try again." }
    }
}

/// The profile's JSON as text, to edit by hand.
struct ProfileJSONView: View {
    let profile: MachineProfile
    var onUse: (MachineProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let error { Text(error).foregroundStyle(.red).padding(.horizontal) }
            }
            .navigationTitle("Raw JSON")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        do {
                            let json = try JSONValue.parse(text)
                            guard json.objectValue != nil else { error = "Expected a JSON object."; return }
                            onUse(MachineProfile(json: json)); dismiss()
                        } catch { self.error = "That isn't valid JSON." }
                    }
                }
            }
            .onAppear { text = profile.json.jsonString(pretty: true) }
        }
    }
}
