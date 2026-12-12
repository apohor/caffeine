import Foundation

/// The coach's markdown analysis split into the sections the web app shows as cards. Same rules as the web's parseAnalysis.
public struct ParsedAnalysis: Equatable, Sendable {
    public struct Observation: Equatable, Sendable {
        public var label: String
        public var body: String
    }
    public struct RecipeChangeItem: Equatable, Sendable {
        /// The explanation, with the machine directive cut out.
        public var body: String
        /// Set when the model attached a directive the app can apply to a profile.
        public var change: ProfileChange?
    }

    public var tldr: String
    public var observations: [Observation]
    public var preparation: [String]
    public var recipe: [RecipeChangeItem]
    /// The older flat "Suggestions" list, only when Preparation and Recipe are both empty.
    public var suggestions: [String]
    /// False when no section was recognised; show the raw markdown then.
    public var ok: Bool

    public init(markdown: String) {
        var sections: [(name: String, body: [String])] = [("__tldr__", [])]
        for line in markdown.components(separatedBy: "\n") {
            if let name = Self.heading(line) {
                sections.append((name.lowercased(), []))
            } else {
                sections[sections.count - 1].body.append(line)
            }
        }
        tldr = sections[0].body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        func find(_ pattern: String) -> [String] {
            sections.dropFirst().first { $0.name.range(of: pattern, options: .regularExpression) != nil }?.body ?? []
        }
        observations = Self.bullets(find("numbers|observ|analys|what|data")).map(Self.observation)
        preparation = Self.bullets(find("prep|barista|technique|off.?machine"))
        recipe = Self.bullets(find("recipe|profile|variable|tweak")).map(Self.recipeChange)
        let flat = Self.bullets(find("^suggest|recommend|advic|fix|action|improve"))
        suggestions = preparation.isEmpty && recipe.isEmpty ? flat : []
        ok = !observations.isEmpty || !preparation.isEmpty || !recipe.isEmpty || !suggestions.isEmpty
    }

    private static func heading(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("##") else { return nil }
        let name = t.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// Splits a block into list items, joining wrapped lines onto the item before them.
    static func bullets(_ lines: [String]) -> [String] {
        var items: [String] = []
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if let r = line.range(of: #"^(?:[-*]|\d+[.)])\s+"#, options: .regularExpression) {
                items.append(String(line[r.upperBound...]))
            } else if !items.isEmpty {
                items[items.count - 1] += " " + line
            }
        }
        return items
    }

    /// Peels a leading **Label:** off an item.
    static func observation(_ text: String) -> Observation {
        guard let m = text.firstMatch(#"^\s*\*\*([^*]+?)\*\*\s*[:\-—–]?\s*(.*)$"#) else { return Observation(label: "", body: text) }
        let label = m[1].trimmingCharacters(in: CharacterSet(charactersIn: ": \t"))
        return Observation(label: label, body: m[2].trimmingCharacters(in: .whitespaces))
    }

    private static let fence = #"(?:`{1,3})?"#
    private static let name = #"(?:"([^"\n]+)"|'([^'\n]+)'|(\w+))"#

    /// Finds a directive in a recipe bullet: set variable, set exit trigger, or remove exit trigger.
    static func recipeChange(_ text: String) -> RecipeChangeItem {
        let remove = fence + #"\s*remove\s+exit[_\s]?trigger\s+(\w+)\s+from\s+stage\s+"# + name + #"\s*"# + fence
        if let m = text.firstMatch(remove, caseInsensitive: true) {
            let stage = [m[2], m[3], m[4]].first { !$0.isEmpty } ?? ""
            if !stage.isEmpty { return RecipeChangeItem(body: cleanup(text.cutting(m)), change: .removeExitTrigger(stage: stage, type: m[1])) }
        }
        let setTrigger = fence + #"\s*set\s+exit[_\s]?trigger\s+(\w+)\s*(?:=|\bto\b|:)\s*(-?\d+(?:\.\d+)?)\s+on\s+stage\s+"# + name + #"\s*"# + fence
        if let m = text.firstMatch(setTrigger, caseInsensitive: true), let v = Double(m[2]) {
            let stage = [m[3], m[4], m[5]].first { !$0.isEmpty } ?? ""
            if !stage.isEmpty { return RecipeChangeItem(body: cleanup(text.cutting(m)), change: .setExitTrigger(stage: stage, type: m[1], value: v)) }
        }
        let setVar = fence + #"\s*set\s+variable\s+([^\n`]+?)\s*(?:=|\bto\b|:)\s*(-?\d+(?:\.\d+)?)\s*"# + fence
        if let m = text.firstMatch(setVar, caseInsensitive: true), let v = Double(m[2]) {
            let key = m[1].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { return RecipeChangeItem(body: cleanup(text.cutting(m)), change: .setVariable(key: key, value: v)) }
        }
        return RecipeChangeItem(body: cleanup(text), change: nil)
    }

    private static func cleanup(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"`{3,}"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"``+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s*[—–-]+\s*$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"^\s*[—–-]+\s*"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A regex match: [0] whole match, [1...] groups ("" when a group did not take part).
struct RegexMatch {
    let range: Range<String.Index>
    let groups: [String]
    subscript(i: Int) -> String { i < groups.count ? groups[i] : "" }
}

extension String {
    func firstMatch(_ pattern: String, caseInsensitive: Bool = false) -> RegexMatch? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []),
              let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              let whole = Range(m.range, in: self) else { return nil }
        let groups = (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: self).map { String(self[$0]) } ?? "" }
        return RegexMatch(range: whole, groups: groups)
    }

    func cutting(_ m: RegexMatch) -> String {
        String(self[..<m.range.lowerBound]) + " " + String(self[m.range.upperBound...])
    }
}
