import SwiftUI
import SwiftData
import CaffeineKit

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Query(sort: \ShotRecord.startedAt, order: .reverse) private var shots: [ShotRecord]

    var body: some View {
        NavigationStack {
            Group {
                if shots.isEmpty {
                    ContentUnavailableView("No shots yet", systemImage: "cup.and.saucer",
                                           description: Text("Pull a shot on your Meticulous, or with a connected scale, and it shows up here."))
                } else {
                    List {
                        ForEach(shots) { shot in
                            NavigationLink(value: shot) { ShotRow(shot: shot) }
                        }
                        .onDelete { idx in
                            for i in idx { context.delete(shots[i]) }
                            try? context.save()
                        }
                    }
                }
            }
            .navigationTitle("Shots")
            .refreshable {
                if let client = settings.machineClient { await ShotSaver(context: context, settings: settings).syncHistory(from: client) }
            }
            .navigationDestination(for: ShotRecord.self) { ShotDetailView(shot: $0) }
        }
    }
}

struct ShotRow: View {
    let shot: ShotRecord

    var body: some View {
        let m = shot.metrics
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(shot.name).font(.headline)
                Spacer()
                if let r = shot.rating { Text(String(repeating: "★", count: r)).foregroundStyle(.orange) }
            }
            HStack(spacing: 12) {
                Text(shot.startedAt, format: .dateTime.month().day().hour().minute())
                Text(String(format: "%.0f s · %.1f g", m.duration, m.finalWeight))
                if let p = m.peakPressure { Text(String(format: "%.1f bar", p)) }
                Text(shot.source.displayName)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Sparkline(samples: shot.samples).frame(height: 22)
        }
    }
}

struct ShotDetailView: View {
    @Bindable var shot: ShotRecord

    init(shot: ShotRecord) {
        _shot = Bindable(wrappedValue: shot)
    }
    @Environment(CoachModel.self) private var coach
    @Environment(ProStore.self) private var store
    @Query(sort: \BeanBag.createdAt, order: .reverse) private var beans: [BeanBag]
    @Query(sort: \ShotRecord.startedAt, order: .reverse) private var allShots: [ShotRecord]

    private var siblings: [ShotRecord] {
        allShots.filter { $0.id != shot.id && $0.source.isScale == shot.source.isScale
            && (shot.source.isScale || $0.profileName == shot.profileName) && $0.startedAt < shot.startedAt }
            .prefix(5).map { $0 }
    }

