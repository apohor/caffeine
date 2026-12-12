import Foundation
import SwiftData
import CaffeineKit

/// A shot kept on the phone. Shots never leave it except when the user asks the coach about one.
@Model
final class ShotRecord {
    @Attribute(.unique) var id: UUID
    /// The machine's own shot id, for machine shots (so a reconnect doesn't save the same shot twice).
    var machineID: String?
    var startedAt: Date
    var sourceRaw: String
    var name: String
    var profileName: String
    var profileJSON: String?
    /// The trace, JSON-encoded [ShotSample] (SwiftData stores it as one blob).
    var samplesData: Data
    var doseGrams: Double
    var grind: String
    var grindRPM: Double?
    /// The barista's own 1 to 5.
    var rating: Int?
    var tasteRaw: String?
    var note: String
    var bean: BeanBag?

    var analysisModel: String?
    var analysisScore: Int?
    var analysisLabel: String?
    var analysisSummary: String?
    var suggestionChange: String?
    var suggestionRationale: String?
    var suggestionVarKey: String?
    var suggestionBefore: Double?
    var suggestionAfter: Double?
    var suggestionConfidence: String?

    init(id: UUID = UUID(), machineID: String? = nil, startedAt: Date, source: ShotSource, name: String, profileName: String = "",
         profileJSON: String? = nil, samples: [ShotSample], doseGrams: Double = 0, grind: String = "", bean: BeanBag? = nil) {
        self.id = id
        self.machineID = machineID
        self.startedAt = startedAt
        self.sourceRaw = source.rawValue
        self.name = name
        self.profileName = profileName
        self.profileJSON = profileJSON
        self.samplesData = (try? JSONEncoder().encode(samples)) ?? Data()
        self.doseGrams = doseGrams
        self.grind = grind
        self.note = ""
        self.bean = bean
    }

    var source: ShotSource { ShotSource(rawValue: sourceRaw) ?? .meticulous }

    var taste: Taste? {
        get { tasteRaw.flatMap(Taste.init(rawValue:)) }
        set { tasteRaw = newValue?.rawValue }
    }

    var samples: [ShotSample] { (try? JSONDecoder().decode([ShotSample].self, from: samplesData)) ?? [] }

    var metrics: ShotMetrics { ShotMetrics(samples: samples) }

    /// The shot as the coach service takes it.
    var coachShot: CoachAPI.Shot {
        CoachAPI.Shot(id: id.uuidString, name: name, profileName: profileName, source: source, taste: taste, doseGrams: doseGrams,
                      grind: grind, grindRPM: grindRPM, rating: rating, note: note, bean: bean?.coachBean, profile: profileJSON, samples: samples)
    }

    var coachSibling: CoachAPI.Sibling {
        CoachAPI.Sibling(name: name, timeISO: ISO8601DateFormatter().string(from: startedAt), metrics: metrics, rating: rating,
                         note: note.isEmpty ? nil : note)
    }
}
