import AppKit

private struct Selection {
    let left: Window
    let original: CGRect
    let choices: [WindowID: Window]
    let token: UUID
}

private struct SwitchRequest {
    let ticket: UInt64
    let pid: pid_t
    let preferred: WindowID?
    let initial: pid_t?
    let guarded: Bool
    var reopening = false
}

private struct Launch {
    var ticket: UInt64
    let token = UUID()
    let target: String
    let initial: pid_t?
    let initialWindow: WindowID?
}

final class Manager {
    let queue = DispatchQueue(label: "local.lightwing.manager", qos: .userInitiated)
    private let switches = Switchboard()
    private var pending: SwitchRequest?
    private var history = History()
    private var pairs = Pairs()
    private var activation = PairActivation()
    private var members: [WindowID: Window] = [:]
    // Destruction can arrive before macOS hands focus to the surviving window.
    private var awaitingSolo: [WindowID: AXUIElement] = [:]
    // Kept pair survivors whose earlier frame couldn't be restored yet, e.g. behind a sheet.
    private var keptFrames: [WindowID: CGRect] = [:]
    private var observers: [pid_t: WindowObserver] = [:]
    private var lastFocused: WindowID?
    private var foreground: pid_t?
    private var selection: Selection?
    private var launch: Launch?
    // Windows that existed at startup or have had their one chance to fill the display.
    private var seen = Set<WindowID>()
    var keepWindowSize = Set<String>()
    private var dropWatch: Any? // Main thread only.
    private let picker: Picker
    private let report: (String) -> Void
    var displays: [Display] = []
    var padding: CGFloat = 12

    init(picker: Picker, report: @escaping (String) -> Void) {
        self.picker = picker
        self.report = report
    }

    private var front: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    private func observe(_ pid: pid_t) -> WindowObserver? {
        if let existing = observers[pid] { return existing }
        let observer = WindowObserver(pid: pid) { [weak self] element, event in
            guard let self else { return }
            self.queue.async { self.event(pid, element, event) }
        }
        observers[pid] = observer
        if let observer { subscribe(observer, pid) }
        return observer
    }