    var body: some View {
        @Bindable var coach = coach
        Form {
            Section {
                ShotChart(samples: shot.samples, zoomable: true)
                MetricsRow(metrics: shot.metrics, dose: shot.doseGrams)
                LabeledContent("Peak flow", value: String(format: "%.1f g/s", shot.metrics.peakFlow))
                if let d = shot.metrics.firstDrip { LabeledContent("First drip", value: String(format: "%.0f s", d)) }
                LabeledContent("Readings", value: "\(shot.samples.count)")
                if !shot.profileName.isEmpty { LabeledContent("Profile", value: shot.profileName) }
            }
            Section("Your notes") {
                TextField("Name", text: $shot.name)
                Picker("Rating", selection: $shot.rating) {
                    Text("None").tag(Int?.none)
                    ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag(Int?.some($0)) }
                }
                Picker("Taste", selection: $shot.tasteRaw) {
                    Text("Not set").tag(String?.none)
                    ForEach(Taste.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(String?.some($0.rawValue)) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Dose")
                    Spacer()
                    TextField("g", value: $shot.doseGrams, format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                    Text("g")
                }
                TextField("Grind setting", text: $shot.grind)
                HStack {
                    Text("Grinder speed")
                    Spacer()
                    TextField("RPM", value: $shot.grindRPM, format: .number.precision(.fractionLength(0...0)))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                    Text("rpm")
                }
                Picker("Beans", selection: $shot.bean) {
                    Text("None").tag(BeanBag?.none)
                    ForEach(beans) { Text($0.name).tag(BeanBag?.some($0)) }
                }
                TextField("Note", text: $shot.note, axis: .vertical)
                HStack {
                    Button(voice.listening ? "Stop" : "Dictate a note", systemImage: voice.listening ? "stop.circle.fill" : "mic") {
                        if voice.listening {
                            voice.stop()
                        } else {
                            Task { await voice.start() }
                        }
                    }
                    if voice.listening { Text(voice.text).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                }
                EmptyView().onChange(of: voice.listening) { was, now in
                    guard was, !now, !voice.text.isEmpty else { return }
                    shot.note += (shot.note.isEmpty ? "" : " ") + voice.text
                    voice.clearText()
                }
                if let m = voice.message { Text(m).font(.footnote).foregroundStyle(.secondary) }
            }
            coachSection
            compareSection
        }
        .navigationTitle(shot.name)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Coach", isPresented: Binding(get: { coach.message != nil }, set: { if !$0 { coach.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(coach.message ?? "")
        }
    }

    @State private var comparing: ShotRecord?
    @State private var voice = VoiceNote()

    /// Other shots to compare this one with: same kind of shot and, for machine shots, the same profile.
    private var comparable: [ShotRecord] {
        allShots.filter { $0.id != shot.id && $0.source.isScale == shot.source.isScale && (shot.source.isScale || $0.profileName == shot.profileName) }
            .prefix(20).map { $0 }
    }

    @ViewBuilder private var compareSection: some View {
        if !comparable.isEmpty {
            Section {
                Menu("Compare with another shot", systemImage: "arrow.left.arrow.right") {
                    ForEach(comparable) { other in
                        Button("\(other.name) · \(other.startedAt.formatted(.dateTime.month().day().hour().minute()))") { comparing = other }
                    }
                }
            } footer: {
                Text("The coach compares the two shots side by side (Caffeine Pro).")
            }
            .sheet(item: $comparing) { CompareView(a: shot, b: $0) }
        }
    }

    @ViewBuilder private var coachSection: some View {
        Section {
            if let summary = shot.analysisSummary {
                if let score = shot.analysisScore {
                    LabeledContent("Coach's score", value: "\(score)/10" + (shot.analysisLabel.map { " · \($0)" } ?? ""))
                }
                ShotAnalysisView(shot: shot, summary: summary)
            }
            if let change = shot.suggestionChange {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Next shot: \(change)").font(.headline)
                    if let why = shot.suggestionRationale { Text(why).foregroundStyle(.secondary) }
                    if let c = shot.suggestionConfidence, !c.isEmpty { Text("Confidence: \(c)").font(.caption).foregroundStyle(.secondary) }
                    if let k = shot.suggestionVarKey, let after = shot.suggestionAfter {
                        if let before = shot.suggestionBefore {
                            Text("\(k): \(before.formatted()) → \(after.formatted())").font(.callout.monospacedDigit())
                        }
                        ApplyChangeButton(change: .setVariable(key: k, value: after), profileName: shot.profileName, profileJSON: shot.profileJSON)
                    }
                }
            }
            if coach.working.contains(shot.id) {
                HStack { ProgressView(); Text("Asking the coach…") }
            } else if coach.isAvailable {
                Button(shot.analysisSummary == nil ? "Analyze this shot" : "Analyze again", systemImage: "sparkles") {
                    Task { await coach.analyze(shot) }
                }
                Button("What should I change next?", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await coach.coach(shot, siblings: siblings) }
                }
            }
        } header: {
            Text("AI coach")
        } footer: {
            if let q = coach.quota, !q.pro {
                Text("\(q.freeLeft) of \(q.freePerMonth) free analyses left this month. Caffeine Pro includes unlimited analysis and the coach.")
            } else if !coach.isAvailable {
                Text("The coach isn't set up in this build.")
            } else {
                Text("Asking the coach sends this shot's readings and notes to Caffeine's coach service and its AI provider. The service doesn't store them.")
            }
        }
    }

    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
