import Foundation
import Observation
import CaffeineKit

/// The live link to the Meticulous machine on the home network: its socket.io stream over a websocket. It reconnects by itself and hands
/// every finished shot to `onShot`.
@MainActor
@Observable
final class MachineConnection {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var status: MachineStatus?
    private(set) var liveSamples: [ShotSample] = []
    private(set) var lastEventAt: Date?

    /// Called with each finished shot.
    @ObservationIgnored var onShot: (@MainActor (RecordedShot) -> Void)?

    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var recorder = MeticulousRecorder()
    @ObservationIgnored private var baseURL: URL?
    private let session = URLSession(configuration: .default)

    var isBrewing: Bool { status?.extracting == true }

    func connect(to url: URL) {
        disconnect()
        baseURL = url
        loop = Task { [weak self] in
            var delay: UInt64 = 1
            while !Task.isCancelled {
                guard let self else { return }
                let ok = await self.runOnce(url)
                if Task.isCancelled { return }
                if ok { delay = 1 }
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                delay = min(delay * 2, 30)
            }
        }
    }

    func disconnect() {
        loop?.cancel()
        loop = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        state = .idle
        status = nil
        liveSamples = []
    }

    /// One websocket session. Returns whether it got as far as receiving events.
    private func runOnce(_ url: URL) async -> Bool {
        guard let wsURL = EngineIO.socketURL(for: url) else {
            state = .failed("That machine address isn't valid.")
            return false
        }
        state = .connecting
        let ws = session.webSocketTask(with: wsURL)
        task = ws
        ws.resume()
        var gotEvents = false
        do {
            while !Task.isCancelled {
                let message = try await ws.receive()
                guard case let .string(text) = message else { continue }
                switch EngineIO.parse(text) {
                case .open:
                    try await ws.send(.string(EngineIO.connectPacket))
                case .ping:
                    try await ws.send(.string(EngineIO.pongPacket))
                case .connected:
                    state = .connected
                    gotEvents = true
                case let .event(name, payload):
                    guard name == "status", let payload else { continue }
                    handleStatus(payload)
                case .disconnect:
                    throw URLError(.networkConnectionLost)
                case .other:
                    continue
                }
            }
        } catch {
            if !Task.isCancelled {
                state = .failed(Self.describe(error))
            }
        }
        ws.cancel(with: .goingAway, reason: nil)
        return gotEvents
    }

    private func handleStatus(_ payload: Data) {
        guard let s = try? JSONDecoder().decode(MachineStatus.self, from: payload) else { return }
        state = .connected
        status = s
        lastEventAt = Date()
        if let shot = recorder.ingest(s) {
            onShot?(shot)
        }
        liveSamples = recorder.liveSamples
    }

    private static func describe(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .cannotFindHost, .dnsLookupFailed:
                return "Couldn't find the machine. Check it's on and on the same Wi-Fi, or use Find my machine in Settings."
            case .notConnectedToInternet:
                return "The phone isn't on a network."
            case .timedOut, .cannotConnectToHost:
                return "The machine didn't answer."
            default:
                break
            }
        }
        return "Lost the connection to the machine."
    }
}
