import XCTest
@testable import CaffeineKit

final class ProfileTests: XCTestCase {
    static let sample = """
    {"id":"p1","name":"Londinium","temperature":93,"final_weight":36,
     "display":{"image":"/api/v1/profile/image/abc.png"},
     "variables":[{"key":"peak","name":"Peak","type":"pressure","value":9}],
     "stages":[{"name":"Fill","type":"flow","dynamics":{"points":[[0,4]],"over":"time"},
                "exit_triggers":[{"type":"time","value":20},{"type":"weight","value":2}],
                "limits":[{"type":"pressure","value":6}]}]}
    """

    func profile() throws -> MachineProfile { MachineProfile(json: try JSONValue.parse(Self.sample)) }

    func testAccessors() throws {
        let p = try profile()
        XCTAssertEqual(p.id, "p1")
        XCTAssertEqual(p.name, "Londinium")
        XCTAssertEqual(p.temperature, 93)
        XCTAssertEqual(p.finalWeight, 36)
        XCTAssertEqual(p.image, "/api/v1/profile/image/abc.png")
        XCTAssertEqual(p.variables.count, 1)
        XCTAssertEqual(p.stages.count, 1)
    }

    func testImportUnwrapsAndGivesANewID() throws {
        let wrapped = #"{"profile":{"id":"old","name":"X","stages":[]}}"#
        let p = try MachineProfile.imported(from: wrapped, newID: "new")
        XCTAssertEqual(p.id, "new")
        XCTAssertEqual(p.name, "X")
        let data = #"{"data":{"id":"old","name":"Y"}}"#
        XCTAssertEqual(try MachineProfile.imported(from: data, newID: "n2").name, "Y")
    }

