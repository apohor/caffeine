import XCTest
import SwiftData
import CaffeineKit
@testable import Caffeine

@MainActor
final class ShotRecordTests: XCTestCase {
    private func container() throws -> ModelContainer {
        try ModelContainer(for: ShotRecord.self, BeanBag.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    func testSamplesRoundTripAndCoachShot() throws {
        let c = try container()
        let samples = (0..<30).map { ShotSample(t: Double($0), w: Double($0), f: 1) }
        let bean = BeanBag(name: "Ethiopia", roaster: "Local", roastDate: Date(timeIntervalSince1970: 1_765_000_000), isActive: true)
        let shot = ShotRecord(startedAt: Date(), source: .bookoo, name: "Morning", samples: samples, doseGrams: 18, bean: bean)
        c.mainContext.insert(shot)
        shot.taste = .sour
        XCTAssertEqual(shot.samples.count, 30)
        XCTAssertEqual(shot.metrics.finalWeight, 29)
        let cs = shot.coachShot
        XCTAssertEqual(cs.source, .bookoo)
        XCTAssertEqual(cs.taste, .sour)
        XCTAssertEqual(cs.bean?.name, "Ethiopia")
        XCTAssertEqual(cs.bean?.roastDate.count, 10)
    }

    func testSaverSkipsAMachineShotAlreadySaved() throws {
        let c = try container()
        let saver = ShotSaver(context: c.mainContext, settings: AppSettings(defaults: UserDefaults(suiteName: "test-\(UUID())")!))
        let shot = RecordedShot(machineID: "m1", startedAt: Date(), profileName: "Classic", profileJSON: nil,
                                samples: (0..<25).map { ShotSample(t: Double($0), w: Double($0)) })
        XCTAssertNotNil(saver.save(machineShot: shot))
        XCTAssertNil(saver.save(machineShot: shot))
        XCTAssertEqual(try c.mainContext.fetchCount(FetchDescriptor<ShotRecord>()), 1)
    }

    func testMachineAddress() {
        let s = AppSettings(defaults: UserDefaults(suiteName: "test-\(UUID())")!)
        // A new install has no address: the app searches the Wi-Fi for the machine.
        XCTAssertNil(s.machineURL)
        XCTAssertTrue(s.mayDiscoverMachine)
        s.machineAddress = "192.168.1.20"
        XCTAssertEqual(s.machineURL?.absoluteString, "http://192.168.1.20")
        XCTAssertFalse(s.mayDiscoverMachine, "a typed address is the user's")
        s.machineAddress = "meticulous.local"
        XCTAssertTrue(s.mayDiscoverMachine, "the old default may be replaced by a search")
    }

    func testUseDiscoveredMachine() {
        let s = AppSettings(defaults: UserDefaults(suiteName: "test-\(UUID())")!)
        s.use(DiscoveredMachine(host: "192.168.1.178", info: MachineInfo(name: "Meticulous", hostname: "m-000123", serial: "000123")))
        XCTAssertEqual(s.machineURL?.absoluteString, "http://192.168.1.178")
        XCTAssertEqual(s.machineSerial, "000123")
        XCTAssertEqual(s.machineName, "Meticulous")
        XCTAssertTrue(s.mayDiscoverMachine, "a found address may be replaced when the machine moves")
    }
}
