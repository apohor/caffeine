import Foundation
import Observation
import CaffeineKit

/// Looks for Meticulous machines on the phone's Wi-Fi (see `MachineDiscovery`). The first search also brings up iOS's Local Network
/// prompt; until the user answers it every probe fails, so an empty search is tried again a few times before giving up.
@MainActor
@Observable
final class MachineFinder {
    private(set) var isSearching = false
    private(set) var found: [DiscoveredMachine] = []
    /// Set when a search ends with nothing, to explain why.
    private(set) var message: String?
    private(set) var lastSearch: Date?

    @ObservationIgnored private let session = MachineDiscovery.makeSession()

    /// Searches and returns what it found. Concurrent calls share nothing: a second call while one runs returns [] at once.
    @discardableResult
    func search(attempts: Int = 3) async -> [DiscoveredMachine] {
        guard !isSearching else { return [] }
        isSearching = true
        message = nil
        defer { isSearching = false; lastSearch = Date() }
        guard let (ip, mask) = Self.wifiIPv4() else {
            found = []
            message = "Connect the phone to the same Wi-Fi as your machine."
            return []
        }
        let hosts = MachineDiscovery.candidateHosts(ip: ip, mask: mask)
        let session = session
        for attempt in 1...max(1, attempts) {
            let result = await MachineDiscovery.find(hosts: hosts) { host in
                await MachineDiscovery.probe(host: host, session: session)
            }
            if !result.isEmpty {
                found = result
                return result
            }
            if attempt < attempts { try? await Task.sleep(nanoseconds: 3_000_000_000) }
        }
        found = []
        message = "No Meticulous machine answered on this Wi-Fi. Check it's on, and that Caffeine may use the local network (Settings > Privacy & Security > Local Network)."
        return []
    }

    /// The Wi-Fi interface's IPv4 address and netmask (en0 on iPhone), or nil when not on Wi-Fi.
    nonisolated static func wifiIPv4() -> (IPv4, IPv4)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let p = cursor {
            let ifa = p.pointee
            cursor = ifa.ifa_next
            guard String(cString: ifa.ifa_name) == "en0",
                  (Int32(ifa.ifa_flags) & IFF_UP) != 0,
                  let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  let mask = ifa.ifa_netmask else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let nm = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            return (IPv4(ip), IPv4(nm))
        }
        return nil
    }
}
