import AppKit
import XCTest
@testable import Lightwing

final class UpdateTests: XCTestCase {
    func testOncePerDayAcrossRestarts() {
        let now = Date()
        XCTAssertEqual(UpdateChecker.delay(last: nil, now: now), 0)
        XCTAssertEqual(UpdateChecker.delay(last: now, now: now), 86_400)
        XCTAssertEqual(UpdateChecker.delay(last: now.addingTimeInterval(-10), now: now), 86_390)
        XCTAssertEqual(UpdateChecker.delay(last: now.addingTimeInterval(-100_000), now: now), 0)
        XCTAssertEqual(UpdateChecker.delay(last: now.addingTimeInterval(60), now: now), 0)
    }

    func testOnlyNewerStableReleasesWithAppInNumericOrder() throws {
        let feed = Data("""
        [
          {"tag_name":"v0.3.2","draft":false,"prerelease":false,"assets":[{"name":"Lightwing.zip"}]},
          {"tag_name":"v9.0.0","draft":true,"prerelease":false,"assets":[{"name":"Lightwing.zip"}]},
          {"tag_name":"v8.0.0","draft":false,"prerelease":true,"assets":[{"name":"Lightwing.zip"}]},
          {"tag_name":"v7.0.0","draft":false,"prerelease":false,"assets":[{"name":"Source.zip"}]},
          {"tag_name":"v0.3.1","draft":false,"prerelease":false,"assets":[{"name":"Lightwing.zip"}]},
          {"tag_name":"v0.3.0","draft":false,"prerelease":false,"assets":[{"name":"Lightwing.zip"}]},
          {"tag_name":"v0.3.10","draft":false,"prerelease":false,"assets":[{"name":"Lightwing.zip"}]},
          {"tag_name":"v2.0.0-beta","draft":false,"prerelease":false,"assets":[{"name":"Lightwing.zip"}]}
        ]
        """.utf8)
        let current = try XCTUnwrap(UpdateVersion("0.3.1"))
        XCTAssertEqual(try Release.candidates(feed, after: current).map(\.tag_name), ["v0.3.10", "v0.3.2"])
        XCTAssertEqual(UpdateVersion("14.0", system: true), UpdateVersion("14.0.0"))
        for bad in ["v1.0.0", "1.0", "1.0.0.0", "1.0.-1", "1..0", "../1.0.0", "1.0.0/other"] {
            XCTAssertNil(UpdateVersion(bad))
        }
    }

    func testHostCompatibility() throws {
        let minimum = try XCTUnwrap(UpdateVersion("14", system: true))
        let future = try XCTUnwrap(UpdateVersion("999.0", system: true))
        let universal = [NSNumber(value: NSBundleExecutableArchitectureARM64),
                         NSNumber(value: NSBundleExecutableArchitectureX86_64)]
        XCTAssertTrue(UpdateInstaller.supportsHost(minimum: minimum, architectures: universal))
        XCTAssertFalse(UpdateInstaller.supportsHost(minimum: future, architectures: universal))
        XCTAssertFalse(UpdateInstaller.supportsHost(minimum: minimum, architectures: [0]))
    }

    func testSwapKeepsPreviousBundleAndMissingReplacementLeavesItIntact() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let app = folder.appendingPathComponent("Lightwing.app")
        let staged = folder.appendingPathComponent("next.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try Data().write(to: app.appendingPathComponent("original"))
        XCTAssertThrowsError(try UpdateInstaller.swap(app, staged))
        XCTAssertTrue(fm.fileExists(atPath: app.appendingPathComponent("original").path))
        try fm.createDirectory(at: staged, withIntermediateDirectories: true)
        try UpdateInstaller.swap(app, staged)
        XCTAssertTrue(fm.fileExists(atPath: staged.appendingPathComponent("original").path))
        XCTAssertFalse(fm.fileExists(atPath: app.appendingPathComponent("original").path))
    }
}
