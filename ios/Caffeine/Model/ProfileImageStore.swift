import Foundation

/// Pictures the user picked for profiles. They stay on the phone: the machine takes no custom art.
enum ProfileImageStore {
    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ProfileImages", isDirectory: true)
    }

    private static func file(_ id: String) -> URL {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return directory.appendingPathComponent("\(safe).jpg")
    }

    static func load(_ id: String) -> Data? { try? Data(contentsOf: file(id)) }

    static func save(_ data: Data, for id: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(id), options: .atomic)
    }

    static func remove(_ id: String) { try? FileManager.default.removeItem(at: file(id)) }
}
