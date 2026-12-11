import Foundation

/// The hosted coach service's API (cmd/caffeine-coach). The app has no account: every request carries Apple-signed proof instead.
public enum CoachAPI {
    public struct Proof: Codable, Equatable, Sendable {
        /// AppTransaction.shared's JWS: who the free tier counts.
        public var appTransaction: String
        /// The current Pro subscription's signed transaction, when there is one.
        public var transaction: String?

        public init(appTransaction: String, transaction: String?) {
            self.appTransaction = appTransaction
            self.transaction = transaction
        }

        enum CodingKeys: String, CodingKey {
            case appTransaction = "app_transaction"
            case transaction
        }
    }

    public struct Bean: Codable, Equatable, Sendable {
        public var name = ""
        public var roaster = ""
        public var origin = ""
        public var process = ""
        public var roastLevel = ""
        /// yyyy-mm-dd, or empty.
        public var roastDate = ""
        public var notes = ""

        public init(name: String = "", roaster: String = "", origin: String = "", process: String = "", roastLevel: String = "",
                    roastDate: String = "", notes: String = "") {
            self.name = name; self.roaster = roaster; self.origin = origin; self.process = process
            self.roastLevel = roastLevel; self.roastDate = roastDate; self.notes = notes
        }

        enum CodingKeys: String, CodingKey {
            case name, roaster, origin, process, notes
            case roastLevel = "roast_level"
            case roastDate = "roast_date"
        }
    }

    public struct Shot: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var profileName: String
        public var source: ShotSource
        public var taste: Taste?
        public var doseGrams: Double
        public var grind: String
        public var rating: Int?
        public var note: String
        public var bean: Bean?
        /// The machine profile's JSON text, machine shots only.
        public var profile: String?
        public var samples: [ShotSample]

        public init(id: String, name: String, profileName: String = "", source: ShotSource, taste: Taste? = nil, doseGrams: Double = 0,
                    grind: String = "", rating: Int? = nil, note: String = "", bean: Bean? = nil, profile: String? = nil,
                    samples: [ShotSample]) {
            self.id = id; self.name = name; self.profileName = profileName; self.source = source; self.taste = taste
            self.doseGrams = doseGrams; self.grind = grind; self.rating = rating; self.note = note; self.bean = bean
            self.profile = profile; self.samples = samples
        }

        enum CodingKeys: String, CodingKey {
            case id, name, source, taste, grind, rating, note, bean, profile, samples
            case profileName = "profile_name"
            case doseGrams = "dose_g"
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(name, forKey: .name)
            try c.encode(profileName, forKey: .profileName)
            try c.encode(source, forKey: .source)
            try c.encodeIfPresent(taste, forKey: .taste)
            try c.encode(doseGrams, forKey: .doseGrams)
            try c.encode(grind, forKey: .grind)
            try c.encodeIfPresent(rating, forKey: .rating)
            try c.encode(note, forKey: .note)
            try c.encodeIfPresent(bean, forKey: .bean)
            // The service wants the profile as JSON, not a string holding JSON.
            if let p = profile, let data = p.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) != nil {
                try c.encode(RawJSON(data), forKey: .profile)
            }
            try c.encode(downsample(samples, limit: 1500), forKey: .samples)
        }
    }

    /// A recent shot with the same profile, so the coach can see the trend.
    public struct Sibling: Codable, Equatable, Sendable {
        public var name: String
        public var timeISO: String
        public var duration: Double
        public var peakPressure: Double
        public var peakFlow: Double
        public var finalWeight: Double
        public var firstDrip: Double?
        public var rating: Int?
        public var note: String?

        public init(name: String, timeISO: String, metrics: ShotMetrics, rating: Int?, note: String?) {
            self.name = name; self.timeISO = timeISO; duration = metrics.duration; peakPressure = metrics.peakPressure ?? 0
            peakFlow = metrics.peakFlow; finalWeight = metrics.finalWeight; firstDrip = metrics.firstDrip
            self.rating = rating; self.note = note
        }

        enum CodingKeys: String, CodingKey {
            case name
            case timeISO = "time_iso"
            case duration = "duration_s"
            case peakPressure = "peak_pressure_bar"
            case peakFlow = "peak_flow_mls"
            case finalWeight = "final_weight_g"
            case firstDrip = "first_drip_s"
            case rating = "user_rating"
            case note = "user_note"
        }
    }

    public struct QuotaState: Codable, Equatable, Sendable {
        public var pro: Bool
        public var freePerMonth: Int
        public var freeLeft: Int
        public var proLeftToday: Int?

        enum CodingKeys: String, CodingKey {
            case pro
            case freePerMonth = "free_per_month"
            case freeLeft = "free_left"
            case proLeftToday = "pro_left_today"
        }
    }

    public struct Rating: Codable, Equatable, Sendable {
        public var score: Int
        public var label: String?
    }

    public struct Analysis: Codable, Equatable, Sendable {
        public var model: String
        public var rating: Rating?
        /// Markdown.
        public var summary: String
    }

    public struct Suggestion: Codable, Equatable, Sendable {
        public var change: String
        public var rationale: String
        public var varKey: String?
        public var before: Double?
        public var after: Double?
        public var confidence: String

        enum CodingKeys: String, CodingKey {
            case change, rationale, before, after, confidence
            case varKey = "var_key"
        }
    }

    struct AnalyzeRequest: Encodable {
        var appTransaction: String
        var transaction: String?
        var shot: Shot
        init(proof: Proof, shot: Shot) {
            appTransaction = proof.appTransaction; transaction = proof.transaction; self.shot = shot
        }
        enum CodingKeys: String, CodingKey {
            case appTransaction = "app_transaction"
            case transaction, shot
        }
    }

    struct CoachRequest: Encodable {
        var appTransaction: String
        var transaction: String?
        var shot: Shot
        var siblings: [Sibling]
        init(proof: Proof, shot: Shot, siblings: [Sibling]) {
            appTransaction = proof.appTransaction; transaction = proof.transaction; self.shot = shot
            self.siblings = Array(siblings.prefix(5))
        }
        enum CodingKeys: String, CodingKey {
            case appTransaction = "app_transaction"
            case transaction, shot, siblings
        }
    }

    struct AnalyzeResponse: Decodable { var analysis: Analysis; var quota: QuotaState? }
    struct CoachResponse: Decodable { var suggestion: Suggestion; var quota: QuotaState? }
    struct ErrorResponse: Decodable { var error: String; var reason: String?; var quota: QuotaState? }

    public enum Failure: Error, Equatable {
        /// Apple's proof did not check out (a build signed for another app, or a jailbroken copy).
        case unverified
        /// "free_used", "pro_required" or "pro_daily_cap".
        case quota(reason: String, state: QuotaState?)
        /// The AI provider is busy; try again shortly.
        case busy
        case server(status: Int)
        case badResponse
    }
}

