import Foundation
import CoreBluetooth
import Observation
import CaffeineKit

/// Finds and talks to a Decent Scale or a Bookoo over Bluetooth, and records scale-only shots.
@MainActor
@Observable
final class ScaleManager: NSObject {
    enum State: Equatable {
        case off
        case unauthorized
        case idle
        case scanning
        case connecting(String)
        case connected(String)
    }

    struct Found: Identifiable, Equatable {
        let id: UUID
        let name: String
        let model: ScaleModel
    }

    private(set) var state: State = .idle
    private(set) var found: [Found] = []
    private(set) var reading: ScaleReading?
    private(set) var model: ScaleModel?
    private(set) var recorder = ScaleShotRecorder()

    /// Called with each finished scale shot.
    @ObservationIgnored var onShot: (@MainActor (ScaleModel, Date, [ShotSample]) -> Void)?
    /// The scale to reconnect to when Bluetooth comes on.
    @ObservationIgnored var preferredIdentifier: UUID?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var writeChar: CBCharacteristic?
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    var isBrewing: Bool {
        if case .brewing = recorder.phase { return true }
        return false
    }

    /// Starts Bluetooth (the permission prompt shows the first time).
    func activate() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        }
    }

    func scan() {
        activate()
        guard let central, central.state == .poweredOn else { return }
        found = []
        state = .scanning
        // By name, not service: not every scale puts its service in the advertisement.
        central.scanForPeripherals(withServices: nil, options: nil)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, self.state == .scanning else { return }
            self.central?.stopScan()
            self.state = .idle
        }
    }

    func connect(_ item: Found) {
        guard let central, let p = peripherals[item.id] else { return }
        central.stopScan()
        model = item.model
        peripheral = p
        p.delegate = self
        state = .connecting(item.name)
        central.connect(p, options: nil)
    }

    func disconnect() {
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        writeChar = nil
        reading = nil
        state = .idle
    }

    func tare() { send(model?.tare) }

    func startShot() { recorder.start() }

    func stopShot() {
        var startedAt = Date()
        if case let .brewing(at) = recorder.phase { startedAt = at }
        deliver(recorder.stop(), startedAt: startedAt)
    }

    private func send(_ data: Data?) {
        guard let data, let p = peripheral, let c = writeChar else { return }
        p.writeValue(data, for: c, type: c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
    }

    private func handle(_ data: Data) {
        guard let model, let event = model.parse(data) else { return }
        switch event {
        case let .weight(r):
            reading = r
            let now = Date()
            let startedAt: Date? = {
                if case let .brewing(at) = recorder.phase { return at }
                return nil
            }()
            if let outcome = recorder.ingest(grams: r.grams, at: now) {
                deliver(outcome, startedAt: startedAt ?? now)
            }
        case .button, .timer:
            break
        }
    }

    private func deliver(_ outcome: ScaleShotRecorder.Outcome, startedAt: Date) {
        if case let .finished(samples) = outcome, let model {
            onShot?(model, startedAt, samples)
        }
    }

}

extension ScaleManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let s = central.state
        MainActor.assumeIsolated {
            switch s {
            case .poweredOn:
                if state == .off || state == .unauthorized { state = .idle }
                if let id = preferredIdentifier, peripheral == nil,
                   let p = central.retrievePeripherals(withIdentifiers: [id]).first,
                   let m = ScaleModel.match(advertisedName: p.name) {
                    peripherals[id] = p
                    connect(Found(id: id, name: p.name ?? m.source.displayName, model: m))
                }
            case .unauthorized:
                state = .unauthorized
            default:
                state = .off
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let id = peripheral.identifier
        MainActor.assumeIsolated {
            guard let m = ScaleModel.match(advertisedName: name) else { return }
            peripherals[id] = peripheral
            if !found.contains(where: { $0.id == id }) {
                found.append(Found(id: id, name: name ?? m.source.displayName, model: m))
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard let model else { return }
            peripheral.discoverServices([CBUUID(string: model.serviceUUID)])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { state = .idle }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            writeChar = nil
            reading = nil
            state = .idle
            // Reconnect when the scale comes back, unless the user disconnected it.
            if self.peripheral?.identifier == peripheral.identifier, error != nil {
                central.connect(peripheral, options: nil)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let model, let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: model.serviceUUID) }) else { return }
            peripheral.discoverCharacteristics([CBUUID(string: model.notifyUUID), CBUUID(string: model.writeUUID)], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard let model else { return }
            for c in service.characteristics ?? [] {
                if c.uuid == CBUUID(string: model.notifyUUID) {
                    peripheral.setNotifyValue(true, for: c)
                } else if c.uuid == CBUUID(string: model.writeUUID) {
                    writeChar = c
                }
            }
            state = .connected(peripheral.name ?? model.source.displayName)
            preferredIdentifier = peripheral.identifier
            send(model.hello)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        MainActor.assumeIsolated { handle(data) }
    }
}
