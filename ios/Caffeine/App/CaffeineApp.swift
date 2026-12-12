import SwiftUI
import SwiftData

@main
struct CaffeineApp: App {
    @State private var settings = AppSettings()
    @State private var machine = MachineConnection()
    @State private var finder = MachineFinder()
    @State private var scale = ScaleManager()
    @State private var notifications = Notifications()
    @State private var store: ProStore
    @State private var coach: CoachModel
    private let container: ModelContainer

    init() {
        let store = ProStore()
        _store = State(initialValue: store)
        _coach = State(initialValue: CoachModel(store: store))
        do {
            container = try ModelContainer(for: ShotRecord.self, BeanBag.self)
        } catch {
            fatalError("Couldn't open the shot store: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(machine)
                .environment(finder)
                .environment(scale)
                .environment(notifications)
                .environment(store)
                .environment(coach)
        }
        .modelContainer(container)
    }
}
