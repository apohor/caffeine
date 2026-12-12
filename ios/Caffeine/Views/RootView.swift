import SwiftUI
import SwiftData
import CaffeineKit

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(MachineConnection.self) private var machine
    @Environment(MachineFinder.self) private var finder
    @Environment(ScaleManager.self) private var scale
    @Environment(ProStore.self) private var store
    @Environment(CoachModel.self) private var coach
    @Environment(Notifications.self) private var notifications
    @Environment(\.scenePhase) private var scenePhase
    /// The shot just finished, shown right away so the user can rate it.
    @State private var justFinished: ShotRecord?

    var body: some View {
        @Bindable var coach = coach
        TabView {
            HomeView()
                .tabItem { Label("Home", systemImage: "house") }
            BrewView(justFinished: $justFinished)
                .tabItem { Label("Brew", systemImage: "cup.and.saucer") }
            ProfilesView()
                .tabItem { Label("Profiles", systemImage: "slider.horizontal.3") }
            HistoryView()
                .tabItem { Label("Shots", systemImage: "list.bullet") }
            BeansView()
                .tabItem { Label("Beans", systemImage: "leaf") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .sheet(isPresented: $coach.needsPro) { PaywallView() }
        .onChange(of: notifications.preheatRequested) { _, asked in
            guard asked else { return }
            notifications.preheatRequested = false
            Task { try? await settings.machineClient?.action("preheat") }
        }
        .task { start() }
        .onChange(of: machine.state) { _, state in
            // The machine moved (a new address from the router) or was never set up: look for it again, at most once a minute.
            guard case .failed = state, settings.mayDiscoverMachine, !finder.isSearching else { return }
            if let last = finder.lastSearch, Date().timeIntervalSince(last) < 60 { return }
            Task { await discoverMachine() }
        }
        .onChange(of: machine.state) { _, state in
            guard state == .connected, let client = settings.machineClient else { return }
            Task { await ShotSaver(context: context, settings: settings).syncHistory(from: client) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, let url = settings.machineURL else { return }
            switch machine.state {
            case .connected, .connecting: return
            default: machine.connect(to: url)
            }
        }
    }

    @MainActor
    private func start() {
        store.start()
        let saver = ShotSaver(context: context, settings: settings)
        machine.onShot = { shot in
            if let record = saver.save(machineShot: shot) { finished(record) }
        }
        scale.onShot = { model, startedAt, samples in
            // A machine shot already has the weight; the scale only records when no machine is brewing.
            if machine.isBrewing { return }
            finished(saver.save(scaleShot: samples, source: model.source, startedAt: startedAt))
        }
        if let id = settings.scaleIdentifier.flatMap(UUID.init(uuidString:)) {
            scale.preferredIdentifier = id
            scale.activate()
        }
        if let url = settings.machineURL {
            machine.connect(to: url)
        } else {
            Task { await discoverMachine() }
        }
        Task { await coach.refreshQuota() }
    }

    /// Searches the Wi-Fi and connects to the machine it finds (the remembered one if it's there).
    private func discoverMachine() async {
        let found = await finder.search()
        guard settings.mayDiscoverMachine,
              let pick = MachineDiscovery.pick(found, serial: settings.machineSerial) else { return }
        let moved = pick.host != settings.machineAddress
        settings.use(pick)
        if moved || machine.state != .connected, let url = settings.machineURL {
            machine.connect(to: url)
        }
    }

    private func finished(_ record: ShotRecord) {
        justFinished = record
        // Ask once, the first time a shot ends, so the two notifications can ever show.
        if notifications.authorized == nil { Task { await notifications.requestAccess() } }
        if scenePhase != .active { notifications.shotFinished(record.name) }
        if settings.autoAnalyze, coach.isAvailable {
            Task {
                await coach.analyze(record)
                if scenePhase != .active, record.analysisSummary != nil { notifications.analysisReady(record.name) }
            }
        }
    }
}
