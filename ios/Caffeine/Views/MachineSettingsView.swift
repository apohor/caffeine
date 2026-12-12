import SwiftUI
import CaffeineKit

/// The machine's own settings, edited from the phone (each change is one request, like the web app).
struct MachineSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var values: [String: JSONValue] = [:]
    @State private var loaded = false
    @State private var message: String?

    var body: some View {
        Form {
            if !loaded {
                HStack { ProgressView(); Text("Reading the machine's settings…") }
            }
            ForEach(MachineSettingsSchema.fields.filter { values[$0.key] != nil }) { field in
                VStack(alignment: .leading, spacing: 2) {
                    control(field)
                    if let hint = field.hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
                }
            }
            let advanced = MachineSettingsSchema.advanced(values)
            if !advanced.isEmpty {
                Section("Other (read only)") {
                    ForEach(advanced, id: \.key) { LabeledContent($0.key, value: $0.value) }
                }
            }
            if let message { Section { Text(message).foregroundStyle(.secondary) } }
        }
        .navigationTitle("Machine settings")
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder private func control(_ f: MachineSettingField) -> some View {
        switch f.kind {
        case .toggle:
            Toggle(f.label, isOn: Binding(get: { values[f.key] == .bool(true) }, set: { set(f.key, .bool($0)) }))
        case .number:
            HStack {
                Text(f.label)
                Spacer()
                TextField("", value: Binding(get: { values[f.key]?.numberValue }, set: { if let n = $0 { set(f.key, .number(n)) } }),
                          format: .number)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
            }
        case let .choice(options):
            Picker(f.label, selection: Binding(get: { values[f.key]?.stringValue ?? options[0] }, set: { set(f.key, .string($0)) })) {
                ForEach(options, id: \.self) { Text($0) }
            }
        case .text:
            HStack {
                Text(f.label)
                Spacer()
                TextField("", text: Binding(get: { values[f.key]?.stringValue ?? "" }, set: { values[f.key] = .string($0) }))
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { set(f.key, values[f.key] ?? .string("")) }
            }
        }
    }

    private func load() async {
        guard let client = settings.machineClient else { message = "Connect to your machine first."; loaded = true; return }
        do {
            values = try await client.settings()
            message = nil
        } catch {
            message = "Couldn't read the settings: \(error.localizedDescription)"
        }
        loaded = true
    }

    private func set(_ key: String, _ value: JSONValue) {
        let old = values[key]
        values[key] = value
        guard let client = settings.machineClient else { return }
        Task {
            do {
                values = try await client.updateSetting(key, to: value)
                message = nil
            } catch {
                values[key] = old
                message = "The machine didn't take that change: \(error.localizedDescription)"
            }
        }
    }
}

/// Preheat reminders: the phone can't start the machine by itself, so these are notifications with a "Preheat now" button.
struct PreheatRemindersView: View {
    @Environment(Notifications.self) private var notifications
    @State private var editing: PreheatSchedule?
    @State private var testSent: String?

    var body: some View {
        List {
            Section {
                ForEach(notifications.schedules) { s in
                    Button { editing = s } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(s.displayName).font(.headline)
                                Text(String(format: "%02d:%02d", s.hour, s.minute) + " · " + s.daysText).font(.subheadline.monospacedDigit())
                                if let next = s.nextTrigger(after: Date()) {
                                    Text("Next: ") .font(.caption).foregroundStyle(.secondary) + Text(next, format: .dateTime.weekday(.abbreviated).hour().minute()).font(.caption).foregroundStyle(.secondary)
                                }
                                if let last = s.lastTrigger(before: Date()) {
                                    Text("Last: ").font(.caption).foregroundStyle(.secondary) + Text(last, format: .dateTime.weekday(.abbreviated).hour().minute()).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if !s.enabled { Text("Off").foregroundStyle(.secondary) }
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { idx in for i in idx { notifications.remove(notifications.schedules[i]) } }
            } footer: {
                Text("An iPhone app can't start your machine in the background, so a reminder is a notification: tap Preheat now and Caffeine sends the command when it opens. Your machine keeps its own auto-preheat setting, which works without the phone.")
            }
            Section {
                Button { Task { testSent = await notifications.sendTest() ? "Sent. It arrives in a few seconds; leave the app to see it. A test does not preheat the machine." : "Notifications are off for Caffeine." } } label: {
                    Label("Send a test reminder", systemImage: "bell.badge")
                }
                if let testSent { Text(testSent).font(.footnote).foregroundStyle(.secondary) }
            }
            if notifications.authorized == false {
                Section { Text("Notifications are off for Caffeine. Turn them on in the Settings app to get reminders.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Preheat reminders")
        .toolbar { Button("Add", systemImage: "plus") { editing = PreheatSchedule() } }
        .sheet(item: $editing) { s in
            PreheatEditView(schedule: s) { notifications.save($0) }
        }
        .task {
            if notifications.authorized == nil { await notifications.refreshStatus() }
        }
    }
}

struct PreheatEditView: View {
    @State var schedule: PreheatSchedule
    let onSave: (PreheatSchedule) -> Void
    @Environment(Notifications.self) private var notifications
    @Environment(\.dismiss) private var dismiss

    init(schedule: PreheatSchedule, onSave: @escaping (PreheatSchedule) -> Void) {
        _schedule = State(initialValue: schedule)
        self.onSave = onSave
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(from: DateComponents(hour: schedule.hour, minute: schedule.minute)) ?? Date()
        } set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            schedule.hour = c.hour ?? 7
            schedule.minute = c.minute ?? 0
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (optional)", text: $schedule.name)
                DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                Section("Days") {
                    ForEach(1...7, id: \.self) { d in
                        Toggle(Calendar.current.weekdaySymbols[d - 1], isOn: Binding(
                            get: { schedule.weekdays.contains(d) },
                            set: { if $0 { schedule.weekdays.insert(d) } else { schedule.weekdays.remove(d) } }))
                    }
                }
                Toggle("On", isOn: $schedule.enabled)
            }
            .navigationTitle("Preheat reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            _ = await notifications.requestAccess()
                            onSave(schedule)
                            dismiss()
                        }
                    }
                    .disabled(schedule.weekdays.isEmpty)
                }
            }
        }
    }
}
