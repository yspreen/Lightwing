import Foundation

struct WindowID: Hashable {
    let pid: Int32
    let number: UInt32
}

struct Member {
    let id: WindowID
    let original: CGRect
}

struct Pair {
    let left: Member
    let right: Member

    func partner(of id: WindowID) -> Member {
        id == left.id ? right : left
    }
}

struct Pairs {
    private var entries: [WindowID: Pair] = [:]
    subscript(_ id: WindowID) -> Pair? { entries[id] }

    @discardableResult
    mutating func add(_ left: Member, _ right: Member) -> Bool {
        guard left.id != right.id, entries[left.id] == nil, entries[right.id] == nil else { return false }
        let pair = Pair(left: left, right: right)
        entries[left.id] = pair
        entries[right.id] = pair
        return true
    }

    @discardableResult
    mutating func remove(_ id: WindowID) -> Member? {
        guard let pair = entries.removeValue(forKey: id) else { return nil }
        let other = pair.partner(of: id)
        entries.removeValue(forKey: other.id)
        return other
    }
}

struct History {
    private var clock: UInt64 = 0
    private var last: [WindowID: UInt64] = [:]

    mutating func record(_ id: WindowID) {
        clock += 1
        last[id] = clock
    }

    mutating func forget(_ id: WindowID) { last.removeValue(forKey: id) }

    // Input order breaks ties for hidden and minimized windows.
    func sorted(_ ids: [WindowID], front: [WindowID], excluding agents: Set<WindowID>) -> [WindowID] {
        let zOrder = Dictionary(uniqueKeysWithValues: front.enumerated().map { ($1, $0) })
        return ids.filter { !agents.contains($0) }.sorted {
            let a = last[$0, default: 0], b = last[$1, default: 0]
            return a != b ? a > b : zOrder[$0, default: .max] < zOrder[$1, default: .max]
        }
    }
}

struct Display {
    let bounds: CGRect
    let usable: CGRect

    static func containing(_ frame: CGRect, in displays: [Display]) -> Display? {
        let area: (Display) -> CGFloat = { display in
            let intersection = display.bounds.intersection(frame)
            return intersection.isNull ? 0 : intersection.width * intersection.height
        }
        return displays.filter { area($0) > 0 }.max { area($0) < area($1) }
    }

    func solo(_ padding: CGFloat) -> CGRect? {
        guard padding >= 0, usable.width > 2 * padding, usable.height > 2 * padding else { return nil }
        return usable.insetBy(dx: padding, dy: padding)
    }

    func split(_ padding: CGFloat, minLeft: CGFloat = 1, minRight: CGFloat = 1) -> (CGRect, CGRect)? {
        guard let frame = solo(padding) else { return nil }
        let width = frame.width - padding
        guard width >= minLeft + minRight else { return nil }
        let left = max(minLeft, min(floor(width / 2), width - minRight))
        return (CGRect(x: frame.minX, y: frame.minY, width: left, height: frame.height),
                CGRect(x: frame.minX + left + padding, y: frame.minY, width: width - left, height: frame.height))
    }

    func clamped(_ original: CGRect) -> CGRect {
        let w = min(usable.width, original.width), h = min(usable.height, original.height)
        return CGRect(x: max(usable.minX, min(original.minX, usable.maxX - w)),
                      y: max(usable.minY, min(original.minY, usable.maxY - h)), width: w, height: h)
    }
}

struct Binding {
    let letter: String
    let code: UInt32
    let bundles: [String]
    let name: String
    var returnToFirst = false

    // On a repeat press (front app in this group), the app to switch to, or nil to keep today's behavior.
    // Apps that are neither running nor installed are skipped, so a missing editor never traps the cycle.
    func next(after current: String?, available: (String) -> Bool) -> String? {
        guard let current, let i = bundles.firstIndex(of: current) else { return nil }
        if returnToFirst { return i == 0 || !available(bundles[0]) ? nil : bundles[0] }
        return (bundles[(i + 1)...] + bundles[..<i]).first(where: available)
    }

    static let safari = "com.apple.Safari"
    static let pair = Binding(letter: "/", code: 44, bundles: [], name: "Pair windows")
    // Carbon virtual key codes, in alphabetical order on the ANSI keyboard.
    static let codes = Dictionary(uniqueKeysWithValues: zip(
        "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init),
        [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6] as [UInt32]
    ))
}

// One attempt per entry into a pair. An app activation and an AX focus
// notification can describe the same switch, including our own raises.
struct PairActivation {
    private var current: WindowID?

    mutating func reset() { current = nil }

    // An app can take focus with no standard window (for example Finder's desktop).
    mutating func appChanged(to pid: Int32, in pairs: Pairs) {
        guard let current, let pair = pairs[current] else { return }
        if pid != pair.left.id.pid && pid != pair.right.id.pid { reset() }
    }

    static func reveal(stillSelected: () -> Bool, raisePartner: () -> Bool, raiseSelected: () -> Void) {
        guard stillSelected(), raisePartner(), stillSelected() else { return }
        raiseSelected()
    }

    mutating func enter(_ id: WindowID, in pairs: Pairs) -> WindowID? {
        guard let pair = pairs[id] else { reset(); return nil }
        guard current != pair.left.id else { return nil }
        current = pair.left.id
        return pair.partner(of: id).id
    }

    // Only the partner can need raising. If it is already exposed, leave
    // the stack untouched. Missing windows include other Spaces and minimization.
    static func coveredPartner(_ partner: WindowID, of selected: WindowID,
                               stack: [StackEntry], displays: [Display]) -> Bool {
        guard let a = stack.firstIndex(where: { $0.id == selected }),
              let b = stack.firstIndex(where: { $0.id == partner }), a < b,
              let display = Display.containing(stack[a].frame, in: displays),
              Display.containing(stack[b].frame, in: displays)?.bounds == display.bounds else { return false }
        return stack[..<b].contains { $0.id != selected && $0.frame.intersects(stack[b].frame) }
    }
}

enum FramePlacement {
    static func apply(from old: CGRect, to target: CGRect,
                      move: (CGPoint) -> Void, resize: (CGSize) -> Void,
                      read: () -> CGRect?) -> CGRect? {
        guard old != target else { return old }
        // Shrinking (e.g. entering the right tile) needs the opposite order.
        let grow = target.width > old.width || target.height > old.height
        if grow && old.origin != target.origin { move(target.origin) }
        if old.size != target.size { resize(target.size) }
        guard let actual = read() else { return nil }
        guard actual.origin != target.origin else { return actual }
        move(target.origin)
        return read()
    }
}
