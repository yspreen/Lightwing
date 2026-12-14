import XCTest
@testable import Lightwing

final class LightwingTests: XCTestCase {
    let chrome = WindowID(pid: 1, number: 10)
    let otherChrome = WindowID(pid: 1, number: 11)
    let spotify = WindowID(pid: 2, number: 12)
    let safari = WindowID(pid: 3, number: 13)
    let agent = WindowID(pid: 3, number: 14)
    let area = CGRect(x: 0, y: 0, width: 1440, height: 900)
    func member(_ id: WindowID) -> Member { Member(id: id, original: area) }
    func row(_ id: WindowID) -> StackEntry { StackEntry(id: id, frame: area) }

    func testPaddedDesktopAndZeroPadding() throws {
        let d = Display(bounds: area, usable: area)
        XCTAssertEqual(d.solo(12), CGRect(x: 12, y: 12, width: 1416, height: 876))
        let (l, r) = try XCTUnwrap(d.split(12))
        XCTAssertEqual(l, CGRect(x: 12, y: 12, width: 702, height: 876))
        XCTAssertEqual(r, CGRect(x: 726, y: 12, width: 702, height: 876))
        XCTAssertEqual(d.solo(0), area)
        XCTAssertEqual(d.split(0)?.1.width, 720)
        XCTAssertNil(d.split(481))
        XCTAssertNil(d.solo(-1))
    }

    func testUnevenDisplayWithDockAndMinimumWidths() throws {
        let usable = CGRect(x: -1441, y: 28, width: 1441, height: 824)
        let d = Display(bounds: usable, usable: usable)
        let (l, r) = try XCTUnwrap(d.split(12))
        XCTAssertEqual(r.width, l.width + 1)
        XCTAssertEqual(l.minY, 40)
        XCTAssertEqual(r.maxX, -12)
        XCTAssertEqual(d.split(12, minLeft: 800)?.1.width, 605)
        XCTAssertEqual(d.split(12, minRight: 805)?.0.width, 600)
        XCTAssertNil(d.split(12, minLeft: 800, minRight: 606))
        XCTAssertEqual(d.clamped(area), CGRect(x: -1440, y: 28, width: 1440, height: 824))
    }

    func testDisplaysAndCoordinateConversion() {
        let left = Display(bounds: area, usable: area)
        let right = Display(bounds: area.offsetBy(dx: 1440, dy: 0), usable: area.offsetBy(dx: 1440, dy: 0))
        XCTAssertEqual(Display.containing(area.offsetBy(dx: 740, dy: 0), in: [left, right])?.bounds, right.bounds)
        XCTAssertNil(Display.containing(area.offsetBy(dx: 3000, dy: 0), in: [left, right]))
        let rect = CGRect(x: -12, y: -125, width: 601, height: 780)
        XCTAssertEqual(rect.flipped(screenHeight: 960).flipped(screenHeight: 960), rect)
    }

    func testExactWindowMembershipAndIndependentPairs() {
        var pairs = Pairs()
        XCTAssertFalse(pairs.add(member(chrome), member(chrome)))
        XCTAssertTrue(pairs.add(member(chrome), member(spotify)))
        XCTAssertNil(pairs[otherChrome])
        XCTAssertNil(pairs[safari])
        XCTAssertFalse(pairs.add(member(spotify), member(safari)))
        XCTAssertTrue(pairs.add(member(safari), member(otherChrome)))
        XCTAssertEqual(pairs[spotify]?.left.id, chrome)
        XCTAssertEqual(pairs[chrome]?.right.id, spotify)
        XCTAssertEqual(pairs.remove(spotify)?.id, chrome)
        XCTAssertNil(pairs[chrome])
        XCTAssertNil(pairs[spotify])
        XCTAssertEqual(pairs[otherChrome]?.partner(of: otherChrome).id, safari)
        XCTAssertEqual(pairs.remove(safari)?.id, otherChrome)
        XCTAssertNil(pairs[otherChrome])
    }

    func testFrontOrderHistoryMinimizedAndAgentExclusion() {
        var history = History()
        let front = [agent, safari, otherChrome]
        let all = [chrome, otherChrome, safari, agent]
        func result() -> [WindowID] { history.sorted(all, front: front, excluding: [agent]) }
        XCTAssertEqual(result(), [safari, otherChrome, chrome])
        history.record(chrome)
        XCTAssertEqual(result().first, chrome)
        history.record(otherChrome)
        history.record(agent)
        XCTAssertEqual(result(), [otherChrome, chrome, safari])
        history.forget(otherChrome)
        XCTAssertEqual(result().first, chrome)
        XCTAssertTrue(history.sorted([agent], front: front, excluding: [agent]).isEmpty)
    }

