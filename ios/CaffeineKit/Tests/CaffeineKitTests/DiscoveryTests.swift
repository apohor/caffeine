import XCTest
@testable import CaffeineKit

final class DiscoveryTests: XCTestCase {
    func testMachineInfoParse() throws {
        let body = #"{"name": "MeticulousMediumCoffeeCanister", "hostname": "meticulousMediumCoffeeCanister-000123", "firmware": "0.2.24", "mainVoltage": 120.0, "serial": "000123", "color": "BLACK"}"#
        let info = try XCTUnwrap(MachineInfo.parse(Data(body.utf8)))
        XCTAssertEqual(info.name, "MeticulousMediumCoffeeCanister")
        XCTAssertEqual(info.hostname, "meticulousMediumCoffeeCanister-000123")
        XCTAssertEqual(info.serial, "000123")
        XCTAssertEqual(info.firmware, "0.2.24")
    }

    func testMachineInfoRejectsOtherDevices() {
        XCTAssertNil(MachineInfo.parse(Data("<html>printer</html>".utf8)))
        XCTAssertNil(MachineInfo.parse(Data(#"{"name":"router"}"#.utf8)), "no hostname and serial")
        XCTAssertNil(MachineInfo.parse(Data(#"{"hostname":"","serial":"1"}"#.utf8)))
        XCTAssertNil(MachineInfo.parse(Data(#"[1,2]"#.utf8)))
    }

    func testCandidateHostsSlash24() throws {
        let ip = try XCTUnwrap(IPv4("192.168.1.8"))
        let mask = try XCTUnwrap(IPv4("255.255.255.0"))
        let hosts = MachineDiscovery.candidateHosts(ip: ip, mask: mask)
        XCTAssertEqual(hosts.count, 253, "254 usable addresses minus this phone")
        XCTAssertEqual(hosts.first, "192.168.1.1")
        XCTAssertEqual(hosts.last, "192.168.1.254")
        XCTAssertFalse(hosts.contains("192.168.1.8"))
        XCTAssertFalse(hosts.contains("192.168.1.0"))
        XCTAssertFalse(hosts.contains("192.168.1.255"))
    }

    func testCandidateHostsLargeSubnetStaysNearby() throws {
        // A /16 would be 65k probes: scan only the /24 the phone is in.
        let hosts = MachineDiscovery.candidateHosts(ip: try XCTUnwrap(IPv4("10.20.30.40")), mask: try XCTUnwrap(IPv4("255.255.0.0")))
        XCTAssertEqual(hosts.count, 253)
        XCTAssertEqual(hosts.first, "10.20.30.1")
        XCTAssertFalse(hosts.contains("10.20.30.40"))
    }

    func testCandidateHostsSmallSubnet() throws {
        let hosts = MachineDiscovery.candidateHosts(ip: try XCTUnwrap(IPv4("172.16.0.5")), mask: try XCTUnwrap(IPv4("255.255.255.248")))
        XCTAssertEqual(hosts, ["172.16.0.1", "172.16.0.2", "172.16.0.3", "172.16.0.4", "172.16.0.6"])
    }

    func testCandidateHostsNoNetwork() throws {
        XCTAssertEqual(MachineDiscovery.candidateHosts(ip: try XCTUnwrap(IPv4("169.254.3.4")), mask: try XCTUnwrap(IPv4("255.255.0.0"))), [],
                       "link-local means no DHCP: nothing sensible to scan")
        XCTAssertEqual(MachineDiscovery.candidateHosts(ip: try XCTUnwrap(IPv4("192.168.1.8")), mask: try XCTUnwrap(IPv4("255.255.255.255"))), [])
    }

    func testFindReturnsEveryMachine() async {
        let hosts = (1...40).map { "192.168.1.\($0)" }
        let found = await MachineDiscovery.find(hosts: hosts, concurrency: 8) { host in
            switch host {
            case "192.168.1.33": return MachineInfo(name: "A", hostname: "a-1", serial: "1")
            case "192.168.1.7": return MachineInfo(name: "B", hostname: "b-2", serial: "2")
            default: return nil
            }
        }
        XCTAssertEqual(found.map(\.host), ["192.168.1.7", "192.168.1.33"], "sorted by address")
        XCTAssertEqual(found.map(\.info.serial), ["2", "1"])
    }

    func testFindRespectsConcurrency() async {
        let counter = Counter()
        _ = await MachineDiscovery.find(hosts: (1...50).map { "10.0.0.\($0)" }, concurrency: 5) { _ in
            await counter.enter()
            try? await Task.sleep(nanoseconds: 2_000_000)
            await counter.leave()
            return nil
        }
        let peak = await counter.peak
        XCTAssertLessThanOrEqual(peak, 5)
        XCTAssertGreaterThan(peak, 1)
    }

    func testPickPrefersRememberedSerial() {
        let a = DiscoveredMachine(host: "192.168.1.5", info: MachineInfo(name: "A", hostname: "a", serial: "1"))
        let b = DiscoveredMachine(host: "192.168.1.9", info: MachineInfo(name: "B", hostname: "b", serial: "2"))
        XCTAssertEqual(MachineDiscovery.pick([a, b], serial: "2"), b)
        XCTAssertEqual(MachineDiscovery.pick([a, b], serial: nil), a)
        XCTAssertEqual(MachineDiscovery.pick([a, b], serial: "9"), a, "remembered machine gone: take the first")
        XCTAssertNil(MachineDiscovery.pick([], serial: "1"))
    }

    func testProbeURL() {
        XCTAssertEqual(MachineDiscovery.probeURL(host: "192.168.1.178")?.absoluteString, "http://192.168.1.178/api/v1/machine")
    }
}

private actor Counter {
    private var now = 0
    private(set) var peak = 0
    func enter() { now += 1; peak = max(peak, now) }
    func leave() { now -= 1 }
}
