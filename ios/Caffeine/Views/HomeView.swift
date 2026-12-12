import SwiftUI
import SwiftData
import CaffeineKit

/// An overview like the web's Home: the machine, profile and shot counts, the latest shots and quick actions.
struct HomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MachineConnection.self) private var machine
    @Environment(Notifications.self) private var notifications
    @Environment(\.modelContext) private var context
    @State private var syncing = false
    @Query(sort: \ShotRecord.startedAt, order: .reverse) private var shots: [ShotRecord]
    @State private var profileCount: Int?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Machine") {
                        Label(machineText, systemImage: machine.state == .connected ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(machine.state == .connected ? .green : .secondary)
                    }
                    if let name = settings.machineName { LabeledContent("Name", value: name) }
                    if !settings.machineAddress.isEmpty { LabeledContent("Address", value: settings.machineAddress) }
                    LabeledContent("Profiles", value: profileCount.map(String.init) ?? "–")
                    LabeledContent("Shots on this phone", value: "\(shots.count)")
                    LabeledContent("Last sync") {
                        if let d = settings.lastHistorySync { Text(d, style: .relative).foregroundStyle(.secondary) + Text(" ago").foregroundStyle(.secondary) } else { Text("Never").foregroundStyle(.secondary) }
                    }
                    Button { Task { await syncNow() } } label: {
                        if syncing { ProgressView() } else { Label("Sync shots from the machine", systemImage: "arrow.triangle.2.circlepath") }
                    }
                    .disabled(syncing || settings.machineClient == nil || machine.state != .connected)
                } footer: {
                    if let m = settings.historySyncMessage { Text(m) }
                }
                if let s = machine.status, machine.state == .connected {
                    Section("Right now") {
                        LabeledContent("State", value: MachinePhase.label(for: s.state ?? "idle"))
                        if let t = s.sensors.t { LabeledContent("Temperature", value: String(format: "%.1f °C", t)) }
                        if let w = s.sensors.w { LabeledContent("Weight", value: String(format: "%.1f g", w)) }
                        if let p = s.loadedProfile, !p.isEmpty { LabeledContent("Profile", value: p) }
                        if PreheatState.isPreheating(lastSent: settings.lastPreheatSent, temperature: s.sensors.t) {
                            Label("Preheating", systemImage: "flame.fill").foregroundStyle(.orange)
                        }
                        LabeledContent("Next preheat reminder") {
                            if let d = notifications.nextPreheat() { Text(d, format: .dateTime.weekday(.abbreviated).hour().minute()).foregroundStyle(.secondary) } else { Text("None").foregroundStyle(.secondary) }
                        }
                        HStack {
                            quick("Preheat", "preheat", "flame")
                            quick("Tare", "tare", "scalemass")
                        }
                        if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                Section("Recent shots") {
                    if shots.isEmpty {
                        Text("No shots yet.").foregroundStyle(.secondary)
                    }
                    ForEach(shots.prefix(3)) { shot in
                        NavigationLink(value: shot) { ShotRow(shot: shot) }
                    }
                }
            }
            .navigationTitle("Home")
            .navigationDestination(for: ShotRecord.self) { ShotDetailView(shot: $0) }
            .task(id: machine.state == .connected) {
                guard machine.state == .connected, let c = settings.machineClient else { return }
                profileCount = (try? await c.profiles())?.count
            }
        }
    }

    private func syncNow() async {
        guard let client = settings.machineClient else { return }
        syncing = true
        defer { syncing = false }
        await ShotSaver(context: context, settings: settings).syncHistory(from: client)
    }

    private var machineText: String {
        switch machine.state {
        case .connected: return "Online"
        case .connecting: return "Connecting"
        case .failed: return "Unreachable"
        case .idle: return "Not connected"
        }
    }

    private func quick(_ title: String, _ action: String, _ icon: String) -> some View {
        Button {
            Task {
                do { try await settings.send(action); message = nil } catch { message = "The machine didn't take that." }
            }
        } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }
}
