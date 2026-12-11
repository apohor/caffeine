import XCTest
@testable import CaffeineKit

final class EngineIOTests: XCTestCase {
    func testSocketURL() {
        XCTAssertEqual(EngineIO.socketURL(for: URL(string: "http://meticulous.local")!)?.absoluteString,
                       "ws://meticulous.local/socket.io/?EIO=4&transport=websocket")
        XCTAssertEqual(EngineIO.socketURL(for: URL(string: "https://10.0.0.5:8080/x")!)?.absoluteString,
                       "wss://10.0.0.5:8080/socket.io/?EIO=4&transport=websocket")
    }

    func testPackets() {
        XCTAssertEqual(EngineIO.parse(#"0{"sid":"a","pingInterval":25000,"pingTimeout":20000}"#), .open(pingInterval: 25))
        XCTAssertEqual(EngineIO.parse("2"), .ping)
        XCTAssertEqual(EngineIO.parse("40"), .connected)
        XCTAssertEqual(EngineIO.parse("41"), .disconnect)
        guard case let .event(name, payload) = EngineIO.parse(#"42["status",{"state":"brewing","extracting":true}]"#) else {
            return XCTFail("not an event")
        }
        XCTAssertEqual(name, "status")
        let status = try? JSONDecoder().decode(MachineStatus.self, from: payload ?? Data())
        XCTAssertEqual(status?.state, "brewing")
        XCTAssertEqual(status?.extracting, true)
        // An ack id and a namespace are skipped.
        if case let .event(name, _) = EngineIO.parse(#"42/machine,7["sensors",{}]"#) {
            XCTAssertEqual(name, "sensors")
        } else {
            XCTFail("namespaced event not parsed")
        }
        XCTAssertEqual(EngineIO.parse("42not json"), .other("2not json"))
    }

    func testLenientStatus() throws {
        let json = #"{"id":123,"state":"Brewing","extracting":true,"profile_time":"1500","sensors":{"p":"8.5","f":2.1,"w":12.3,"t":93,"g":null}}"#
        let s = try JSONDecoder().decode(MachineStatus.self, from: Data(json.utf8))
        XCTAssertEqual(s.id, "123")
        XCTAssertEqual(s.profileTime, 1500)
        XCTAssertEqual(s.sensors.p, 8.5)
        XCTAssertNil(s.sensors.g)
        XCTAssertFalse(s.isEnded)
        XCTAssertTrue(MachineStatus(state: "Idle").isEnded)
    }
}