    func testImportRejectsBadInput() {
        XCTAssertThrowsError(try MachineProfile.imported(from: "[1]")) { XCTAssertEqual($0 as? ProfileError, .notAnObject) }
        XCTAssertThrowsError(try MachineProfile.imported(from: #"{"id":"a"}"#)) { XCTAssertEqual($0 as? ProfileError, .missingName) }
        XCTAssertThrowsError(try MachineProfile.imported(from: #"{"name":"  "}"#)) { XCTAssertEqual($0 as? ProfileError, .missingName) }
        XCTAssertThrowsError(try MachineProfile.imported(from: "not json"))
    }

    func testSetVariable() throws {
        let p = try profile().applying(.setVariable(key: "peak", value: 8.5))
        XCTAssertEqual(p.variables[0]["value"]?.numberValue, 8.5)
        XCTAssertThrowsError(try profile().applying(.setVariable(key: "nope", value: 1)))
    }

    func testExitTriggerChangesMatchWithoutCase() throws {
        let removed = try profile().applying(.removeExitTrigger(stage: "fill", type: "TIME"))
        XCTAssertEqual(removed.stages[0]["exit_triggers"]?.arrayValue?.count, 1)
        // Removing again is not an error.
        XCTAssertNoThrow(try removed.applying(.removeExitTrigger(stage: "Fill", type: "time")))
        let set = try profile().applying(.setExitTrigger(stage: "Fill", type: "weight", value: 5))
        XCTAssertEqual(set.stages[0]["exit_triggers"]?.arrayValue?[1]["value"]?.numberValue, 5)
        let added = try profile().applying(.setExitTrigger(stage: "Fill", type: "pressure", value: 3))
        XCTAssertEqual(added.stages[0]["exit_triggers"]?.arrayValue?.count, 3)
        XCTAssertThrowsError(try profile().applying(.setExitTrigger(stage: "Nope", type: "time", value: 1))) {
            guard case let ProfileError.notFound(m)? = $0 as? ProfileError else { return XCTFail() }
            XCTAssertTrue(m.contains("\"Fill\""))
        }
    }

    func testFieldsAndSetPath() throws {
        let p = try profile()
        let f = p.fields(ofStage: 0)
        XCTAssertEqual(f.map(\.label), ["exit · time", "exit · weight", "limit · pressure"])
        let changed = p.setting(f[0].path, to: .number(25))
        XCTAssertEqual(changed.fields(ofStage: 0)[0].value, 25)
        // Untouched parts survive.
        XCTAssertEqual(changed.stages[0]["dynamics"]?["over"]?.stringValue, "time")
    }

    func testSettingCreatesMissingParents() {
        let v = JSONValue.object([:]).setting([.key("a"), .index(1), .key("b")], to: .number(1))
        XCTAssertEqual(v["a"]?.arrayValue?.count, 2)
        XCTAssertEqual(v["a"]?.arrayValue?[1]["b"]?.numberValue, 1)
    }

    func testSummaryDecodesLeniently() throws {
        let data = Data(#"[{"id":"a","name":"A","temperature":"92.5","final_weight":40,"display":{"image":"/api/v1/profile/image/x.png"}},{"id":"b"}]"#.utf8)
        let list = try JSONDecoder().decode([ProfileSummary].self, from: data)
        XCTAssertEqual(list[0].temperature, 92.5)
        XCTAssertEqual(list[0].image, "/api/v1/profile/image/x.png")
        XCTAssertEqual(list[1].name, "")
    }

    func testChangeTitles() {
        XCTAssertEqual(ProfileChange.setVariable(key: "peak", value: 8).title, "Apply: peak = 8")
        XCTAssertEqual(ProfileChange.setVariable(key: "peak", value: 8.5).title, "Apply: peak = 8.5")
    }
}

final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var seen: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append("\(request.httpMethod ?? "") \(request.url.map { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "" } ?? "")")
        let (code, data) = Self.handler?(request) ?? (500, Data())
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class MachineClientTests: XCTestCase {
    func client() -> MachineClient {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        StubURLProtocol.seen = []
        return MachineClient(baseURL: URL(string: "http://192.168.1.5")!, session: URLSession(configuration: c))
    }

    func testListAndGet() async throws {
        let c = client()
        StubURLProtocol.handler = { r in
            r.url!.path.hasSuffix("list") ? (200, Data(#"[{"id":"a","name":"A"}]"#.utf8)) : (200, Data(ProfileTests.sample.utf8))
        }
        let list = try await c.profiles()
        XCTAssertEqual(list.map(\.id), ["a"])
        let p = try await c.profile(id: "a b")
        XCTAssertEqual(p.name, "Londinium")
        XCTAssertEqual(StubURLProtocol.seen, ["GET /api/v1/profile/list", "GET /api/v1/profile/get/a%20b"])
    }

    func testSaveSendsJSON() async throws {
        let c = client()
        var body: Data?
        StubURLProtocol.handler = { r in body = r.httpBody ?? r.httpBodyStream.flatMap { s in
            s.open(); defer { s.close() }
            var d = Data(); var buf = [UInt8](repeating: 0, count: 4096)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; d.append(buf, count: n) }
            return d }
            return (200, Data(#"{"change":"created"}"#.utf8)) }
        _ = try await c.save(MachineProfile(json: .object(["id": .string("x"), "name": .string("N")])))
        XCTAssertEqual(StubURLProtocol.seen, ["POST /api/v1/profile/save"])
        XCTAssertEqual(try JSONValue.parse(String(decoding: body ?? Data(), as: UTF8.self))["name"]?.stringValue, "N")
    }

    func testLoadStopsFirstAndRetriesOn409() async throws {
        let c = client()
        var loads = 0
        StubURLProtocol.handler = { r in
            if r.url!.path.contains("profile/load") { loads += 1; return loads == 1 ? (409, Data("busy".utf8)) : (200, Data("{}".utf8)) }
            return (200, Data("{}".utf8))
        }
        try await c.load(id: "p1", sleep: { _ in })
        XCTAssertEqual(StubURLProtocol.seen, ["GET /api/v1/action/stop", "GET /api/v1/profile/load/p1", "GET /api/v1/profile/load/p1"])
    }

    func testLoadGivesUpAfterOneRetry() async {
        let c = client()
        StubURLProtocol.handler = { r in r.url!.path.contains("profile/load") ? (409, Data()) : (200, Data("{}".utf8)) }
        do { try await c.load(id: "p1", sleep: { _ in }); XCTFail() } catch {
            XCTAssertEqual(error as? MachineClient.Failure, .badStatus(409, ""))
        }
    }

    func testImageURLAndSettings() async throws {
        let c = client()
        XCTAssertEqual(c.imageURL("/api/v1/profile/image/a.png")?.absoluteString, "http://192.168.1.5/api/v1/profile/image/a.png")
        XCTAssertNil(c.imageURL(""))
        StubURLProtocol.handler = { _ in (200, Data(#"{"enable_sounds":true,"auto_preheat":0}"#.utf8)) }
        let s = try await c.settings()
        XCTAssertEqual(s["enable_sounds"], .bool(true))
    }
}
