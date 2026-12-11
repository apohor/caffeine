import XCTest
@testable import CaffeineKit

final class MeticulousRecorderTests: XCTestCase {
    private func frame(_ id: String, _ i: Int, extracting: Bool = true, state: String = "brewing") -> MachineStatus {
        MachineStatus(id: id, state: state, extracting: extracting, profileTime: Double(i) * 250, loadedProfile: "Classic",
                      sensors: .init(p: 9, f: 2, w: Double(i) * 0.4, t: 93, g: 1.8))
    }

    func testRecordsAShotUntilItEnds() {
        var r = MeticulousRecorder()
        for i in 0..<40 { XCTAssertNil(r.ingest(frame("s1", i))) }
        XCTAssertEqual(r.liveSamples.count, 40)
        let shot = r.ingest(frame("s1", 40, extracting: false, state: "purge"))
        XCTAssertEqual(shot?.machineID, "s1")
        XCTAssertEqual(shot?.profileName, "Classic")
        XCTAssertEqual(shot?.samples.count, 40)
        XCTAssertEqual(shot?.samples.last?.t ?? 0, 9.75, accuracy: 0.001)
        XCTAssertEqual(shot?.samples.first?.p, 9)
        // Later frames of the same shot are ignored.
        XCTAssertNil(r.ingest(frame("s1", 41)))
    }

    func testDropsShortTraces() {
        var r = MeticulousRecorder()
        for i in 0..<5 { _ = r.ingest(frame("tare", i)) }
        XCTAssertNil(r.ingest(frame("tare", 5, extracting: false, state: "idle")))
    }

    func testNewIDFlushesThePreviousShot() {
        var r = MeticulousRecorder()
        for i in 0..<25 { _ = r.ingest(frame("a", i)) }
        let shot = r.ingest(frame("b", 0))
        XCTAssertEqual(shot?.machineID, "a")
    }
}

final class ScaleShotRecorderTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// A 10 Hz stream: still for 2 s, then 2 g/s for 14 s, then still.
    private func run(_ r: inout ScaleShotRecorder, until end: Double = 40) -> [ScaleShotRecorder.Outcome] {
        var out: [ScaleShotRecorder.Outcome] = []
        var t = 0.0
        while t <= end {
            let grams = t < 2 ? 0 : min(28, (t - 2) * 2)
            if let o = r.ingest(grams: grams, at: t0.addingTimeInterval(t)) { out.append(o) }
            t += 0.1
        }
        return out
    }

    func testStartsAndStopsByItself() {
        var r = ScaleShotRecorder()
        let out = run(&r)
        XCTAssertEqual(out.first, .started)
        guard case let .finished(samples)? = out.last else { return XCTFail("no shot: \(out)") }
        let m = ShotMetrics(samples: samples)
        XCTAssertEqual(m.finalWeight, 28, accuracy: 0.01)
        XCTAssertEqual(m.duration, 14, accuracy: 1.0)
        XCTAssertEqual(m.peakFlow, 2, accuracy: 0.2)
        XCTAssertEqual(out.count, 2)
    }

    func testCupRemovedEndsTheShot() {
        var r = ScaleShotRecorder()
        var out: [ScaleShotRecorder.Outcome] = []
        for i in 0...120 {
            let t = Double(i) / 10
            let grams = i < 110 ? max(0, (t - 1) * 2) : -150
            if let o = r.ingest(grams: grams, at: t0.addingTimeInterval(t)) { out.append(o) }
        }
        guard case let .finished(samples)? = out.last else { return XCTFail("no shot: \(out)") }
        XCTAssertGreaterThan(samples.map(\.w).max() ?? 0, 18)
        XCTAssertTrue(samples.allSatisfy { $0.w >= 0 })
    }

    func testATapIsDiscarded() {
        var r = ScaleShotRecorder()
        r.start(at: t0)
        _ = r.ingest(grams: 1, at: t0.addingTimeInterval(1))
        XCTAssertEqual(r.stop(), .discarded)
    }
}