/// Encodes already-serialized JSON as itself.
struct RawJSON: Encodable {
    let data: Data
    init(_ data: Data) { self.data = data }
    func encode(to encoder: Encoder) throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: data)
        try value.encode(to: encoder)
    }
}

/// Any JSON value, so a profile can pass through Codable untouched.
public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

/// Calls the coach service.
public struct CoachClient: Sendable {
    public var baseURL: URL
    public var session: URLSession

    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    public func status(proof: CoachAPI.Proof) async throws -> CoachAPI.QuotaState {
        try await post("v1/status", body: proof)
    }

    public func analyze(_ shot: CoachAPI.Shot, proof: CoachAPI.Proof) async throws -> (CoachAPI.Analysis, CoachAPI.QuotaState?) {
        let r: CoachAPI.AnalyzeResponse = try await post("v1/analyze", body: CoachAPI.AnalyzeRequest(proof: proof, shot: shot))
        return (r.analysis, r.quota)
    }

    public func coach(_ shot: CoachAPI.Shot, siblings: [CoachAPI.Sibling], proof: CoachAPI.Proof) async throws -> (CoachAPI.Suggestion, CoachAPI.QuotaState?) {
        let r: CoachAPI.CoachResponse = try await post("v1/coach", body: CoachAPI.CoachRequest(proof: proof, shot: shot, siblings: siblings))
        return (r.suggestion, r.quota)
    }

    func post<B: Encodable, R: Decodable>(_ path: String, body: B) async throws -> R {
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 90
        req.httpBody = try JSONEncoder().encode(body)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw CoachAPI.Failure.badResponse }
        return try Self.decode(status: http.statusCode, data: data)
    }

    static func decode<R: Decodable>(status: Int, data: Data) throws -> R {
        switch status {
        case 200:
            do { return try JSONDecoder().decode(R.self, from: data) } catch { throw CoachAPI.Failure.badResponse }
        case 401:
            throw CoachAPI.Failure.unverified
        case 402:
            let e = try? JSONDecoder().decode(CoachAPI.ErrorResponse.self, from: data)
            throw CoachAPI.Failure.quota(reason: e?.reason ?? "pro_required", state: e?.quota)
        case 503:
            throw CoachAPI.Failure.busy
        default:
            throw CoachAPI.Failure.server(status: status)
        }
    }
}
