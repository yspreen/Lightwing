import AppKit

// The Rust service owns the atomic manifest and a short exclusive creation
// lock. Checking both on demand also works when Lightwing starts mid-session.
struct AgentSnapshot {
    let ids: Set<WindowID>
    let creating: Bool

    init(file: URL = directory.appendingPathComponent("agent-windows")) {
        let lock = file.deletingLastPathComponent().appendingPathComponent("lightwing.lock")
        let fd = open(lock.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        defer { if fd >= 0 { close(fd) } }
        let locked = fd < 0 ? errno != ENOENT : flock(fd, LOCK_SH | LOCK_NB) != 0
        do {
            let data = try String(contentsOf: file, encoding: .utf8)
            let rows = data.split(separator: "\n")
            let parsed = rows.compactMap(Self.decode)
            ids = Set(parsed)
            creating = locked || parsed.count != rows.count
        } catch {
            ids = []
            creating = locked || (error as NSError).code != NSFileReadNoSuchFileError
        }
    }

    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/RustComputerUse")
    static func decode(_ line: Substring) -> WindowID? {
        let parts = line.split(separator: " ")
        guard parts.count == 2, let pid = Int32(parts[0]), pid > 0,
              let number = UInt32(parts[1]), number > 0 else { return nil }
        return WindowID(pid: pid, number: number)
    }

    func excludes(_ id: WindowID, bundle: String?) -> Bool {
        bundle == Binding.safari && (creating || ids.contains(id))
    }
}

// Older Rust services write the file in place. Newer ones replace it and
// request confirmation over AgentPort. Observe both without polling Safari.
final class AgentRegistryWatch {
    private var directory: DispatchSourceFileSystemObject?
    private var file: DispatchSourceFileSystemObject?
    private let queue: DispatchQueue
    private let changed: () -> Void
    private let url: URL

    init(queue: DispatchQueue, url: URL = AgentSnapshot.directory.appendingPathComponent("agent-windows"),
         changed: @escaping () -> Void) {
        self.queue = queue
        self.changed = changed
        self.url = url
        directory = watch(url.deletingLastPathComponent()) { [weak self] in
            self?.watchFile()
            self?.changed()
        }
        watchFile()
    }

    private func watchFile() {
        file?.cancel()
        file = watch(url, changed)
    }

    private func watch(_ url: URL, _ handler: @escaping () -> Void) -> DispatchSourceFileSystemObject? {
        let fd = open(url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .rename, .delete], queue: queue)
        source.setEventHandler(handler: handler)
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }

    deinit {
        directory?.cancel()
        file?.cancel()
    }
}

enum AgentStack {
    // Prefer a full-size viewport even behind a pair if another maximized
    // window already covers its gap. Otherwise fit under the largest cover.
    static func placement(for frame: CGRect, stack: [StackEntry], agents: Set<WindowID>,
                          displays: [Display], padding: CGFloat) -> CGRect? {
        guard let display = Display.containing(frame, in: displays),
              let padded = display.solo(padding) else { return nil }
        var best: CGRect?
        for row in stack where !agents.contains(row.id) {
            let cover = padded.intersection(row.frame)
            if cover == padded { return padded }
            // Ignore floating panels and short windows. Fitting to transient
            // UI would reflow the page between a screenshot and a click.
            guard !cover.isEmpty, cover.height == padded.height,
                  cover.width >= floor((padded.width - padding) / 2) else { continue }
            if let best, best.width > cover.width || (best.width == cover.width && !frame.matches(cover)) { continue }
            best = cover
        }
        return best ?? padded
    }

    private static func fit(_ row: StackEntry, to rect: CGRect) -> Bool {
        let app = AXUIElement.app(row.id.pid)
        let window = app.windows?.first { $0.id == row.id } ?? app.focused
        guard let window, window.id == row.id, window.standard, !window.blocked,
              !window.flag(kAXMinimizedAttribute),
              AgentSnapshot().ids.contains(row.id) else { return false }
        return window.place(rect)?.matches(rect) == true
    }

    // Only overlapping normal windows have a visible order constraint. Bring
    // forward the transitive overlap chain, back to front, preserving all
    // existing personal overlaps. Never activate another app or change frames.
    static func repairPlan(_ stack: [StackEntry], agents: Set<WindowID>) -> [WindowID] {
        var changed: [CGRect] = []
        var plan: [WindowID] = []
        for row in stack.reversed() where !agents.contains(row.id) {
            if changed.contains(where: { $0.intersects(row.frame) }) ||
                stack.prefix(while: { $0.id != row.id }).contains(where: {
                    agents.contains($0.id) && $0.frame.intersects(row.frame)
                }) {
                changed.append(row.frame)
                plan.append(row.id)
            }
        }
        return plan
    }

