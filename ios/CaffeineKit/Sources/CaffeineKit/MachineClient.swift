import Foundation

/// The Meticulous machine's HTTP API on the home network (`/api/v1/...`), the same calls the web server's proxy makes.
public struct MachineClient: Sendable {
    public var baseURL: URL
    public var session: URLSession

    public enum Failure: Error, Equatable {
        case badStatus(Int, String)
        case badResponse
    }

    public init(baseURL: URL, session: URLSession = MachineClient.makeSession()) {
        self.baseURL = baseURL
        self.session = session
    }

    public static func makeSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }

    public func profiles() async throws -> [ProfileSummary] {
        try await decode(try await send("GET", "profile/list"))
    }

    public func profile(id: String) async throws -> MachineProfile {
        MachineProfile(json: try await decode(try await send("GET", "profile/get/\(Self.escape(id))")))
    }

    /// Saves a profile (a new id makes a new profile).
    @discardableResult
    public func save(_ profile: MachineProfile) async throws -> JSONValue {
        try await decode(try await send("POST", "profile/save", body: Data(profile.json.jsonString().utf8)))
    }

    /// Makes `id` the loaded profile. A shot in progress has to be stopped first (see `load(id:stopFirst:)`).
    public func loadProfile(id: String) async throws {
        _ = try await send("GET", "profile/load/\(Self.escape(id))")
    }

    /// Loads a profile the way the web does: stop, wait a moment, load, and retry once if the machine says it is busy (409).
    public func load(id: String, stopFirst: Bool = true, sleep: @Sendable (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }) async throws {
        if stopFirst {
            _ = try? await send("GET", "action/stop")
            await sleep(300_000_000)
        }
        do {
            try await loadProfile(id: id)
        } catch Failure.badStatus(409, _) {
            await sleep(700_000_000)
            try await loadProfile(id: id)
        }
    }

    /// start, stop, purge, tare, home, preheat, continue, reset...
    public func action(_ name: String) async throws {
        _ = try await send("GET", "action/\(Self.escape(name))")
    }

    /// The raw history blob (every shot, every point); read it with MachineHistory.parse.
    public func historyData() async throws -> Data {
        try await send("GET", "history")
    }

    public func settings() async throws -> [String: JSONValue] {
        (try await decode(try await send("GET", "settings")) as JSONValue).objectValue ?? [:]
    }

    /// The machine takes single-key patches.
    @discardableResult
    public func updateSetting(_ key: String, to value: JSONValue) async throws -> [String: JSONValue] {
        let body = Data(JSONValue.object([key: value]).jsonString().utf8)
        return (try await decode(try await send("POST", "settings", body: body)) as JSONValue).objectValue ?? [:]
    }

    /// Where the machine serves a profile image (`/api/v1/profile/image/<hash>.png`), or nil.
    public func imageURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.lowercased().hasPrefix("http") { return URL(string: path) }
        return URL(string: path, relativeTo: baseURL)?.absoluteURL
    }

    func send(_ method: String, _ path: String, body: Data? = nil) async throws -> Data {
        // path is already percent-encoded where needed, so build the string directly
        // (appendingPathComponent would encode the "%" a second time).
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let target = URL(string: "\(base)/api/v1/\(path)") ?? baseURL.appendingPathComponent("api/v1/\(path)")
        var req = URLRequest(url: target)
        req.httpMethod = method
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw Failure.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure.badStatus(http.statusCode, String(decoding: data.prefix(300), as: UTF8.self))
        }
        return data
    }

    func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw Failure.badResponse }
    }

    static func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }
}