    // Back off only while the app is still starting, then index the windows it opened meanwhile.
    private func subscribe(_ observer: WindowObserver, _ pid: pid_t, after delay: Double = 0) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            if observer.subscribe() {
                if delay > 0 { self.index(pid) }
            } else if delay < 5 {
                self.subscribe(observer, pid, after: max(delay * 1.5, 0.1))
            }
        }
    }

    func startIndexing() {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let pids = Set(apps.map(\.processIdentifier))
        queue.async {
            self.seen = Set(StackEntry.visible(.optionAll).map(\.id).filter { pids.contains($0.pid) })
        }
        let order = StackEntry.visible().map(\.id)
        switches.update { $0.seed(order) }
        for app in apps { index(app.processIdentifier) }
    }

    func index(_ pid: pid_t) {
        queue.async {
            guard let observer = self.observe(pid) else { return }
            DispatchQueue.global(qos: .utility).async {
                let windows = (AXUIElement.app(pid).windows ?? []).compactMap(Window.init)
                    .filter { $0.ax.standard }
                self.queue.async {
                    guard self.observers[pid] === observer else { return }
                    let fresh = windows.filter { observer.windows[$0.id] == nil }
                    fresh.forEach(self.discover)
                    self.completeSwitch(pid)
                    // A just-launched app's first events can predate its subscription.
                    if !fresh.isEmpty, self.front == pid { self.remember(pid, allowRestore: false) }
                }
            }
        }
    }

    private func discover(_ window: Window) {
        guard !isAgent(window) else { return }
        observe(window.id.pid)?.track(window)
        switches.update { $0.insert(window.id) }
    }

    private var registryWatch: AgentRegistryWatch?

    func watchAgents() {
        registryWatch = AgentRegistryWatch(queue: queue) { [weak self] in
            self?.layoutAgents()
        }
    }

    @discardableResult
    func layoutAgents(require target: WindowID? = nil) -> Bool {
        let snapshot = AgentSnapshot()
        if let target, !snapshot.ids.contains(target) { return false }
        if target == nil && snapshot.creating { return true }
        return AgentStack.reconcile(snapshot.ids, displays: displays, padding: padding, require: target)
    }

    func activated(_ pid: pid_t) {
        guard pid == front, pid != getpid() else { return }
        if let pending, pending.pid != pid, pending.initial != pid { self.pending = nil }
        if let pending = launch, pid != pending.initial, app(pid)?.bundleIdentifier != pending.target {
            cancelLaunch()
        }
        if selection != nil, foreground != pid { cancelPicker() }
        if foreground != pid {
            activation.appChanged(to: pid, in: pairs)
            foreground = pid
            _ = observe(pid)
        }
        completeSwitch(pid)
        remember(pid, allowRestore: true)
        if app(pid)?.bundleIdentifier == Binding.safari {
            if !layoutAgents() {
                report("Safari background layout could not be confirmed. Agent windows remain excluded.")
            }
        }
    }

    private func event(_ pid: pid_t, _ element: AXUIElement, _ event: String) {
        if event == kAXUIElementDestroyedNotification {
            if let id = observers[pid]?.windows.first(where: { CFEqual($0.value, element) })?.key {
                seen.remove(id)
                closed(id)
            }
            return
        }
        if event == kAXWindowCreatedNotification {
            if let window = Window(element), element.standard { discover(window) }
            else { index(pid) }
        }
        if pid == pendingPID { finishLaunch(pid) }
        completeSwitch(pid)
        if front == pid {
            remember(pid, allowRestore: event == kAXFocusedWindowChangedNotification)
        }
    }

    private func app(_ pid: pid_t) -> NSRunningApplication? {
        NSRunningApplication(processIdentifier: pid)
    }

    private func remember(_ pid: pid_t, allowRestore: Bool) {
        guard let element = AXUIElement.app(pid).focused, let window = Window(element),
              element.standard, !isAgent(window), front == pid else { return }
        if let pending = launch, pending.initial == pid, pending.initialWindow != window.id,
           app(pid)?.bundleIdentifier != pending.target { cancelLaunch() }
        let previous = lastFocused
        record(window)
        // A new window fills its display once. Native tabs share the frame of the window they came from.
        // A window torn off mid-drag waits for the drop, so Lightwing doesn't fight the drag.
        if !seen.contains(window.id), CGEventSource.buttonState(.combinedSessionState, button: .left) {
            awaitDrop(pid)
        } else if selection == nil, seen.insert(window.id).inserted,
           pairs[window.id] == nil, app(pid)?.activationPolicy == .regular, !kept(window), element.resizable,
           previous?.pid != pid || previous == window.id || previous.flatMap({ observers[pid]?.windows[$0]?.frame }) != element.frame {
            maximize(window)
        }
        if let survivor = awaitingSolo[window.id], CFEqual(survivor, element),
           pairs[window.id] == nil, selection == nil, !element.blocked {
            maximize(window)
        }
        if let original = keptFrames[window.id], pairs[window.id] == nil, restore(window, original) {
            keptFrames.removeValue(forKey: window.id)
        }
        guard allowRestore, selection == nil, launch == nil,
              let otherID = activation.enter(window.id, in: pairs),
              let selected = members[window.id], CFEqual(selected.ax, element),
              let partner = members[otherID], partner.live,
              !isAgent(partner), partner.ax.standard, !partner.ax.blocked, !element.blocked,
              PairActivation.coveredPartner(otherID, of: window.id,
                                            stack: StackEntry.visible(), displays: displays)
        else { return }

        // Never activate, unhide, resize, or write AXMain on passive focus.
        // Check again after the AX queries, which can outlive a rapid switch.
        func stillSelected() -> Bool {
            guard front == pid, let focused = AXUIElement.app(pid).focused,
                  CFEqual(focused, element), focused.id == window.id else { return false }
            return front == pid
        }
        guard !isAgent(window), !isAgent(partner) else { return }
        PairActivation.reveal(stillSelected: stillSelected, raisePartner: partner.ax.raise,
                              raiseSelected: { element.raise() })
    }

    private func awaitDrop(_ pid: pid_t) {
        DispatchQueue.main.async {
            guard self.dropWatch == nil else { return }
            self.dropWatch = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { _ in
                self.dropWatch.map(NSEvent.removeMonitor)
                self.dropWatch = nil
                self.queue.async { self.remember(pid, allowRestore: false) }
            }
        }
    }

    private func record(_ window: Window) {
        if let old = observers[window.id.pid]?.windows[window.id], !CFEqual(old, window.ax) {
            closed(window.id)
        }
        lastFocused = window.id
        history.record(window.id)
        switches.update { $0.focused(window.id) }
        observe(window.id.pid)?.track(window)
    }

    func terminated(_ pid: pid_t) {
        switches.update { $0.terminate(pid) }
        seen = seen.filter { $0.pid != pid }
        if pending?.pid == pid { pending = nil }
        if let observer = observers.removeValue(forKey: pid) {
            observer.stop()
            for id in observer.windows.keys { closed(id) }
        }
        if foreground == pid { foreground = nil }
    }

    private func closed(_ id: WindowID) {
        awaitingSolo.removeValue(forKey: id)
        keptFrames.removeValue(forKey: id)
        observers[id.pid]?.windows.removeValue(forKey: id)
        history.forget(id)
        switches.update { $0.remove(id) }
        if selection?.left.id == id { cancelPicker() }
        guard let partner = pairs.remove(id) else { return }
        activation.reset()
        members.removeValue(forKey: id)
        guard let live = members.removeValue(forKey: partner.id) else { return }
        if kept(live) {
            if !restore(live, partner.original) { keptFrames[live.id] = partner.original }
            return
        }
        awaitingSolo[live.id] = live.ax
        if front == live.id.pid, AXUIElement.app(live.id.pid).focused?.id == live.id {
            maximize(live)
        }
    }

    private func kept(_ window: Window) -> Bool {
        !keepWindowSize.isEmpty && keepWindowSize.contains(window.app?.bundleIdentifier ?? "")
    }

    private func isAgent(_ window: Window) -> Bool {
        guard window.app?.bundleIdentifier == Binding.safari else { return false }
        return AgentSnapshot().excludes(window.id, bundle: Binding.safari)
    }

    // Called directly by Carbon on main. Never dispatch activation behind AX work.
    func shortcut(_ binding: Binding) {
        dispatchPrecondition(condition: .onQueue(.main))
        let ticket = switches.next()
        if binding.letter == "/" {
            queue.async {
                guard self.switches.current(ticket) else { return }
                self.pending = nil
                self.cancelLaunch()
                if self.selection != nil { self.cancelPicker() } else { self.togglePair() }
            }
            return
        }
        let frontApp = NSWorkspace.shared.frontmostApplication
        let next = binding.next(after: frontApp?.bundleIdentifier) {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty ||
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
        }
        let bundles = next.map { [$0] } ?? binding.bundles
        guard let fallback = bundles.first else { return }
        let running = bundles.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .filter { !$0.isTerminated }
        let safari = Set(running.filter { $0.bundleIdentifier == Binding.safari }.map(\.processIdentifier))
        let agents = safari.isEmpty ? nil : AgentSnapshot()
        let excluded: Set<WindowID> = agents?.ids.filter { safari.contains($0.pid) } ?? []
        let protected = excluded.isEmpty && agents?.creating != true ? Set<pid_t>() : safari
        let pids = running.map(\.processIdentifier).filter { agents?.creating != true || !safari.contains($0) }
        let target = switches.snapshot().target(running: pids, excluding: excluded, protected: protected)
        let initial = frontApp?.processIdentifier
        let destination = fallback
        if let (pid, preferred) = target, let application = running.first(where: { $0.processIdentifier == pid }) {
            let guarded = protected.contains(pid)
            if !guarded {
                if application.isHidden { application.unhide() }
                application.activate()
            }
            let request = SwitchRequest(ticket: ticket, pid: pid, preferred: preferred,
                                        initial: initial, guarded: guarded)
            queue.async {
                guard self.switches.current(ticket) else { return }
                self.cancelPicker()
                self.cancelLaunch()
                self.pending = request
                self.completeSwitch(pid)
            }
        } else {
            let creating = agents?.creating == true
            queue.async {
                guard self.switches.current(ticket), self.front == initial else { return }
                self.pending = nil
                self.cancelPicker()
                if creating { return }
                if self.launch?.target == destination { self.launch?.ticket = ticket; return }
                self.cancelLaunch()
                self.requestLaunch(destination, separateBrowser: !excluded.isEmpty,
                                   name: binding.name, ticket: ticket)
            }
        }
    }

    // An early notification may precede AX readiness. Keep the intent until
    // the next focus/creation event instead of polling or timing out activation.
    private func completeSwitch(_ pid: pid_t) {
        guard let request = pending, request.pid == pid else { return }
        guard switches.current(request.ticket) else { pending = nil; return }
        guard front == pid || (request.guarded && front == request.initial) else {
            if front != request.initial { pending = nil }
            return
        }
        let root = AXUIElement.app(pid)
        var selected: Window?
        if let id = request.preferred, let cached = observers[pid]?.windows[id],
           let w = Window(cached), w.id == id, !isAgent(w) {
            selected = w
        }
        if selected == nil, let ax = root.focused, let w = Window(ax), ax.standard, !isAgent(w) {
            selected = w
        }
        if selected == nil {
            guard let windows = root.windows else { return }
            let available = windows.compactMap(Window.init).filter { $0.ax.standard && !isAgent($0) }
            selected = available.first { $0.id == request.preferred } ?? available.first
            if selected == nil, switches.current(request.ticket), front == pid || front == request.initial,
               let bundle = app(pid)?.bundleIdentifier {
                guard !request.reopening, windows.isEmpty || request.guarded else { return }
                pending = nil
                requestLaunch(bundle, separateBrowser: request.guarded, name: app(pid)?.localizedName ?? bundle,
                              ticket: request.ticket)
                return
            }
        }
        guard let selected, switches.current(request.ticket),
              front == pid || (request.guarded && front == request.initial) else { return }
        pending = nil
        show(selected, ticket: request.ticket, native: !request.guarded)
    }

    private var pendingPID: pid_t? {
        guard let target = launch?.target else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: target).first?.processIdentifier
    }

    private func cancelLaunch() {
        launch = nil
    }

    private func requestLaunch(_ bundle: String, separateBrowser: Bool, name: String, ticket generation: UInt64) {
        guard switches.current(generation) else { return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            report("\(name) is not installed or could not be located.")
            return
        }
        let initial = front
        let ticket = Launch(ticket: generation, target: bundle, initial: initial, initialWindow: lastFocused?.pid == initial ? lastFocused : nil)
        launch = ticket
        if let pid = pendingPID { _ = observe(pid) }
        if separateBrowser, bundle == Binding.safari, let pid = pendingPID {
            guard AXUIElement.app(pid).newBrowserWindow() else {
                cancelLaunch()
                report("Safari could not create a separate personal window.")
                return
            }
            finishLaunch(pid)
        } else {
            openApplication(url, name: name, ticket: ticket)
        }
        queue.asyncAfter(deadline: .now() + 10) {
            guard self.launch?.token == ticket.token else { return }
            self.cancelLaunch()
            self.report("\(name) did not open a personal window.")
        }
    }

    private func openApplication(_ url: URL, name: String, ticket: Launch) {
        DispatchQueue.main.async {
            let options = NSWorkspace.OpenConfiguration()
            options.activates = true
            let opened: (NSRunningApplication?, Error?) -> Void = { app, error in
                self.queue.async {
                    guard self.launch?.token == ticket.token else { return }
                    guard let app else {
                        self.cancelLaunch()
                        self.report(error?.localizedDescription ?? "Could not open \(name).")
                        return
                    }
                    _ = self.observe(app.processIdentifier)
                    self.finishLaunch(app.processIdentifier)
                }
            }
            NSWorkspace.shared.openApplication(at: url, configuration: options, completionHandler: opened)
        }
    }

    private func finishLaunch(_ pid: pid_t) {
        guard let ticket = launch, switches.current(ticket.ticket), app(pid)?.bundleIdentifier == ticket.target else { return }
        guard front == ticket.initial || front == pid else { cancelLaunch(); return }
        let protected: Bool
        if ticket.target == Binding.safari {
            let agents = AgentSnapshot()
            guard !agents.creating else { return }
            protected = agents.ids.contains { $0.pid == pid }
        } else { protected = false }
        cancelLaunch()
        pending = SwitchRequest(ticket: ticket.ticket, pid: pid, preferred: nil,
                                initial: ticket.initial, guarded: protected, reopening: true)
        if !protected { app(pid)?.activate() }
        completeSwitch(pid)
    }

    private func show(_ target: Window, ticket: UInt64, native: Bool = false) {
        guard target.live, !isAgent(target), switches.current(ticket) else { return }
        let initial = front
        guard !native || initial == target.id.pid else { return }
        target.restore()
        if let pair = pairs[target.id], let other = members[pair.partner(of: target.id).id] {
            guard let stored = members[target.id], CFEqual(stored.ax, target.ax) else { closed(target.id); return }
            if other.live, !target.ax.blocked, !other.ax.blocked,
               let first = target.ax.frame, let second = other.ax.frame,
               let display = Display.containing(first, in: displays),
               Display.containing(second, in: displays)?.bounds == display.bounds {
                other.restore()
                let stack = Set(StackEntry.visible().map(\.id))
                if stack.contains(target.id), stack.contains(other.id), front == initial, switches.current(ticket) {
                    let left = pair.left.id == target.id ? target : other
                    let right = pair.right.id == target.id ? target : other
                    if arrange(left, right, display), switches.current(ticket), front == initial { other.ax.raise() }
                }
            }
        } else { maximize(target, ticket: ticket, initial: initial) }
        guard front == initial || front == target.id.pid, !isAgent(target), switches.current(ticket) else { return }
        _ = activation.enter(target.id, in: pairs)
        if !native || AXUIElement.app(target.id.pid).focused?.id != target.id || pairs[target.id] != nil {
            guard switches.current(ticket), front == initial || front == target.id.pid else { return }
            target.focus(activate: !native)
        }
        record(target)
        seen.insert(target.id)
    }

    private func maximize(_ window: Window, ticket: UInt64? = nil, initial: pid_t? = nil) {
        guard !kept(window), window.live, !window.ax.blocked, let frame = window.ax.frame,
              let display = Display.containing(frame, in: displays) else { return }
        guard let rect = display.solo(padding) else { report("Padding is too large for this display."); return }
        if let ticket, (!switches.current(ticket) || front != initial) { return }
        if window.ax.place(rect) != nil { awaitingSolo.removeValue(forKey: window.id) }
    }

    @discardableResult
    private func restore(_ w: Window, _ original: CGRect) -> Bool {
        guard w.live, !w.ax.blocked, let frame = w.ax.frame,
              let display = Display.containing(frame, in: displays) else { return false }
        return w.ax.place(display.clamped(original)) != nil
    }

    private func togglePair() {
        guard let pid = front, let element = AXUIElement.app(pid).focused, element.standard,
              let left = Window(element), !isAgent(left), !element.blocked else {
            report("Choose an ordinary desktop window first.")
            return
        }
        if let old = members[left.id], !CFEqual(old.ax, left.ax) { closed(left.id) }
        if let pair = pairs[left.id], let partner = pairs.remove(left.id) {
            activation.reset()
            members.removeValue(forKey: left.id)
            // Expand the selected member first, even if the other app is busy.
            if kept(left) { restore(left, pair.partner(of: partner.id).original) } else {
                awaitingSolo[left.id] = left.ax
                maximize(left)
            }
            if let other = members.removeValue(forKey: partner.id), other.live {
                restore(other, partner.original)
                layoutAgents()
            }
            return
        }
        guard let original = element.frame, let display = Display.containing(original, in: displays),
              let (half, _) = display.split(padding) else { return }
        let stack = StackEntry.visible().filter {
            $0.id != left.id && $0.id.pid != getpid() && pairs[$0.id] == nil &&
            Display.containing($0.frame, in: displays)?.bounds == display.bounds
        }
        let agents = AgentSnapshot()
        let eligible = Set(stack.map(\.id))
        var choices: [WindowID: Window] = [:]
        for pid in Set(eligible.map(\.pid)) where app(pid)?.activationPolicy == .regular {
            for element in AXUIElement.app(pid).windows ?? [] {
                guard let window = Window(element), eligible.contains(window.id), element.standard,
                      !element.blocked, !agents.excludes(window.id, bundle: window.app?.bundleIdentifier) else { continue }
                choices[window.id] = window
            }
        }
        let ranked = history.sorted(Array(choices.keys), front: stack.map(\.id), excluding: [])
        let rows = ranked.compactMap { id -> Candidate? in
            guard let w = choices[id] else { return nil }
            return Candidate(id: id, name: w.app?.localizedName ?? "Window",
                             title: w.ax.value(kAXTitleAttribute) as? String ?? "")
        }
        guard !rows.isEmpty else { report("No other eligible windows on this display."); return }
        guard front == pid, AXUIElement.app(pid).focused?.id == left.id else { return }
        guard let actual = left.ax.place(half),
              let (_, pickerFrame) = display.split(padding, minLeft: actual.width) else {
            restore(left, original)
            report("The first window needs more space.")
            return
        }
        let token = UUID()
        selection = Selection(left: left, original: original, choices: choices, token: token)
        DispatchQueue.main.async {
            self.picker.present(rows, at: pickerFrame) { id in
                self.queue.async { self.commit(token, id) }
            }
        }
    }

    func cancelPicker() {
        guard let s = selection else { return }
        selection = nil
        DispatchQueue.main.async { self.picker.dismiss() }
        restore(s.left, s.original)
    }

    private func commit(_ token: UUID, _ id: WindowID?) {
        guard let s = selection, s.token == token else { return }
        selection = nil
        let left = s.left
        let stack = Set(StackEntry.visible().map(\.id))
        guard let id, let right = s.choices[id], right.live, left.live, front == left.id.pid,
              stack.contains(left.id), stack.contains(right.id),
              !isAgent(left), !isAgent(right), !left.ax.blocked, !right.ax.blocked,
              let a = left.ax.frame, let b = right.ax.frame,
              let display = Display.containing(a, in: displays),
              Display.containing(b, in: displays)?.bounds == display.bounds,
              arrange(left, right, display) else {
            restore(left, s.original)
            return
        }
        awaitingSolo.removeValue(forKey: left.id)
        awaitingSolo.removeValue(forKey: right.id)
        pairs.add(Member(id: left.id, original: s.original), Member(id: right.id, original: b))
        members[left.id] = left
        members[right.id] = right
        observe(left.id.pid)?.track(left)
        _ = activation.enter(right.id, in: pairs)
        right.focus()
        record(right)
        layoutAgents()
    }

    private func arrange(_ left: Window, _ right: Window, _ display: Display) -> Bool {
        guard let beforeL = left.ax.frame, let beforeR = right.ax.frame,
              let (l, r) = display.split(padding) else { return false }
        if let a = left.ax.place(l), let b = right.ax.place(r) {
            if a.matches(l), b.matches(r) { return true }
            // Read back the actual constrained sizes, then negotiate at most once.
            let minL = a.width > l.width ? a.width : 1
            let minR = b.width > r.width ? b.width : 1
            if let (x, y) = display.split(padding, minLeft: minL, minRight: minR),
               x != l, left.ax.place(x)?.matches(x) == true, right.ax.place(y)?.matches(y) == true { return true }
        }
        restore(left, beforeL)
        restore(right, beforeR)
        report("These windows cannot fit side by side at their allowed sizes.")
        return false
    }
}