    func testRegistrationSnapshotAndCreationRace() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("agent-windows")
        XCTAssertFalse(AgentSnapshot(file: file).creating)
        let fd = open(dir.appendingPathComponent("lightwing.lock").path, O_RDWR | O_CREAT, 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX), 0)
        let busy = AgentSnapshot(file: file)
        XCTAssertTrue(busy.excludes(safari, bundle: Binding.safari))
        XCTAssertFalse(busy.excludes(chrome, bundle: "com.google.Chrome"))
        try "3 14\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(flock(fd, LOCK_UN), 0)
        let after = AgentSnapshot(file: file)
        XCTAssertTrue(after.excludes(agent, bundle: Binding.safari))
        XCTAssertFalse(after.excludes(safari, bundle: Binding.safari))
        XCTAssertFalse(after.excludes(agent, bundle: "com.other"))
        try "".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertFalse(AgentSnapshot(file: file).excludes(agent, bundle: Binding.safari))
        try "3 broken\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(AgentSnapshot(file: file).creating)
    }

    func testAgentOrderPreservesPersonalOverlap() {
        let stack = [row(chrome), row(agent), row(safari), row(spotify)]
        XCTAssertEqual(AgentStack.repairPlan(stack, agents: [agent]), [spotify, safari, chrome])
        let ordered = [row(chrome), row(safari), row(spotify), row(agent)]
        XCTAssertEqual(AgentStack.repairPlan(ordered, agents: [agent]), [])
        let isolated = StackEntry(id: agent, frame: area.offsetBy(dx: 1500, dy: 0))
        XCTAssertEqual(AgentStack.repairPlan([isolated, row(safari)], agents: [agent]), [])
    }

    func testNonContiguousOrderingRefusedBeforeAnyRaise() {
        let isolated = StackEntry(id: chrome, frame: area.offsetBy(dx: 1500, dy: 0))
        let stack = [isolated, row(agent), row(safari)]
        XCTAssertFalse(AgentStack.safePrefix([safari], stack: stack, agents: [agent]))
        XCTAssertTrue(AgentStack.safePrefix([safari, chrome], stack: stack, agents: [agent]))
    }

    func testBindingsAreUniqueAndDoNotInterceptTab() {
        XCTAssertEqual(Binding.all.map(\.letter).joined(), "ABCDEFGQRVWX/")
        XCTAssertEqual(Set(Binding.all.map(\.code)).count, Binding.all.count)
        XCTAssertFalse(Binding.all.contains { $0.code == 48 })
    }
}

extension LightwingTests {
    func testNativeEntryFromEitherSideAndNoRaiseLoop() {
        var pairs = Pairs()
        pairs.add(member(chrome), member(spotify))
        var activation = PairActivation()
        XCTAssertEqual(activation.enter(chrome, in: pairs), spotify)
        XCTAssertNil(activation.enter(chrome, in: pairs))
        XCTAssertNil(activation.enter(spotify, in: pairs))
        XCTAssertNil(activation.enter(chrome, in: pairs))
        XCTAssertNil(activation.enter(otherChrome, in: pairs))
        XCTAssertEqual(activation.enter(spotify, in: pairs), chrome)
        pairs.remove(spotify)
        XCTAssertNil(activation.enter(chrome, in: pairs))
    }

    func testSameAppAndIndependentPairs() {
        var pairs = Pairs()
        pairs.add(member(chrome), member(otherChrome))
        pairs.add(member(spotify), member(safari))
        var activation = PairActivation()
        XCTAssertEqual(activation.enter(otherChrome, in: pairs), chrome)
        XCTAssertNil(activation.enter(chrome, in: pairs))
        XCTAssertEqual(activation.enter(safari, in: pairs), spotify)
        XCTAssertEqual(activation.enter(chrome, in: pairs), otherChrome)
    }

    func testOnlyCoveredPartnerOnCurrentDisplayNeedsRaise() {
        let display = Display(bounds: area, usable: area)
        let second = area.offsetBy(dx: area.width, dy: 0)
        let primary = StackEntry(id: chrome, frame: CGRect(x: 0, y: 0, width: 720, height: 900))
        let partner = StackEntry(id: spotify, frame: primary.frame.offsetBy(dx: 720, dy: 0))
        func needed(_ stack: [StackEntry]) -> Bool {
            PairActivation.coveredPartner(spotify, of: chrome, stack: stack,
                displays: [display, Display(bounds: second, usable: second)])
        }
        XCTAssertTrue(needed([primary, row(safari), partner]))
        XCTAssertFalse(needed([primary, partner, row(safari)]))
        XCTAssertFalse(needed([primary, StackEntry(id: safari, frame: primary.frame), partner]))
        XCTAssertFalse(needed([primary, row(safari)]))
        XCTAssertFalse(needed([row(safari), partner, primary]))
        XCTAssertFalse(needed([primary, StackEntry(id: safari, frame: second),
                               StackEntry(id: spotify, frame: second)]))
    }
}

extension LightwingTests {
    func testLeavingForAnAppWithoutWindowsAllowsReentry() {
        var pairs = Pairs()
        pairs.add(member(chrome), member(spotify))
        var activation = PairActivation()
        XCTAssertEqual(activation.enter(spotify, in: pairs), chrome)
        activation.appChanged(to: chrome.pid, in: pairs)
        XCTAssertNil(activation.enter(chrome, in: pairs))
        activation.appChanged(to: 999, in: pairs)
        XCTAssertEqual(activation.enter(spotify, in: pairs), chrome)
    }

