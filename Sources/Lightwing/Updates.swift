import AppKit
import CryptoKit

struct UpdateVersion: Comparable {
    let parts: [Int]

    init?(_ text: String, system: Bool = false) {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (system ? (1...3).contains(fields.count) : fields.count == 3),
              fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        let values = fields.compactMap { Int($0) }
        guard values.count == fields.count else { return nil }
        parts = values + Array(repeating: 0, count: 3 - values.count)
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

struct Release: Decodable {
    struct Asset: Decodable {
        let name: String
        let digest: String?
    }
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    static func candidates(_ data: Data, after current: UpdateVersion) throws -> [Release] {
        try JSONDecoder().decode([Release].self, from: data).compactMap { release -> (UpdateVersion, Release)? in
            guard !release.draft, !release.prerelease, release.tag_name.hasPrefix("v"),
                  let version = UpdateVersion(String(release.tag_name.dropFirst())), version > current,
                  release.assets.contains(where: { $0.name == "Lightwing.zip" }) else { return nil }
            return (version, release)
        }.sorted { $0.0 > $1.0 }.map { $0.1 }
    }
}

enum UpdateError: String, LocalizedError {
    case network = "Could not download the update from GitHub."
    case integrity = "The update failed its checksum or signature check."
    case bundle = "The downloaded app does not match the release."
    case install = "Could not replace Lightwing. Check that you can write to the Applications folder."
    case unsigned = "Automatic updates require the signed Lightwing release."
    var errorDescription: String? { rawValue }
}

enum UpdateInstaller {
    static let repository = "yspreen/Lightwing"
    private static let requirement = #"identifier "local.lightwing.Lightwing" and certificate leaf = H"044b070bc18fd2c2b9bf75a1e23edf1b0979c6d6""#

    private static func run(_ command: String, _ arguments: [String], failure: UpdateError) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: command)
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw failure }
    }

    static func verify(_ app: URL, failure: UpdateError = .integrity) throws {
        try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", "--all-architectures",
                                     "-R=" + requirement, app.path], failure: failure)
    }

    private static func download(_ url: String, to file: URL, limit: Int) throws {
        try run("/usr/bin/curl", ["-q", "-fsSL", "--proto", "=https", "--connect-timeout", "15",
                                 "--max-time", "120", "--max-filesize", String(limit),
                                 "--output", file.path, url], failure: .network)
    }

    static func supportsHost(minimum: UpdateVersion, architectures: [NSNumber]) -> Bool {
        #if arch(arm64)
        let architecture = NSBundleExecutableArchitectureARM64
        #else
        let architecture = NSBundleExecutableArchitectureX86_64
        #endif
        return architectures.contains(NSNumber(value: architecture)) &&
            ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: minimum.parts[0],
                minorVersion: minimum.parts[1], patchVersion: minimum.parts[2]))
    }

    static func compatible(_ bundle: Bundle, tag: String) throws -> Bool {
        guard bundle.bundleIdentifier == "local.lightwing.Lightwing",
              let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              "v" + version == tag,
              let minimum = bundle.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String,
              let os = UpdateVersion(minimum, system: true),
              let executable = bundle.executableURL, executable.lastPathComponent == "Lightwing",
              FileManager.default.isExecutableFile(atPath: executable.path),
              let architectures = bundle.executableArchitectures else { throw UpdateError.bundle }
        return supportsHost(minimum: os, architectures: architectures)
    }

    // Keep the replacement on the installed volume so the swap is atomic.
    static func stage(in folder: URL, after current: UpdateVersion) throws -> URL? {
        let list = folder.appendingPathComponent("releases.json")
        try download("https://api.github.com/repos/\(repository)/releases?per_page=100", to: list, limit: 8_000_000)
        let releases = try Release.candidates(Data(contentsOf: list), after: current)
        for release in releases {
            let tag = release.tag_name
            let archive = folder.appendingPathComponent("Lightwing.zip")
            try download("https://github.com/\(repository)/releases/download/\(tag)/Lightwing.zip",
                         to: archive, limit: 64_000_000)
            let digest = SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe))
                .map { String(format: "%02x", $0) }.joined()
            guard release.assets.first(where: { $0.name == "Lightwing.zip" })?.digest == "sha256:" + digest
            else { throw UpdateError.integrity }

            let unpacked = folder.appendingPathComponent(tag)
            try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: false)
            try run("/usr/bin/tar", ["-xf", archive.path, "-C", unpacked.path], failure: .integrity)
            let app = unpacked.appendingPathComponent("Lightwing.app")
            guard app.resolvingSymlinksInPath().standardizedFileURL.path == unpacked.resolvingSymlinksInPath()
                .appendingPathComponent("Lightwing.app").standardizedFileURL.path else { throw UpdateError.bundle }
            try verify(app)
            guard let bundle = Bundle(url: app) else { throw UpdateError.bundle }
            if try compatible(bundle, tag: tag) { return app }
            try FileManager.default.removeItem(at: unpacked)
        }
        return nil
    }

    static func swap(_ app: URL, _ staged: URL) throws {
        guard renamex_np(app.path, staged.path, UInt32(RENAME_SWAP)) == 0 else { throw UpdateError.install }
    }

    // LaunchServices forbids a second instance. Wait for the outgoing PID,
    // then reopen by path. Keep the previous bundle until open succeeds.
    static func replace(_ app: URL, with staged: URL, folder: URL) throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", """
            while kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done
            if /usr/bin/open -gn "$2"; then
                /bin/rm -rf "$4"
            elif /bin/mv "$2" "$4/failed.app" && /bin/mv "$3" "$2"; then
                /usr/bin/open -gn "$2"
            fi
            """, "lightwing-relaunch", String(getpid()), app.path, staged.path, folder.path]
        helper.standardInput = FileHandle.nullDevice
        try swap(app, staged)
        do { try helper.run() }
        catch {
            try swap(app, staged)
            throw error
        }
    }
}

final class UpdateChecker {
    private static let lastCheck = "lastReleaseCheck"
    private static let day: TimeInterval = 86400
    private var timer: Timer?
    private(set) var checking = false
    private let report: (String) -> Void
    private let restart: () -> Void

    init(report: @escaping (String) -> Void, restart: @escaping () -> Void) {
        self.report = report
        self.restart = restart
    }

    static func delay(last: Date?, now: Date) -> TimeInterval {
        guard let last, last <= now else { return 0 }
        return max(0, day - now.timeIntervalSince(last))
    }

    func schedule() {
        guard Bundle.main.bundleIdentifier == "local.lightwing.Lightwing" else { return }
        timer?.invalidate()
        let delay = Self.delay(last: UserDefaults.standard.object(forKey: Self.lastCheck) as? Date, now: Date())
        let next = Timer(fire: Date(timeIntervalSinceNow: delay), interval: 0, repeats: false) { [weak self] _ in
            self?.check(manual: false)
        }
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    func check(manual: Bool) {
        guard !checking, let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let current = UpdateVersion(version) else { return }
        checking = true
        UserDefaults.standard.set(Date(), forKey: Self.lastCheck)
        schedule()
        let app = Bundle.main.bundleURL
        DispatchQueue.global(qos: .utility).async {
            do {
                try UpdateInstaller.verify(app, failure: .unsigned)
                let fm = FileManager.default
                let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                        appropriateFor: app, create: true)
                var handedOff = false
                defer { if !handedOff { try? fm.removeItem(at: folder) } }
                if let staged = try UpdateInstaller.stage(in: folder, after: current) {
                    // A user may have manually upgraded while the download was in flight.
                    let plist = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
                    let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
                    guard info?["CFBundleShortVersionString"] as? String == version else { throw UpdateError.install }
                    try DispatchQueue.main.sync {
                        try UpdateInstaller.replace(app, with: staged, folder: folder)
                        handedOff = true
                        self.restart()
                    }
                    return
                }
                self.finish("Lightwing \(version) is up to date.", manual: manual)
            } catch {
                NSLog("Lightwing update: %@", error.localizedDescription)
                self.finish(error.localizedDescription, manual: manual)
            }
        }
    }

    private func finish(_ message: String, manual: Bool) {
        DispatchQueue.main.async {
            self.checking = false
            if manual { self.report(message) }
        }
    }

    deinit { timer?.invalidate() }
}
