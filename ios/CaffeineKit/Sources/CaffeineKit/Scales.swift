import Foundation

/// One weight reading from a Bluetooth scale.
public struct ScaleReading: Equatable, Sendable {
    public var grams: Double
    /// Whether the scale says the weight has settled (Decent Scale only).
    public var stable: Bool?
    /// The scale's own flow figure, g/s (Bookoo only).
    public var flow: Double?
    /// Battery percent, when the scale reports it.
    public var battery: Int?

    public init(grams: Double, stable: Bool? = nil, flow: Double? = nil, battery: Int? = nil) {
        self.grams = grams; self.stable = stable; self.flow = flow; self.battery = battery
    }
}

/// What a scale message says.
public enum ScaleEvent: Equatable, Sendable {
    case weight(ScaleReading)
    /// A button press on the scale (Decent: button number).
    case button(Int)
    /// The scale's own timer started or stopped (Bookoo auto-timer).
    case timer(running: Bool)
}

/// The scale models the app supports, with their Bluetooth identities and messages.
public enum ScaleModel: String, CaseIterable, Sendable {
    case decent
    case bookoo

    public var source: ShotSource { self == .decent ? .decentScale : .bookoo }

    /// Which model an advertised peripheral name belongs to.
    public static func match(advertisedName name: String?) -> ScaleModel? {
        guard let n = name?.trimmingCharacters(in: .whitespaces).lowercased(), !n.isEmpty else { return nil }
        if n.hasPrefix("decent scale") { return .decent }
        if n.hasPrefix("bookoo") { return .bookoo }
        return nil
    }

    // Bluetooth identities, as UUID strings (CoreBluetooth's CBUUID takes them as-is).
    public var serviceUUID: String { self == .decent ? "FFF0" : "0FFE" }
    public var notifyUUID: String { self == .decent ? "FFF4" : "FF11" }
    public var writeUUID: String { self == .decent ? "36F5" : "FF12" }

    public func parse(_ data: Data) -> ScaleEvent? {
        switch self {
        case .decent: return DecentScale.parse(data)
        case .bookoo: return Bookoo.parse(data)
        }
    }

    public var tare: Data { self == .decent ? DecentScale.tare : Bookoo.tare }
    /// Sent once after connecting, before readings arrive (Decent turns on its display; Bookoo needs nothing).
    public var hello: Data? { self == .decent ? DecentScale.ledOn : nil }
}

func xorChecksum(_ bytes: ArraySlice<UInt8>) -> UInt8 { bytes.reduce(0, ^) }

/// Decent Scale: 7-byte messages starting 0x03, the last byte an XOR of the first six. Written from the scale's published protocol notes.
public enum DecentScale {
    public static func parse(_ data: Data) -> ScaleEvent? {
        let b = [UInt8](data)
        guard b.count >= 7, b[0] == 0x03, xorChecksum(b[0..<6]) == b[6] else { return nil }
        switch b[1] {
        case 0xCA, 0xCE:
            let raw = Int16(bitPattern: UInt16(b[2]) << 8 | UInt16(b[3]))
            return .weight(ScaleReading(grams: Double(raw) / 10, stable: b[1] == 0xCE))
        case 0xAA:
            return .button(Int(b[2]))
        default:
            return nil
        }
    }

    static func command(_ body: [UInt8]) -> Data {
        var b = body
        b.append(xorChecksum(b[...]))
        return Data(b)
    }

    public static let tare = command([0x03, 0x0F, 0x00, 0x00, 0x00, 0x00])
    public static let ledOn = command([0x03, 0x0A, 0x01, 0x01, 0x00, 0x00])
    public static let ledOff = command([0x03, 0x0A, 0x00, 0x00, 0x00, 0x00])
    public static let timerStart = command([0x03, 0x0B, 0x03, 0x00, 0x00, 0x00])
    public static let timerStop = command([0x03, 0x0B, 0x00, 0x00, 0x00, 0x00])
    public static let timerReset = command([0x03, 0x0B, 0x02, 0x00, 0x00, 0x00])
}

/// Bookoo Themis scales: 20-byte weight messages (0x03 0x0B) with an XOR checksum in the last byte. Commands carry an XOR checksum, as Bookoo's open protocol and pybookoo compute it.
public enum Bookoo {
    public static func parse(_ data: Data) -> ScaleEvent? {
        let b = [UInt8](data)
        guard b.count >= 3, b[0] == 0x03 else { return nil }
        if b[1] == 0x0D {
            return .timer(running: b[2] == 1)
        }
        guard b[1] == 0x0B, b.count >= 20, xorChecksum(b[0..<(b.count - 1)]) == b[b.count - 1] else { return nil }
        // Byte offsets as the widely used pybookoo library (MIT) reads them: weight in bytes 8 and 9, flow in byte 12, both in 1/100.
        let weightSign: Double = b[6] == 0x2D ? -1 : 1
        let weight = Double(UInt16(b[8]) << 8 | UInt16(b[9])) / 100 * weightSign
        let flowSign: Double = b[10] == 0x2D ? -1 : 1
        let flow = Double(b[12]) / 100 * flowSign
        return .weight(ScaleReading(grams: weight, flow: flow, battery: Int(b[13])))
    }

    static func command(_ body: [UInt8]) -> Data {
        var b = body
        b.append(xorChecksum(b[...]))
        return Data(b)
    }

    public static let tare = command([0x03, 0x0A, 0x01, 0x00, 0x00])
    public static let timerStart = command([0x03, 0x0A, 0x04, 0x00, 0x00])
    public static let timerStop = command([0x03, 0x0A, 0x05, 0x00, 0x00])
    public static let timerReset = command([0x03, 0x0A, 0x06, 0x00, 0x00])
    public static let tareAndStart = command([0x03, 0x0A, 0x07, 0x00, 0x00])
}
