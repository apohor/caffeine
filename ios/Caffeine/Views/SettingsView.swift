import SwiftUI
import StoreKit

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MachineConnection.self) private var machine
    @Environment(MachineFinder.self) private var finder
    @Environment(ScaleManager.self) private var scale
    @Environment(ProStore.self) private var store
    @Environment(CoachModel.self) private var coach
    @State private var showPaywall = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    if let name = settings.machineName, settings.machineSerial != nil {
                        LabeledContent(name, value: settings.machineAddress)
                    }
                    Button {
                        Task { await finder.search(attempts: 1) }
                    } label: {
                        HStack {
                            Text(finder.isSearching ? "Looking on this Wi-Fi…" : "Find my machine")
                            if finder.isSearching { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(finder.isSearching)
                    ForEach(finder.found) { found in
                        Button {
                            settings.use(found)
                            if let url = settings.machineURL { machine.connect(to: url) }
                        } label: {
                            LabeledContent(found.info.name.isEmpty ? "Meticulous" : found.info.name,
                                           value: "\(found.host) · #\(found.info.serial)")
                        }
                    }
                    if let message = finder.message, !finder.isSearching {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                    TextField("Or type its IP address", text: Binding(
                        get: { settings.machineAddress },
                        set: { value in
                            // A typed address is the user's: searches won't replace it.
                            settings.machineAddress = value
                            settings.machineSerial = nil
                            settings.machineName = nil
                        }))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("Connect") {
                        if let url = settings.machineURL { machine.connect(to: url) }
                    }
                    .disabled(settings.machineURL == nil)
                } header: {
                    Text("Meticulous machine")
                } footer: {
                    Text("Caffeine finds the machine on your Wi-Fi by itself. The phone talks to it directly. Caffeine works with Meticulous machines and isn't made by Meticulous.")
                }

                Section {
                    NavigationLink("Machine settings") { MachineSettingsView() }
                    NavigationLink("Preheat reminders") { PreheatRemindersView() }
                } header: {
                    Text("Meticulous controls")
                }

                Section("Scale") {
                    NavigationLink("Bluetooth scale") { ScalePickerView() }
                    Stepper(value: $settings.defaultDose, in: 5...30, step: 0.5) {
                        LabeledContent("Usual dose", value: String(format: "%.1f g", settings.defaultDose))
                    }
                }

                Section {
                    if store.isPro {
                        LabeledContent("Caffeine Pro", value: "Active")
                        if let until = store.proUntil {
                            LabeledContent("Renews or ends", value: until.formatted(date: .abbreviated, time: .omitted))
                        }
                    } else {
                        Button("See Caffeine Pro") { showPaywall = true }
                    }
                    Toggle("Analyze every new shot", isOn: $settings.autoAnalyze)
                    Button("Restore purchases") { Task { await store.restore() } }
                } header: {
                    Text("AI coach")
                } footer: {
                    if let q = coach.quota, !q.pro {
                        Text("\(q.freeLeft) of \(q.freePerMonth) free analyses left this month.")
                    }
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    Text("Your shots, beans and profiles stay on this phone. When the app opens it asks Caffeine's coach service for your plan and allowance, with Apple's signed purchase proof and no shot data. When you use a coach feature, or have Analyze every new shot on, it sends to the service and its AI provider: the shot (readings, name, rating, taste, dose, grind, notes, bag and the profile it ran), up to five earlier shots when you ask what to change next, the two shots you compare, a profile you ask it to name, or the words your phone read from a bag label. Photos never leave the phone. The service doesn't store what it receives.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
    }
}

struct PaywallView: View {
    @Environment(ProStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    feature("Unlimited shot analysis", "sparkles")
                    feature("A coach that tells you what to change next", "arrow.triangle.2.circlepath")
                    feature("Compare two shots, name your profiles, fill in a bag from its label", "square.on.square")
                    feature("Works with your Meticulous, Decent Scale or Bookoo", "cup.and.saucer")
                } footer: {
                    Text("Free: 5 analyses a month. Pro has a fair-use limit per day.")
                }
                Section {
                    if store.products.isEmpty {
                        Text("Loading…").foregroundStyle(.secondary)
                    }
                    ForEach(store.products, id: \.id) { product in
                        Button {
                            Task {
                                await store.purchase(product)
                                if store.isPro { dismiss() }
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text("\(product.displayName): \(product.displayPrice)").font(.headline)
                                if let offer = product.subscription?.introductoryOffer, offer.paymentMode == .freeTrial {
                                    Text("Free for \(offer.period.value) \(Self.unit(offer.period.unit, offer.period.value)), then \(product.displayPrice)")
                                        .font(.caption)
                                }
                            }
                        }
                        .disabled(store.purchasing)
                    }
                    if let err = store.lastError { Text(err).foregroundStyle(.red) }
                } footer: {
                    Text("Renews automatically until you cancel in your Apple account settings at least a day before the period ends.")
                }
                Section {
                    Button("Restore purchases") { Task { await store.restore() } }
                    Link("Terms of Use", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    if let s = Bundle.main.object(forInfoDictionaryKey: "CaffeinePrivacyURL") as? String, let url = URL(string: s), !s.isEmpty {
                        Link("Privacy Policy", destination: url)
                    }
                }
            }
            .navigationTitle("Caffeine Pro")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { if store.products.isEmpty { await store.load() } }
        }
    }

    private func feature(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
    }

    private static func unit(_ u: Product.SubscriptionPeriod.Unit, _ n: Int) -> String {
        switch u {
        case .day: return n == 1 ? "day" : "days"
        case .week: return n == 1 ? "week" : "weeks"
        case .month: return n == 1 ? "month" : "months"
        case .year: return n == 1 ? "year" : "years"
        @unknown default: return ""
        }
    }
}
