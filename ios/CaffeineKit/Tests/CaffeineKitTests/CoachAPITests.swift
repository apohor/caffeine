import XCTest
@testable import CaffeineKit

final class CoachAPITests: XCTestCase {
    func testShotEncodesAsTheServiceExpects() throws {
        let shot = CoachAPI.Shot(id: "s1", name: "Morning", source: .bookoo, taste: .sour, doseGrams: 18,
                                 profile: #"{"name":"x"}"#, samples: [ShotSample(t: 0, w: 0, f: 0), ShotSample(t: 1, w: 2, f: 2)])
        let req = CoachAPI.AnalyzeRequest(proof: .init(appTransaction: "jws", transaction: nil), shot: shot)
        let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(req)) as! [String: Any]
        XCTAssertEqual(obj["app_transaction"] as? String, "jws")
        XCTAssertNil(obj["transaction"])
        let s = obj["shot"] as! [String: Any]
        XCTAssertEqual(s["source"] as? String, "bookoo")
        XCTAssertEqual(s["taste"] as? String, "sour")
        XCTAssertEqual(s["dose_g"] as? Double, 18)
        XCTAssertEqual((s["profile"] as? [String: Any])?["name"] as? String, "x")
        XCTAssertEqual((s["samples"] as? [[String: Any]])?.count, 2)
    }

    func testErrorsMapToFailures() {
        let quota = Data(#"{"error":"quota","reason":"free_used","quota":{"pro":false,"free_per_month":5,"free_left":0}}"#.utf8)
        XCTAssertThrowsError(try CoachClient.decode(status: 402, data: quota) as CoachAPI.QuotaState) { err in
            guard case let CoachAPI.Failure.quota(reason, state)? = err as? CoachAPI.Failure else { return XCTFail("\(err)") }
            XCTAssertEqual(reason, "free_used")
            XCTAssertEqual(state?.freeLeft, 0)
        }
        XCTAssertThrowsError(try CoachClient.decode(status: 401, data: Data()) as CoachAPI.QuotaState) {
            XCTAssertEqual($0 as? CoachAPI.Failure, .unverified)
        }
        let ok = Data(#"{"analysis":{"model":"m","summary":"Fast.","rating":{"score":6}},"quota":{"pro":true,"free_per_month":5,"free_left":5,"pro_left_today":39}}"#.utf8)
        let r: CoachAPI.AnalyzeResponse? = try? CoachClient.decode(status: 200, data: ok)
        XCTAssertEqual(r?.analysis.rating?.score, 6)
        XCTAssertEqual(r?.quota?.proLeftToday, 39)
    }

    func testDownsampleKeepsEnds() {
        let s = (0..<100).map { ShotSample(t: Double($0), w: 0) }
        let d = downsample(s, limit: 10)
        XCTAssertEqual(d.count, 10)
        XCTAssertEqual(d.first?.t, 0)
        XCTAssertEqual(d.last?.t, 99)
    }
}
