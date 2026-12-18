import AppKit

/// The run loop delivers events on main. All AX queries and mutations are
/// performed off main. Keep creation and focus notifications installed for the app lifetime.
final class WindowObserver {
    let observer: AXObserver
    let root: AXUIElement
    var windows: [WindowID: AXUIElement] = [:]
    let changed: (AXUIElement, String) -> Void

    init?(pid: pid_t, changed: @escaping (AXUIElement, String) -> Void) {
        var ref: AXObserver?
        guard AXObserverCreate(pid, { _, element, name, context in
            guard let context else { return }
            let owner = Unmanaged<WindowObserver>.fromOpaque(context).takeUnretainedValue()
            owner.changed(element, name as String)
        }, &ref) == .success, let ref else { return nil }
        observer = ref
        root = .app(pid)
        self.changed = changed
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    @discardableResult
    func watch(_ element: AXUIElement, _ name: String) -> Bool {
        let result = AXObserverAddNotification(observer, element, name as CFString, Unmanaged.passUnretained(self).toOpaque())
        return result == .success || result == .notificationAlreadyRegistered
    }

    func track(_ window: Window) {
        if let old = windows[window.id], CFEqual(old, window.ax) { return }
        windows[window.id] = window.ax
        watch(window.ax, kAXUIElementDestroyedNotification)
    }

    // A just-launched app rejects notifications until it is ready.
    func subscribe() -> Bool {
        [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification].allSatisfy { watch(root, $0) }
    }

    func stop() {
        // Retain self until the main run loop can no longer deliver a callback.
        DispatchQueue.main.async { [self] in
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }
}
