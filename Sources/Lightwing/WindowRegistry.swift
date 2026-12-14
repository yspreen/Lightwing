import AppKit

// A value-only index. The hotkey thread never waits for a process to return
// AX objects. The manager retains the actual proxies in each WindowObserver.
struct WindowRegistry {
    private var ids = Set<WindowID>()
    private var order: [WindowID] = []
    private var history = History()

    mutating func seed(_ stack: [WindowID]) { order = stack }

    mutating func insert(_ id: WindowID) { ids.insert(id) }

    mutating func focused(_ id: WindowID) {
        ids.insert(id)
        history.record(id)
    }

    mutating func remove(_ id: WindowID) {
        ids.remove(id)
        history.forget(id)
        order.removeAll { $0 == id }
    }

    mutating func terminate(_ pid: pid_t) {
        for id in ids where id.pid == pid { remove(id) }
        order.removeAll { $0.pid == pid }
    }

    func target(running: [pid_t], excluding agents: Set<WindowID>,
                protected protectedPIDs: Set<pid_t>) -> (pid_t, WindowID?)? {
        let allowed = Set(running)
        let candidates = ids.filter { allowed.contains($0.pid) }
        if let id = history.sorted(Array(candidates), front: order, excluding: agents).first {
            return (id.pid, id)
        }
        // A cold, missing or unreadable cache must still allow native activation.
        // Never fall back to blindly activating a browser holding agent windows.
        let fallback = order.first { allowed.contains($0.pid) && !protectedPIDs.contains($0.pid) }?.pid
            ?? running.first { !protectedPIDs.contains($0) }
        return fallback.map { ($0, nil) }
    }
}

// All access to the index is short and in-memory. No OS calls under the lock.
final class Switchboard {
    private let lock = NSLock()
    private var index = WindowRegistry()
    private var generation: UInt64 = 0

    func update(_ change: (inout WindowRegistry) -> Void) {
        lock.withLock { change(&index) }
    }

    func next() -> UInt64 {
        lock.withLock {
            generation &+= 1
            return generation
        }
    }

    func current(_ ticket: UInt64) -> Bool { lock.withLock { generation == ticket } }

    func snapshot() -> WindowRegistry { lock.withLock { index } }
}
