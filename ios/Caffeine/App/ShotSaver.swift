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
        let name = shot.profileName.isEmpty ? "Shot" : shot.profileName
        let record = ShotRecord(machineID: mid, startedAt: shot.startedAt, source: .meticulous, name: name, profileName: shot.profileName,
                                profileJSON: shot.profileJSON, samples: shot.samples, doseGrams: last?.doseGrams ?? settings.defaultDose,
                                grind: last?.grind ?? "", bean: activeBean)
        context.insert(record)
        try? context.save()
        return record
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
