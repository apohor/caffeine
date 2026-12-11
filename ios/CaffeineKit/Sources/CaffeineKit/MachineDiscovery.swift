import Foundation

/// What a Meticulous machine says about itself at `GET /api/v1/machine`.
public struct MachineInfo: Decodable, Equatable, Sendable {
    public var name: String
    /// The machine's own network name, e.g. "meticulousMediumCoffeeCanister-000123" (model and serial). It answers mDNS as
    /// `<hostname>.local`, but it is not "meticulous", and the machine advertises no Bonjour service, so the app finds it by asking.
    public var hostname: String
    public var serial: String
    public var firmware: String?

    public init(name: String, hostname: String, serial: String, firmware: String? = nil) {
        self.name = name; self.hostname = hostname; self.serial = serial; self.firmware = firmware
    }

    enum CodingKeys: String, CodingKey { case name, hostname, serial, firmware }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenientString(.name) ?? ""
        hostname = c.lenientString(.hostname) ?? ""
        serial = c.lenientString(.serial) ?? ""
        firmware = c.lenientString(.firmware)
    }

    /// The machine's answer, or nil for anything else on the network (a printer's page, a router's JSON).
    public static func parse(_ data: Data) -> MachineInfo? {
        guard let info = try? JSONDecoder().decode(MachineInfo.self, from: data),
              !info.hostname.isEmpty, !info.serial.isEmpty else { return nil }
        return info
    }
}

/// A machine found on the network: where it answered, and who it is.
public struct DiscoveredMachine: Equatable, Sendable, Identifiable {
    public var host: String
    public var info: MachineInfo
    public var id: String { info.serial + "@" + host }

    public init(host: String, info: MachineInfo) {
        self.host = host; self.info = info
    }
}

/// An IPv4 address as a number, host byte order.
public struct IPv4: Equatable, Comparable, Sendable, CustomStringConvertible {
    public var value: UInt32

    public init(_ value: UInt32) { self.value = value }

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var v: UInt32 = 0
        for p in parts {
            guard let n = UInt8(p) else { return nil }
            v = v << 8 | UInt32(n)
        }
        value = v
    }

    public var description: String {
        "\(value >> 24 & 255).\(value >> 16 & 255).\(value >> 8 & 255).\(value & 255)"
    }

    public static func < (a: IPv4, b: IPv4) -> Bool { a.value < b.value }
}

/// Finds Meticulous machines on the phone's Wi-Fi by asking every address in its subnet for `/api/v1/machine`. The usual name
/// "meticulous.local" doesn't exist on many networks (each machine is "<model>-<serial>.local"), and the machine advertises no Bonjour
/// service to browse, so asking is what works everywhere.
public enum MachineDiscovery {
    /// Addresses to ask: the phone's subnet without the network, broadcast and the phone's own address. A subnet larger than a /24 is
    /// narrowed to the /24 the phone is in, which is where home machines are. Link-local (no DHCP) gives nothing.
    public static func candidateHosts(ip: IPv4, mask: IPv4) -> [String] {
        if ip.value >> 16 == 0xA9FE { return [] } // 169.254/16
        var m = mask.value
        if m < 0xFFFF_FF00 { m = 0xFFFF_FF00 }
        let network = ip.value & m
        let broadcast = network | ~m
        guard broadcast > network + 1 else { return [] }
        var out: [String] = []
        var a = network + 1
        while a < broadcast {
            if a != ip.value { out.append(IPv4(a).description) }
            a += 1
        }
        return out
    }

    public static func probeURL(host: String) -> URL? {
        URL(string: "http://\(host)/api/v1/machine")
    }

    /// Asks every host, `concurrency` at a time, and returns every machine that answered, in address order.
    public static func find(hosts: [String], concurrency: Int = 32,
                            probe: @escaping @Sendable (String) async -> MachineInfo?) async -> [DiscoveredMachine] {
        var found: [DiscoveredMachine] = []
        await withTaskGroup(of: DiscoveredMachine?.self) { group in
            var next = hosts.makeIterator()
            for _ in 0..<max(1, concurrency) {
                guard let h = next.next() else { break }
                group.addTask { await probe(h).map { DiscoveredMachine(host: h, info: $0) } }
            }
            while let result = await group.next() {
                if let m = result { found.append(m) }
                if let h = next.next() {
                    group.addTask { await probe(h).map { DiscoveredMachine(host: h, info: $0) } }
                }
            }
        }
        return found.sorted { (IPv4($0.host) ?? IPv4(0)) < (IPv4($1.host) ?? IPv4(0)) }
    }

    /// The machine to use: the one with the remembered serial if it's there, else the first.
    public static func pick(_ machines: [DiscoveredMachine], serial: String?) -> DiscoveredMachine? {
        if let serial, let m = machines.first(where: { $0.info.serial == serial }) { return m }
        return machines.first
    }

    /// Asks one host, with a short timeout. Nil for no answer or an answer that isn't a Meticulous machine.
    public static func probe(host: String, session: URLSession) async -> MachineInfo? {
        guard let url = probeURL(host: host) else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return MachineInfo.parse(data)
    }

    /// A session for probing: short timeouts, no waiting for connectivity, no cache or cookies.
    public static func makeSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 1.5
        c.timeoutIntervalForResource = 3
        c.waitsForConnectivity = false
        c.httpMaximumConnectionsPerHost = 1
        return URLSession(configuration: c)
    }
}
