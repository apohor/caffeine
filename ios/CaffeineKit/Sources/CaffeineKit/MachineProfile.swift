import Foundation

extension JSONValue {
    public var objectValue: [String: JSONValue]? { if case let .object(o) = self { return o } else { return nil } }
    public var arrayValue: [JSONValue]? { if case let .array(a) = self { return a } else { return nil } }
    public var stringValue: String? { if case let .string(s) = self { return s } else { return nil } }
    public var numberValue: Double? { if case let .number(n) = self { return n } else { return nil } }

    public subscript(key: String) -> JSONValue? { objectValue?[key] }

    /// The value as JSON text.
    public func jsonString(pretty: Bool = false) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return (try? String(data: enc.encode(self), encoding: .utf8)) ?? "null"
    }

    public static func parse(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// One step into a JSON tree: an object key or an array index.
    public enum Step: Equatable, Sendable {
        case key(String)
        case index(Int)
    }

    /// A copy with `value` written at `path`. Missing objects and arrays on the way are created, as the web editor does.
    public func setting(_ path: [Step], to value: JSONValue) -> JSONValue {
        guard let first = path.first else { return value }
        let rest = Array(path.dropFirst())
        switch first {
        case let .key(k):
            var o = objectValue ?? [:]
            o[k] = (o[k] ?? Self.container(for: rest.first)).setting(rest, to: value)
            return .object(o)
        case let .index(i):
            var a = arrayValue ?? []
            guard i >= 0 else { return self }
            while a.count <= i { a.append(.null) }
            a[i] = (a[i] == .null ? Self.container(for: rest.first) : a[i]).setting(rest, to: value)
            return .array(a)
        }
    }

    private static func container(for next: Step?) -> JSONValue {
        switch next {
        case .index?: return .array([])
        case .key?: return .object([:])
        case nil: return .null
        }
    }
}

/// A profile as the machine lists it.
public struct ProfileSummary: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var author: String?
    public var temperature: Double?
    public var finalWeight: Double?
    /// The machine's own art, e.g. "/api/v1/profile/image/<hash>.png".
    public var image: String?

    enum CodingKeys: String, CodingKey {
        case id, name, author, temperature, display
        case finalWeight = "final_weight"
    }

    struct Display: Decodable { var image: String? }

    public init(id: String, name: String, author: String? = nil, temperature: Double? = nil, finalWeight: Double? = nil, image: String? = nil) {
        self.id = id; self.name = name; self.author = author; self.temperature = temperature; self.finalWeight = finalWeight
        self.image = image
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        author = try? c.decode(String.self, forKey: .author)
        temperature = c.lenientDouble(.temperature)
        finalWeight = c.lenientDouble(.finalWeight)
        image = (try? c.decode(Display.self, forKey: .display))?.image
    }
}

/// One thing a coach or analysis can change on a profile. The same three the web app applies.
public enum ProfileChange: Equatable, Sendable {
    case setVariable(key: String, value: Double)
    case removeExitTrigger(stage: String, type: String)
    case setExitTrigger(stage: String, type: String, value: Double)

    /// The button text.
    public var title: String {
        switch self {
        case let .setVariable(k, v): return "Apply: \(k) = \(Self.format(v))"
        case let .removeExitTrigger(s, t): return "Apply: remove \(t) trigger from \"\(s)\""
        case let .setExitTrigger(s, t, v): return "Apply: \(t) trigger = \(Self.format(v)) on \"\(s)\""
        }
    }

    static func format(_ v: Double) -> String {
        v == v.rounded() && abs(v) < 1e9 ? String(Int(v)) : String(v)
    }
}

public enum ProfileError: Error, Equatable {
    case notAnObject
    case missingName
    case notFound(String)
}

/// A machine profile. The shape is nested and changes with firmware, so it stays loose JSON and only the parts the app edits are typed.
public struct MachineProfile: Equatable, Sendable {
    public var json: JSONValue

    public init(json: JSONValue) { self.json = json }

    public var id: String { json["id"]?.stringValue ?? "" }
    public var name: String { json["name"]?.stringValue ?? "" }
    public var temperature: Double? { json["temperature"]?.numberValue }
    public var finalWeight: Double? { json["final_weight"]?.numberValue }
    public var image: String? { json["display"]?["image"]?.stringValue }
    public var variables: [JSONValue] { json["variables"]?.arrayValue ?? [] }
    public var stages: [JSONValue] { json["stages"]?.arrayValue ?? [] }