    func testStaleFocusAndRejectedRaisesDoNotPullFocusBack() {
        func sequence(focused: Bool, remains: Bool, accepted: Bool) -> [WindowID] {
            var current = focused
            var raised: [WindowID] = []
            PairActivation.reveal(stillSelected: { current }, raisePartner: {
                raised.append(spotify)
                current = remains
                return accepted
            }, raiseSelected: { raised.append(chrome) })
            return raised
        }
        XCTAssertEqual(sequence(focused: false, remains: true, accepted: true), [])
        XCTAssertEqual(sequence(focused: true, remains: false, accepted: true), [spotify])
        XCTAssertEqual(sequence(focused: true, remains: true, accepted: false), [spotify])
        XCTAssertEqual(sequence(focused: true, remains: true, accepted: true), [spotify, chrome])
    }
}

extension LightwingTests {
    func testConfigGroupsAndPadding() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(try Configuration.read(from: file))
        try Configuration(padding: 0, groups: ["B": ["test.id"]]).save(to: file)
        let loaded = try XCTUnwrap(Configuration.read(from: file))
        XCTAssertEqual(loaded.padding, 0)
        XCTAssertEqual(loaded.bindings().first { $0.letter == "B" }?.bundles, ["test.id"])
        XCTAssertEqual(loaded.bindings().first { $0.letter == "A" }?.bundles, ["com.google.Chrome", Binding.safari])
        try Configuration(padding: 12, groups: ["C": []]).save(to: file)
        XCTAssertThrowsError(try Configuration.read(from: file))
    }
}

extension LightwingTests {
    func testActivationDoesNotRequireAnAccessibilityResponse() {
        var index = WindowRegistry()
        let fork: Int32 = 100
        let target = index.target(running: [fork], excluding: [], protected: [])
        XCTAssertEqual(target?.0, fork)
        XCTAssertNil(target?.1)
        index.seed([chrome])
        XCTAssertEqual(index.target(running: [fork], excluding: [], protected: [])?.0, fork)
        XCTAssertNil(index.target(running: [], excluding: [], protected: []))
    }

    func testRegistryTracksFocusCreationCloseAndQuit() {
        var index = WindowRegistry()
        func chosen() -> WindowID? {
            index.target(running: [chrome.pid, safari.pid], excluding: [agent], protected: [safari.pid])?.1
        }
        index.seed([safari, chrome])
        index.insert(chrome)
        index.insert(safari)
        XCTAssertEqual(chosen(), safari)
        index.focused(chrome)
        index.insert(otherChrome)
        XCTAssertEqual(chosen(), chrome)
        index.focused(otherChrome)
        XCTAssertEqual(chosen(), otherChrome)
        index.remove(otherChrome)
        XCTAssertEqual(chosen(), chrome)
        index.terminate(chrome.pid)
        XCTAssertEqual(chosen(), safari)
        index.remove(safari)
        XCTAssertNil(chosen())
    }

    func testNoBlindActivationForAgentBrowser() {
        var index = WindowRegistry()
        index.seed([agent])
        index.focused(agent)
        XCTAssertNil(index.target(running: [agent.pid], excluding: [agent], protected: [agent.pid]))
        XCTAssertEqual(index.target(running: [agent.pid, chrome.pid], excluding: [agent],
                                    protected: [agent.pid])?.0, chrome.pid)
    }

    func testLaterShortcutCancelsPendingLayout() {
        let router = Switchboard()
        let old = router.next()
        XCTAssertTrue(router.current(old))
        let latest = router.next()
        XCTAssertFalse(router.current(old))
        XCTAssertTrue(router.current(latest))
    }
}

extension LightwingTests {
    func testUnpairFromBothSidesWithScreenEdgeClamping() throws {
        for x in [0.0, -1440.0] {
            let screen = area.offsetBy(dx: x, dy: 0)
            let d = Display(bounds: screen, usable: screen)
            let solo = try XCTUnwrap(d.solo(12))
            let halves = try XCTUnwrap(d.split(12))
            for half in [halves.0, halves.1] {
                var actual = solo
                func apply(_ target: CGRect) -> CGRect? {
                    FramePlacement.apply(from: actual, to: target, move: { origin in
                        actual.origin.x = min(origin.x, screen.maxX - actual.width)
                        actual.origin.y = origin.y
                    }, resize: { requested in
                        actual.size.width = min(requested.width, screen.maxX - actual.minX)
                        actual.size.height = requested.height
                    }, read: { actual })
                }
                XCTAssertEqual(apply(half), half)
                XCTAssertEqual(apply(solo), solo)
            }
        }
    }

    func testPlacementLeavesMatchingFrameUntouched() {
        XCTAssertEqual(FramePlacement.apply(from: area, to: area, move: { _ in XCTFail() },
            resize: { _ in XCTFail() }, read: { XCTFail(); return nil }), area)
    }
}
