import XCTest
@testable import CaffeineKit

final class SettingsAndScheduleTests: XCTestCase {
    func testSchemaKeysAreUniqueAndAdvancedHidesKnown() {
        let keys = MachineSettingsSchema.fields.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count)
        let adv = MachineSettingsSchema.advanced(["enable_sounds": .bool(true), "zzz": .number(3), "aaa": .string("x"), "ratio": .number(1.5)])
        XCTAssertEqual(adv.map(\.key), ["aaa", "ratio", "zzz"])
        XCTAssertEqual(adv.map(\.value), ["x", "1.5", "3"])
        XCTAssertEqual(MachineSettingsSchema.display(.bool(false)), "off")
    }

    func testScheduleTriggersAndText() {
        let s = PreheatSchedule(weekdays: [2, 4, 9, 0], hour: 30, minute: -5)
        XCTAssertEqual(s.weekdays, [2, 4])
        XCTAssertEqual(s.hour, 23)
        XCTAssertEqual(s.minute, 0)
        XCTAssertEqual(s.triggers.map(\.components.weekday), [2, 4])
        XCTAssertEqual(s.triggers.count, Set(s.triggers.map(\.identifier)).count)
        XCTAssertEqual(s.daysText, "Mon, Wed")
        XCTAssertEqual(PreheatSchedule().daysText, "Mon–Fri")
        XCTAssertEqual(PreheatSchedule(weekdays: Set(1...7)).daysText, "Every day")
        var off = PreheatSchedule()
        off.enabled = false
        XCTAssertTrue(off.triggers.isEmpty)
    }

    func testScheduleRoundTripsThroughJSON() throws {
        let s = PreheatSchedule(weekdays: [1, 7], hour: 8, minute: 15)
        let back = try JSONDecoder().decode(PreheatSchedule.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }
}
