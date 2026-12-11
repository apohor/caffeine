import SwiftUI
import SwiftData
import CaffeineKit

struct BrewView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MachineConnection.self) private var machine
    @Environment(MachineFinder.self) private var finder
    @Environment(ScaleManager.self) private var scale
    @Binding var justFinished: ShotRecord?

    init(justFinished: Binding<ShotRecord?>) {
        _justFinished = justFinished
    }

    var body: some View {
        NavigationStack {
            List {
                machineSection
                scaleSection
                if let shot = justFinished {
                    Section("Last shot") {
                        NavigationLink(value: shot) { ShotRow(shot: shot) }
                    }
                }
            }
            .navigationTitle("Brew")
            .navigationDestination(for: ShotRecord.self) { ShotDetailView(shot: $0) }
        }
    }

    @ViewBuilder private var machineSection: some View {
        Section {
            switch machine.state {
            case .idle:
                if finder.isSearching {
                    Label("Looking for your machine on this Wi-Fi…", systemImage: "magnifyingglass")
                } else if settings.machineURL == nil {
                    Text(finder.message ?? "Find your Meticulous machine in Settings.")
                } else {
                    Text("Not connected")
                }
            case .connecting:
                Label("Connecting to \(settings.machineAddress)…", systemImage: "antenna.radiowaves.left.and.right")
            case let .failed(reason):
                Label(reason, systemImage: "exclamationmark.triangle")
            case .connected:
                if let s = machine.status {
                    LabeledContent("State", value: (s.state ?? "ready").capitalized)
                    if let p = s.loadedProfile, !p.isEmpty { LabeledContent("Profile", value: p) }
                    HStack {
                        reading(s.sensors.p, "bar")
                        reading(s.sensors.f, "ml/s")
                        reading(s.sensors.w, "g")
                        reading(s.sensors.t, "°C")
                    }
                    if !machine.liveSamples.isEmpty { ShotChart(samples: machine.liveSamples) }
                } else {
                    Text("Connected. Waiting for the machine…")
                }
            }
        } header: {
            Text("Meticulous")
        } footer: {
            Text("Shots are saved on this phone when they finish.")
        }
    }

    @ViewBuilder private var scaleSection: some View {
        Section("Scale") {
            if scale.isConnected {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "%.1f g", scale.reading?.grams ?? 0))
                        .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    Spacer()
                    Text(String(format: "%.1f g/s", scale.recorder.flow))
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if scale.isBrewing {
                    ShotChart(samples: scale.recorder.samples)
                    Button("Stop shot", systemImage: "stop.fill") { scale.stopShot() }
                } else {
                    HStack {
                        Button("Tare", systemImage: "scalemass") { scale.tare() }
                            .buttonStyle(.bordered)
                        Spacer()
                        Button("Start shot", systemImage: "play.fill") { scale.startShot() }
                            .buttonStyle(.borderedProminent)
                    }
                    Text("The shot starts by itself when coffee reaches the cup, and stops when it ends.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                NavigationLink("Connect a Decent Scale or Bookoo") { ScalePickerView() }
            }
        }
    }

    private func reading(_ value: Double?, _ unit: String) -> some View {
        VStack {
            Text(value.map { String(format: "%.1f", $0) } ?? "–").font(.title3.monospacedDigit())
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ScalePickerView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ScaleManager.self) private var scale
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            switch scale.state {
            case .off:
                Text("Turn on Bluetooth to connect a scale.")
            case .unauthorized:
                Text("Caffeine needs Bluetooth permission. You can allow it in the Settings app.")
            case let .connecting(name):
                Label("Connecting to \(name)…", systemImage: "dot.radiowaves.left.and.right")
            case let .connected(name):
                Label("Connected to \(name)", systemImage: "checkmark.circle")
                Button("Disconnect", role: .destructive) {
                    scale.disconnect()
                    settings.scaleIdentifier = nil
                }
            case .idle, .scanning:
                Section {
                    ForEach(scale.found) { item in
                        Button(item.name) {
                            settings.scaleIdentifier = item.id.uuidString
                            scale.connect(item)
                        }
                    }
                    if scale.state == .scanning {
                        Label("Looking for scales…", systemImage: "magnifyingglass")
                    } else {
                        Button("Look for scales") { scale.scan() }
                    }
                } footer: {
                    Text("Wake the scale and keep it close to the phone. Caffeine works with the Decent Scale and Bookoo Themis scales.")
                }
            }
        }
        .navigationTitle("Scale")
        .onAppear {
            scale.activate()
            if !scale.isConnected { scale.scan() }
        }
    }
}
