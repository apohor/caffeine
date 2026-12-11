import XCTest
@testable import CaffeineKit

final class ScaleTests: XCTestCase {
    private func hex(_ d: Data) -> String { d.map { String(format: "%02X", $0) }.joined() }

    func testDecentCommandsMatchTheProtocol() {
        XCTAssertEqual(hex(DecentScale.tare), "030F000000000C")
        XCTAssertEqual(hex(DecentScale.ledOn), "030A0101000009")
        XCTAssertEqual(hex(DecentScale.timerStart), "030B030000000B")
        XCTAssertEqual(hex(DecentScale.timerStop), "030B0000000008")
    }

    func testDecentWeight() {
        var b: [UInt8] = [0x03, 0xCE, 0x01, 0x2C, 0x00, 0x00]  // 300 → 30.0 g, stable
        b.append(b.reduce(0, ^))
        XCTAssertEqual(DecentScale.parse(Data(b)), .weight(ScaleReading(grams: 30, stable: true)))
        var neg: [UInt8] = [0x03, 0xCA, 0xFF, 0xF6, 0x00, 0x00]  // -10 → -1.0 g, changing
        neg.append(neg.reduce(0, ^))
        XCTAssertEqual(DecentScale.parse(Data(neg)), .weight(ScaleReading(grams: -1, stable: false)))
        var bad = b
        bad[6] ^= 0xFF
        XCTAssertNil(DecentScale.parse(Data(bad)))
    }

    func testBookooWeight() {
        var b = [UInt8](repeating: 0, count: 20)
        b[0] = 0x03; b[1] = 0x0B
        b[6] = 0x2B           // +
        b[8] = 0x07; b[9] = 0xD0  // 2000 → 20.00 g
        b[10] = 0x2B; b[12] = 0xB4  // 1.80 g/s
        b[13] = 87
        b[19] = b[0..<19].reduce(0, ^)
        XCTAssertEqual(Bookoo.parse(Data(b)), .weight(ScaleReading(grams: 20, flow: 1.8, battery: 87)))
        XCTAssertEqual(Bookoo.parse(Data([0x03, 0x0D, 0x01, 0x00])), .timer(running: true))
        XCTAssertEqual(hex(Bookoo.tare), "030A010000" + "08")
    }

    func testModelFromName() {
        XCTAssertEqual(ScaleModel.match(advertisedName: "Decent Scale"), .decent)
        XCTAssertEqual(ScaleModel.match(advertisedName: "BOOKOO_SC 1234"), .bookoo)
        XCTAssertNil(ScaleModel.match(advertisedName: "Acaia Lunar"))
    }
}
