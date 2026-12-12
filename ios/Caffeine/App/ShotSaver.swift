import Foundation
import SwiftData
import CaffeineKit

/// Saves finished shots from the machine and the scale, with the active bag and dose.
@MainActor
struct ShotSaver {
    let context: ModelContext
    let settings: AppSettings

    private var activeBean: BeanBag? {
        var d = FetchDescriptor<BeanBag>(predicate: #Predicate<BeanBag> { $0.isActive })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    /// The dose and grind of the last shot, the best guess for the next one.
    private var last: ShotRecord? {
        var d = FetchDescriptor<ShotRecord>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    @discardableResult
    func save(machineShot shot: RecordedShot) -> ShotRecord? {
        let mid = shot.machineID
        let existing = FetchDescriptor<ShotRecord>(predicate: #Predicate<ShotRecord> { $0.machineID == mid })
        if let n = try? context.fetchCount(existing), n > 0 { return nil }
        // The same shot may already be here under its history id.
        let lo = shot.startedAt.addingTimeInterval(-MachineHistory.sameShotWindow), hi = shot.startedAt.addingTimeInterval(MachineHistory.sameShotWindow)
        let near = FetchDescriptor<ShotRecord>(predicate: #Predicate<ShotRecord> { $0.machineID != nil && $0.startedAt >= lo && $0.startedAt <= hi })
        if let n = try? context.fetchCount(near), n > 0 { return nil }
        let name = shot.profileName.isEmpty ? "Shot" : shot.profileName
        let record = ShotRecord(machineID: mid, startedAt: shot.startedAt, source: .meticulous, name: name, profileName: shot.profileName,
                                profileJSON: shot.profileJSON, samples: shot.samples, doseGrams: last?.doseGrams ?? settings.defaultDose,
                                grind: grindDefault(), bean: activeBean)
        record.grindRPM = activeBean?.defaultGrindRPM ?? last?.grindRPM
        context.insert(record)
        try? context.save()
        return record
    }

    /// The active bag's own grind setting, else the last shot's.
    private func grindDefault() -> String {
        if let g = activeBean?.defaultGrind, !g.isEmpty { return g }
        return last?.grind ?? ""
    }

    /// Brings in shots the machine pulled while the phone was away (newest 30 it does not have yet).
    /// Imported shots carry no dose or bag, as the phone did not see them.
    @discardableResult
    func syncHistory(from client: MachineClient) async -> Int {
        guard let data = try? await client.historyData() else {
            settings.historySyncMessage = "Couldn't read the machine's history."
            return 0
        }
        let all = (try? context.fetch(FetchDescriptor<ShotRecord>())) ?? []
        let known = Set(all.compactMap(\.machineID))
        let times = all.filter { $0.machineID != nil }.map(\.startedAt)
        guard let shots = try? MachineHistory.parse(data, known: known, knownTimes: times) else {
            settings.historySyncMessage = "The machine's history wasn't in a form the app reads."
            return 0
        }
        for h in shots {
            context.insert(ShotRecord(machineID: h.id, startedAt: h.startedAt, source: .meticulous, name: h.name, profileName: h.profileName,
                                      profileJSON: h.profileJSON, samples: h.samples, doseGrams: settings.defaultDose))
        }
        try? context.save()
        settings.lastHistorySync = Date()
        settings.historySyncMessage = shots.isEmpty ? "Up to date." : "Added \(shots.count) shot\(shots.count == 1 ? "" : "s") from the machine."
        return shots.count
    }

    @discardableResult
    func save(scaleShot samples: [ShotSample], source: ShotSource, startedAt: Date) -> ShotRecord {
        let lastScale = last
        let record = ShotRecord(startedAt: startedAt, source: source, name: activeBean?.name ?? "Espresso", samples: samples,
                                doseGrams: lastScale?.doseGrams ?? settings.defaultDose, grind: lastScale?.grind ?? "", bean: activeBean)
        context.insert(record)
        try? context.save()
        return record
    }
}