    public func setting(_ path: [JSONValue.Step], to value: JSONValue) -> MachineProfile {
        MachineProfile(json: json.setting(path, to: value))
    }

    public func renamed(_ name: String) -> MachineProfile { setting([.key("name")], to: .string(name)) }

    /// A profile read from pasted or imported text. Accepts the profile itself or `{profile: ...}` / `{data: ...}`, and always gives it a
    /// new id so importing the same file twice never overwrites the first.
    public static func imported(from text: String, newID: String = UUID().uuidString.lowercased()) throws -> MachineProfile {
        let parsed = try JSONValue.parse(text)
        guard var obj = parsed.objectValue else { throw ProfileError.notAnObject }
        if let inner = obj["profile"]?.objectValue {
            obj = inner
        } else if let inner = obj["data"]?.objectValue, inner["name"] != nil {
            obj = inner
        }
        guard let name = obj["name"]?.stringValue, !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw ProfileError.missingName }
        obj["id"] = .string(newID)
        return MachineProfile(json: .object(obj))
    }

    /// The profile with one change applied. Stage and trigger names match without regard to case, so the model needn't copy the exact
    /// capitalisation. Removing a trigger that is already gone is not an error.
    public func applying(_ change: ProfileChange) throws -> MachineProfile {
        switch change {
        case let .setVariable(key, value):
            guard let i = variables.firstIndex(where: { $0["key"]?.stringValue == key }) else {
                throw ProfileError.notFound("variable \"\(key)\"")
            }
            return setting([.key("variables"), .index(i), .key("value")], to: .number(value))
        case let .removeExitTrigger(stage, type):
            let si = try stageIndex(stage)
            let kept = (stages[si]["exit_triggers"]?.arrayValue ?? []).filter { !Self.same($0["type"]?.stringValue, type) }
            return setting([.key("stages"), .index(si), .key("exit_triggers")], to: .array(kept))
        case let .setExitTrigger(stage, type, value):
            let si = try stageIndex(stage)
            var triggers = stages[si]["exit_triggers"]?.arrayValue ?? []
            if let ti = triggers.firstIndex(where: { Self.same($0["type"]?.stringValue, type) }) {
                var o = triggers[ti].objectValue ?? [:]
                o["value"] = .number(value)
                triggers[ti] = .object(o)
            } else {
                triggers.append(.object(["type": .string(type), "value": .number(value)]))
            }
            return setting([.key("stages"), .index(si), .key("exit_triggers")], to: .array(triggers))
        }
    }

    private func stageIndex(_ name: String) throws -> Int {
        if let i = stages.firstIndex(where: { Self.same($0["name"]?.stringValue, name) }) { return i }
        let have = stages.compactMap { $0["name"]?.stringValue }.map { "\"\($0)\"" }.joined(separator: ", ")
        throw ProfileError.notFound("stage \"\(name)\"; available: \(have.isEmpty ? "(none)" : have)")
    }

    private static func same(_ a: String?, _ b: String) -> Bool {
        (a ?? "").trimmingCharacters(in: .whitespaces).lowercased() == b.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// The number fields of a stage the editor shows: dynamics values, exit triggers and limits, with the path to write each one.
    public struct Field: Equatable, Sendable {
        public var label: String
        public var path: [JSONValue.Step]
        public var value: Double
    }

    public func fields(ofStage i: Int) -> [Field] {
        guard stages.indices.contains(i) else { return [] }
        let s = stages[i]
        let base: [JSONValue.Step] = [.key("stages"), .index(i)]
        var out: [Field] = []
        if let d = s["dynamics"]?.objectValue {
            for (k, v) in d.sorted(by: { $0.key < $1.key }) {
                if let n = v.numberValue { out.append(Field(label: "dynamics.\(k)", path: base + [.key("dynamics"), .key(k)], value: n)) }
            }
        }
        for (j, t) in (s["exit_triggers"]?.arrayValue ?? []).enumerated() {
            if let n = t["value"]?.numberValue {
                out.append(Field(label: "exit · \(t["type"]?.stringValue ?? "?")", path: base + [.key("exit_triggers"), .index(j), .key("value")], value: n))
            }
        }
        for (j, l) in (s["limits"]?.arrayValue ?? []).enumerated() {
            if let n = l["value"]?.numberValue {
                out.append(Field(label: "limit · \(l["type"]?.stringValue ?? "?")", path: base + [.key("limits"), .index(j), .key("value")], value: n))
            }
        }
        return out
    }
}
