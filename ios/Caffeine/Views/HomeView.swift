import SwiftUI
import SwiftData
import CaffeineKit

/// An overview like the web's Home: the machine, profile and shot counts, the latest shots and quick actions.
struct HomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MachineConnection.self) private var machine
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
                }
                if let s = machine.status, machine.state == .connected {
                    Section("Right now") {
                        LabeledContent("State", value: MachinePhase.label(for: s.state ?? "idle"))
                        if let t = s.sensors.t { LabeledContent("Temperature", value: String(format: "%.1f °C", t)) }
                        if let w = s.sensors.w { LabeledContent("Weight", value: String(format: "%.1f g", w)) }
                        if let p = s.loadedProfile, !p.isEmpty { LabeledContent("Profile", value: p) }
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
                do { try await settings.machineClient?.action(action); message = nil } catch { message = "The machine didn't take that." }
            }
        } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }
}
