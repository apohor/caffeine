import Foundation

/// The Meticulous machine speaks socket.io over Engine.IO v4. This is the small part of that protocol the app needs: the websocket
/// address, the packets it reads and the two it sends.
public enum EngineIO {
    /// The websocket address for a machine at `base` (http://meticulous.local, or an IP address).
    public static func socketURL(for base: URL) -> URL? {
        guard var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        c.scheme = (c.scheme?.lowercased() == "https") ? "wss" : "ws"
        c.path = "/socket.io/"
        c.queryItems = [URLQueryItem(name: "EIO", value: "4"), URLQueryItem(name: "transport", value: "websocket")]
        return c.url
    }

    /// Joins the default namespace; sent after the open packet.
    public static let connectPacket = "40"
    /// The answer to the server's ping.
    public static let pongPacket = "3"

    public enum Packet: Equatable {
        case open(pingInterval: Double?)
        case ping
        case connected
        case event(name: String, payload: Data?)
        case disconnect
        case other(String)
    }

    public static func parse(_ text: String) -> Packet {
        guard let kind = text.first else { return .other(text) }
        switch kind {
        case "0":
            var interval: Double?
            if let data = text.dropFirst().data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let ms = obj["pingInterval"] as? Double {
                interval = ms / 1000
            }
            return .open(pingInterval: interval)
        case "1":
            return .disconnect
        case "2":
            return .ping
        case "4":
            return parseSocketIO(text.dropFirst())
        default:
            return .other(text)
        }
    }

    private static func parseSocketIO(_ body: Substring) -> Packet {
        guard let kind = body.first else { return .other(String(body)) }
        switch kind {
        case "0": return .connected
        case "1": return .disconnect
        case "2":
            // 2[optional ack id digits]["name", payload]
            var rest = body.dropFirst()
            if rest.first == "/" { // a namespace, ends at the comma
                guard let comma = rest.firstIndex(of: ",") else { return .other(String(body)) }
                rest = rest[rest.index(after: comma)...]
            }
            while let c = rest.first, c.isNumber { rest = rest.dropFirst() }
            guard let data = rest.data(using: .utf8),
                  let arr = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [Any],
                  let name = arr.first as? String else { return .other(String(body)) }
            var payload: Data?
            if arr.count > 1 {
                payload = try? JSONSerialization.data(withJSONObject: arr[1], options: [.fragmentsAllowed])
            }
            return .event(name: name, payload: payload)
        default:
            return .other(String(body))
        }
    }
}
