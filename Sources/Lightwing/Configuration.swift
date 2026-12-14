import Foundation

struct Configuration: Codable {
    var padding: Int
    let groups: [String: [String]]

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/lightwing/config.json")
    static let loaded = Result { try read(from: url) }

    static func read(from url: URL) throws -> Configuration? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let config = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard config.padding >= 0, config.groups.allSatisfy({ key, ids in
            Binding.defaults.contains { $0.letter == key && key != "/" } &&
            !ids.isEmpty && ids.allSatisfy { !$0.isEmpty }
        }) else { throw CocoaError(.fileReadCorruptFile) }
        return config
    }

    func bindings() -> [Binding] {
        Binding.defaults.map { original in
            var binding = original
            if let ids = groups[binding.letter] { binding.bundles = ids }
            return binding
        }
    }

    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(10)
        try data.write(to: url.resolvingSymlinksInPath(), options: .atomic)
    }
}
