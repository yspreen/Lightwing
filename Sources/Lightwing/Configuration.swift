import AppKit

struct Configuration {
    let padding: Int
    let groups: [String: [String]]
    let titles: [String: String]

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/lightwing/config.json")

    static let stock = #"""
    {
      "hint": "Rename 'example' to 'config' and save to activate your shortcuts. You can change the letters and apps first. Use A.title to name group A, or leave it out to use the first app's name. For later edits, save and choose Reload Config from Lightwing's menu bar icon.",
      "example": {
        "groups": {
          "A.title": "Browser",
          "A": ["com.google.Chrome", "com.apple.Safari"],
          "B": ["com.t3tools.t3code"],
          "C": ["dev.zed.Zed", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"],
          "D": ["notion.id"],
          "E": ["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "com.tinyspeck.slackmacgap"],
          "F": ["com.DanPristupov.Fork"],
          "G": ["com.mitchellh.ghostty"],
          "Q": ["com.figma.Desktop"],
          "R": ["com.apple.Safari.WebApp.FC7A244C-1C78-4D1A-A28D-D4C8B18E89E7"],
          "V": ["com.spotify.client"],
          "W": ["com.apple.iCal"],
          "X": ["com.apple.dt.Xcode"]
        },
        "padding": 12
      }
    }

    """#

    struct Invalid: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    private static func document(_ url: URL) throws -> [String: Any] {
        guard let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        else { throw Invalid("Expected a JSON object.") }
        return root
    }

    static func read(from url: URL) throws -> Configuration? {
        let root = try document(url)
        if root.isEmpty || (root["config"] == nil && root["example"] != nil) { return nil }
        guard let settings = root["config"] as? [String: Any] else {
            throw Invalid("Put your groups and padding inside a config object.")
        }
        guard let raw = settings["groups"] as? [String: Any] else {
            throw Invalid("Expected an object under groups.")
        }
        let value = settings["padding"] ?? 12
        guard let padding = value as? Int, CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID(), padding >= 0
        else { throw Invalid("Padding must be a nonnegative whole number.") }
        var groups = [String: [String]]()
        var titles = [String: String]()
        for (key, value) in raw {
            if key.hasSuffix(".title") {
                let letter = String(key.dropLast(6))
                guard let title = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !title.isEmpty, raw[letter] != nil else {
                    throw Invalid("Give \(key) a name and a matching group.")
                }
                titles[letter] = title
            } else {
                guard Binding.codes[key] != nil else { throw Invalid("Use one uppercase letter A through Z for each group.") }
                guard let ids = value as? [String], !ids.isEmpty,
                      ids.allSatisfy({ !$0.isEmpty && $0.rangeOfCharacter(from: .whitespacesAndNewlines) == nil })
                else { throw Invalid("Group \(key) needs a list of app bundle IDs.") }
                groups[key] = ids
            }
        }
        return Configuration(padding: padding, groups: groups, titles: titles)
    }

    static func appName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        if let display = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
           !display.isEmpty { return display }
        let name = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    func bindings(resolve: (String) -> String = Configuration.appName) -> [Binding] {
        var names = [String: String]()
        return groups.keys.sorted().compactMap { letter -> Binding? in
            guard let code = Binding.codes[letter], let ids = groups[letter], let first = ids.first else { return nil }
            let name = titles[letter] ?? names[first] ?? resolve(first)
            if titles[letter] == nil { names[first] = name }
            return Binding(letter: letter, code: code, bundles: ids, name: name)
        } + [.pair]
    }

    // Patch only the padding on disk, preserving titles, hints and pending edits.
    static func savePadding(_ points: Int, to url: URL) throws {
        var root = try document(url)
        if var settings = root["config"] as? [String: Any] {
            settings["padding"] = points
            root["config"] = settings
        } else {
            throw Invalid("Activate your config before changing padding.")
        }
        var data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(10)
        try data.write(to: url.resolvingSymlinksInPath(), options: .atomic)
    }
}

// Only the initial setup polls. Once a valid config loads, edits require Reload Config.
final class ConfigFile {
    let url: URL
    private var timer: Timer?
    private(set) var waiting = true
    private let apply: (Configuration?) -> Void

    init(url: URL = Configuration.url, apply: @escaping (Configuration?) -> Void) {
        self.url = url
        self.apply = apply
    }

    func prepare() throws -> Bool {
        guard !FileManager.default.fileExists(atPath: url.path) else { return false }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Configuration.stock.utf8).write(to: url, options: .withoutOverwriting)
        return true
    }

    func reload() throws {
        defer {
            if waiting && timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    try? self?.reload()
                }
            }
        }
        let config = try Configuration.read(from: url)
        guard config != nil || !waiting else { return }
        waiting = config == nil
        timer?.invalidate()
        timer = nil
        apply(config)
    }

    deinit { timer?.invalidate() }
}
