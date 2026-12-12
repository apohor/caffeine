import XCTest
@testable import CaffeineKit

final class CoachNewEndpointsTests: XCTestCase {
    private func json<T: Encodable>(_ v: T) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(v)) as! [String: Any]
    }

    func testBeanTextIsClippedByScalarsNotCharacters() {
        // "é" as e + combining acute is one Character but two scalars (and two Go runes).
        let decomposed = String(repeating: "e\u{301}", count: 3000)
        XCTAssertEqual(decomposed.count, 3000)
        let clipped = CoachAPI.clipBeanText(decomposed)
        XCTAssertEqual(clipped.unicodeScalars.count, 4000)
        XCTAssertEqual(CoachAPI.clipBeanText("  short  "), "short")
        XCTAssertEqual(CoachAPI.clipBeanText(String(repeating: "a", count: 10)).count, 10)
    }

    func testRequestsEncodeAsTheServiceExpects() throws {
        let a = CoachAPI.Shot(id: "a", name: "A", source: .meticulous, grindRPM: 600, samples: [ShotSample(t: 0, w: 0)])
        let b = CoachAPI.Shot(id: "b", name: "B", source: .meticulous, samples: [ShotSample(t: 0, w: 0)])
        let cmp = try json(CoachAPI.CompareRequest(appTransaction: "jws", transaction: "tx", a: a, b: b))
        XCTAssertEqual(cmp["app_transaction"] as? String, "jws")
        XCTAssertEqual(cmp["transaction"] as? String, "tx")
        XCTAssertEqual((cmp["a"] as? [String: Any])?["id"] as? String, "a")
        XCTAssertEqual((cmp["a"] as? [String: Any])?["grind_rpm"] as? Double, 600)
        XCTAssertNil((cmp["b"] as? [String: Any])?["grind_rpm"])

        let name = try json(CoachAPI.ProfileNameRequest(appTransaction: "jws", transaction: nil,
                                                        profile: RawJSON(Data(#"{"name":"x"}"#.utf8)), currentName: "x"))
        XCTAssertEqual((name["profile"] as? [String: Any])?["name"] as? String, "x")
        XCTAssertEqual(name["current_name"] as? String, "x")

        let bean = try json(CoachAPI.BeanTextRequest(appTransaction: "jws", transaction: nil, text: "ONYX"))
        XCTAssertEqual(bean["text"] as? String, "ONYX")
    }

    func testResponsesDecode() throws {
        let c: CoachAPI.CompareResponse = try CoachClient.decode(status: 200, data: Data(
            ###"{"comparison":{"model":"m","created_at":"2026-12-12T00:00:00Z","markdown":"## Headline"},"quota":{"pro":true,"free_per_month":5,"free_left":5}}"###.utf8))
        XCTAssertEqual(c.comparison.markdown, "## Headline")
        let n: CoachAPI.ProfileNameResponse = try CoachClient.decode(status: 200, data: Data(
            #"{"suggestion":{"model":"m","name":"Steady Ramp","reason":"9 bar"}}"#.utf8))
        XCTAssertEqual(n.suggestion.name, "Steady Ramp")
        let b: CoachAPI.BeanTextResponse = try CoachClient.decode(status: 200, data: Data(
            #"{"bean":{"name":"Monarch","roaster":"Onyx","confidence":0.8,"notes":null},"model":"m"}"#.utf8))
        XCTAssertEqual(b.bean.roaster, "Onyx")
        XCTAssertEqual(b.bean.notes, "")
        XCTAssertEqual(b.bean.confidence, 0.8)
    }

    func testProRequiredOnTheNewEndpointsIsAQuotaFailure() {
        let body = Data(#"{"error":"quota","reason":"pro_required"}"#.utf8)
        XCTAssertThrowsError(try CoachClient.decode(status: 402, data: body) as CoachAPI.CompareResponse) {
            guard case let CoachAPI.Failure.quota(reason, _)? = $0 as? CoachAPI.Failure else { return XCTFail("\($0)") }
            XCTAssertEqual(reason, "pro_required")
        }
        XCTAssertThrowsError(try CoachClient.decode(status: 501, data: Data()) as CoachAPI.CompareResponse) {
            XCTAssertEqual($0 as? CoachAPI.Failure, .server(status: 501))
        }
    }
}