    // Raising even one window pulls it ahead of every other window in its
    // layer. Only an existing contiguous front prefix preserves personal order.
    static func safePrefix(_ plan: [WindowID], stack: [StackEntry], agents: Set<WindowID>) -> Bool {
        let personal = stack.map(\.id).filter { !agents.contains($0) }
        return plan.count <= 8 && personal.prefix(plan.count).elementsEqual(plan.reversed())
    }

    static func reconcile(_ agents: Set<WindowID>, displays: [Display], padding: CGFloat,
                          require target: WindowID? = nil) -> Bool {
        if agents.isEmpty { return target == nil }
        let safari = Set(NSRunningApplication.runningApplications(withBundleIdentifier: Binding.safari)
                            .map(\.processIdentifier))
        let agents = agents.filter { safari.contains($0.pid) }
        var stack = StackEntry.visible()
        let rows = stack.filter { agents.contains($0.id) && (target == nil || target == $0.id) }
        if target != nil && rows.isEmpty { return false }
        var changed = false
        var fitted = true
        for row in rows {
            guard let rect = placement(for: row.frame, stack: stack, agents: agents,
                                       displays: displays, padding: padding) else { fitted = false; continue }
            if !row.frame.matches(rect) {
                changed = true
                if !fit(row, to: rect) { fitted = false }
            }
        }
        // Geometry changes can create new overlaps. Plan using the new stack.
        if changed { stack = StackEntry.visible() }
        if let target, !stack.contains(where: { $0.id == target }) { return false }
        let plan = repairPlan(stack, agents: agents)
        guard !plan.isEmpty else { return fitted }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        // Refuse large sweeps or an ambiguous foreground. Resolve the entire
        // plan first, so an unknown or hung app cannot produce half a repair.
        guard safePrefix(plan, stack: stack, agents: agents), let front, plan.last?.pid == front,
              let focused = AXUIElement.app(front).focused?.id, focused == plan.last else { return false }
        var resolved: [WindowID: AXUIElement] = [:]
        for pid in Set(plan.map(\.pid)) {
            guard let windows = AXUIElement.app(pid).windows else { return false }
            for w in windows {
                if let id = w.id, plan.contains(id), w.standard, !w.blocked { resolved[id] = w }
            }
        }
        guard resolved.count == plan.count, StackEntry.visible().map(\.id) == stack.map(\.id) else { return false }
        guard promote(plan, windows: resolved, foreground: front) else { return false }
        let after = StackEntry.visible()
        return fitted && repairPlan(after, agents: agents).isEmpty &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier == front &&
            AXUIElement.app(front).focused?.id == focused &&
            stack.map(\.id).filter { !agents.contains($0) } == after.map(\.id).filter { !agents.contains($0) }
    }

    // AXRaise is asynchronous. Verify its result after a display commit.
    // Never raise twice on failure or activate the window’s application.
    static func promote(_ plan: [WindowID], windows: [WindowID: AXUIElement], foreground: pid_t) -> Bool {
        for id in plan {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground,
                  let window = windows[id], window.id == id, window.raise() else { return false }
        }
        // This delay applies only to an explicit repair acknowledgement.
        // It is never used to infer user intent or decide which app to focus.
        Thread.sleep(forTimeInterval: 0.125)
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground
    }
}

// Per-login CFMessagePort. A registration is accepted only if already present
// in the service's manifest, owned by Safari and ordered behind personal windows.
final class AgentPort {
    static let name = "local.lightwing.agents.v1"
    private var port: CFMessagePort?

    private let verify: (WindowID) -> Bool

    init(verify: @escaping (WindowID) -> Bool) {
        self.verify = verify
    }

    func start(queue: DispatchQueue, name: String = AgentPort.name) -> Bool {
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        guard let port = CFMessagePortCreateLocal(nil, name as CFString, { _, command, input, context in
            let ok: Bool
            if command == 1, let input, let context, CFDataGetLength(input) <= 64,
               let line = String(data: input as Data, encoding: .utf8),
               let id = AgentSnapshot.decode(line[...]) {
                ok = Unmanaged<AgentPort>.fromOpaque(context).takeUnretainedValue().verify(id)
            } else {
                ok = false
            }
            return Unmanaged.passRetained(Data([ok ? 1 : 0]) as CFData)
        }, &context, nil) else { return false }
        self.port = port
        CFMessagePortSetDispatchQueue(port, queue)
        return true
    }

    deinit {
        if let port { CFMessagePortInvalidate(port) }
    }
}
