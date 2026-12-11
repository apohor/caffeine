import SwiftUI
import SwiftData
import CaffeineKit

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(MachineConnection.self) private var machine
    @Environment(ScaleManager.self) private var scale
    @Environment(ProStore.self) private var store
    @Environment(CoachModel.self) private var coach
    @Environment(\.scenePhase) private var scenePhase
    /// The shot just finished, shown right away so the user can rate it.
    @State private var justFinished: ShotRecord?

    var body: some View {
        @Bindable var coach = coach
        TabView {
            BrewView(justFinished: $justFinished)
                .tabItem { Label("Brew", systemImage: "cup.and.saucer") }
            HistoryView()
                .tabItem { Label("Shots", systemImage: "list.bullet") }
            BeansView()
                .tabItem { Label("Beans", systemImage: "leaf") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .sheet(isPresented: $coach.needsPro) { PaywallView() }
        .task { start() }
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
        if let url = settings.machineURL { machine.connect(to: url) }
        Task { await coach.refreshQuota() }
    }

    private func finished(_ record: ShotRecord) {
        justFinished = record
        if settings.autoAnalyze, coach.isAvailable {
            Task { await coach.analyze(record) }
        }
    }
}
