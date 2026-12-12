import XCTest
@testable import CaffeineKit

final class YieldAndScheduleTests: XCTestCase {
    func testYieldRateIsWeightPerSecond() {
        let s = (0...10).map { ShotSample(t: Double($0), w: Double($0) * 2) }
        let y = YieldRate.series(s)
        XCTAssertEqual(y.count, 11)
        XCTAssertEqual(y[0], 0)
        XCTAssertEqual(y[5], 2, accuracy: 0.001)
        XCTAssertEqual(y[10], 2, accuracy: 0.001)
    }

    func testYieldRateNeverNegativeAndHandlesEmpty() {
        XCTAssertEqual(YieldRate.series([]), [])
        let y = YieldRate.series([ShotSample(t: 0, w: 5), ShotSample(t: 1, w: 3), ShotSample(t: 1, w: 3)])
        XCTAssertEqual(y, [0, 0, 0])
    }

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func testNextAndLastTrigger() {
        // 2026-12-12 is a Saturday (weekday 7).
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 9, minute: 0))!
        let s = PreheatSchedule(name: "Weekday", weekdays: [2, 3, 4, 5, 6], hour: 7, minute: 30)
        let next = s.nextTrigger(after: now, calendar: cal)!
        let last = s.lastTrigger(before: now, calendar: cal)!
        let c = { (d: Date) in self.cal.dateComponents([.year, .month, .day, .hour, .minute], from: d) }
        XCTAssertEqual(c(next).day, 14) // Monday
        XCTAssertEqual(c(next).hour, 7)
        XCTAssertEqual(c(next).minute, 30)
        XCTAssertEqual(c(last).day, 11) // Friday
        var off = s
        off.enabled = false
        XCTAssertNil(off.nextTrigger(after: now, calendar: cal))
        XCTAssertNil(off.lastTrigger(before: now, calendar: cal))
    }

    func testOldSchedulesWithoutANameStillDecode() throws {
        let json = #"{"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","weekdays":[2,3],"hour":6,"minute":15,"enabled":true}"#
        let s = try JSONDecoder().decode(PreheatSchedule.self, from: Data(json.utf8))
        XCTAssertEqual(s.name, "")
        XCTAssertEqual(s.displayName, "Preheat")
        XCTAssertEqual(s.hour, 6)
        let round = try JSONDecoder().decode(PreheatSchedule.self, from: JSONEncoder().encode(PreheatSchedule(name: "A")))
        XCTAssertEqual(round.name, "A")
    }

    func testPreheatState() {
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertFalse(PreheatState.isPreheating(lastSent: nil, temperature: 30, now: now))
        XCTAssertTrue(PreheatState.isPreheating(lastSent: now.addingTimeInterval(-120), temperature: 40, now: now))
        XCTAssertTrue(PreheatState.isPreheating(lastSent: now.addingTimeInterval(-120), temperature: nil, now: now))
        XCTAssertFalse(PreheatState.isPreheating(lastSent: now.addingTimeInterval(-120), temperature: 90, now: now))
        XCTAssertFalse(PreheatState.isPreheating(lastSent: now.addingTimeInterval(-700), temperature: 40, now: now))
    }
}
