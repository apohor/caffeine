import Foundation
import SwiftData
import CaffeineKit

/// A bag of coffee. The active bag is put on every new shot.
@Model
final class BeanBag {
    var name: String
    var roaster: String
    var origin: String
    var process: String
    var roastLevel: String
    var roastDate: Date?
    var notes: String
    var isActive: Bool
    /// Put on new shots with this bag, when set.
    var defaultGrind: String = ""
    var defaultGrindRPM: Double?
    /// Finished bags are hidden from the list but their shots keep them.
    var isArchived: Bool = false
    var createdAt: Date
    @Relationship(deleteRule: .nullify, inverse: \ShotRecord.bean) var shots: [ShotRecord] = []

    init(name: String, roaster: String = "", origin: String = "", process: String = "", roastLevel: String = "", roastDate: Date? = nil,
         notes: String = "", isActive: Bool = false) {
        self.name = name
        self.roaster = roaster
        self.origin = origin
        self.process = process
        self.roastLevel = roastLevel
        self.roastDate = roastDate
        self.notes = notes
        self.isActive = isActive
        self.createdAt = Date()
    }

    var coachBean: CoachAPI.Bean {
        var date = ""
        if let d = roastDate {
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            date = f.string(from: d)
        }
        return CoachAPI.Bean(name: name, roaster: roaster, origin: origin, process: process, roastLevel: roastLevel, roastDate: date,
                             notes: notes)
    }

    /// Days since roast, when the roast date is known.
    var daysOffRoast: Int? {
        guard let d = roastDate else { return nil }
        return Calendar.current.dateComponents([.day], from: d, to: Date()).day
    }
}
