import XCTest
@testable import CaffeineKit

final class MachineHistoryTests: XCTestCase {
    private func row(_ id: String, time: Double, points: Int = 3, profile: String = "Londinium") -> String {
        let pts = (0..<points).map {
            #"{"time":\#($0 * 100 + 5000),"profile_time":\#($0 * 100),"shot":{"pressure":9,"flow":2,"weight":\#($0),"temperature":93},"status":"x"}"#
        }.joined(separator: ",")
        return #"{"id":"\#(id)","time":\#(time),"name":"","profile":{"id":"p","name":"\#(profile)"},"data":[\#(pts)]}"#
    }

    func testNewestFirstSkipsKnownAndLimits() throws {
        let data = Data(#"{"history":[\#(row("a", time: 100)),\#(row("b", time: 300)),\#(row("c", time: 200))]}"#.utf8)
        XCTAssertEqual(try MachineHistory.parse(data).map(\.id), ["b", "c", "a"])
        XCTAssertEqual(try MachineHistory.parse(data, known: ["b"]).map(\.id), ["c", "a"])
        XCTAssertEqual(try MachineHistory.parse(data, limit: 1).map(\.id), ["b"])
    }

    func testShotFields() throws {
        let data = Data(#"{"history":[\#(row("a", time: 1_700_000_000, points: 4))]}"#.utf8)
        let s = try XCTUnwrap(MachineHistory.parse(data).first)
        XCTAssertEqual(s.name, "Londinium")
        XCTAssertEqual(s.profileName, "Londinium")
        XCTAssertEqual(s.startedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(s.samples.count, 4)
        XCTAssertEqual(s.samples[1], ShotSample(t: 0.1, w: 1, f: 2, p: 9, temp: 93))
        XCTAssertTrue(try XCTUnwrap(s.profileJSON).contains("Londinium"))
    }

    func testShotsWithoutPointsAreSkippedAndBadPayloadThrows() throws {
        let data = Data(#"{"history":[\#(row("a", time: 1, points: 0))]}"#.utf8)
        XCTAssertTrue(try MachineHistory.parse(data).isEmpty)
        XCTAssertThrowsError(try MachineHistory.parse(Data("[]".utf8)))
    }

    func testDownsampleKeepsEnds() {
        let s = (0..<5000).map { ShotSample(t: Double($0), w: 0) }
        let d = MachineHistory.downsample(s, to: 1500)
        XCTAssertEqual(d.count, 1500)
        XCTAssertEqual(d.first?.t, 0)
        XCTAssertEqual(d.last?.t, 4999)
        XCTAssertEqual(MachineHistory.downsample(Array(s.prefix(10)), to: 1500).count, 10)
    }

    func testShotWithinThirtySecondsOfAKnownOneIsTheSameShot() throws {
        let data = Data(#"{"history":[\#(row("a", time: 1000)),\#(row("b", time: 2000)),\#(row("c", time: 3000))]}"#.utf8)
        // The phone recorded b live under another id, 12 s off; a is 1000 s away and stays.
        let held = [Date(timeIntervalSince1970: 2012), Date(timeIntervalSince1970: 2995)]
        XCTAssertEqual(try MachineHistory.parse(data, knownTimes: held).map(\.id), ["a"])
        XCTAssertEqual(try MachineHistory.parse(data, knownTimes: [Date(timeIntervalSince1970: 2031)]).map(\.id), ["c", "b", "a"])
    }
}
