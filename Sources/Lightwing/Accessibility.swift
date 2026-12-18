import AppKit

// This is the only private symbol. Like AeroSpace, use it to match an AX window
// to the WindowServer ID, never a localized title or a position in AXWindows.
@_silgen_name("_AXUIElementGetWindow")
private func windowNumber(_ element: AXUIElement, _ number: UnsafeMutablePointer<CGWindowID>) -> AXError

extension AXUIElement {
    static func app(_ pid: pid_t) -> AXUIElement {
        AXUIElementCreateApplication(pid)
    }

    var pid: pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(self, &pid)
        return pid
    }

    var id: WindowID? {
        var number: CGWindowID = 0
        guard windowNumber(self, &number) == .success, number != 0 else { return nil }
        return WindowID(pid: pid, number: number)
    }

    func value(_ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &result) == .success else { return nil }
        return result
    }

    func flag(_ key: String) -> Bool { value(key) as? Bool == true }

    var focused: AXUIElement? {
        guard let w = value(kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        return (w as! AXUIElement)
    }

    // Use Safari’s real ⌘N menu command. Opening a URL could instead navigate
    // an agent tab. Neither the title nor the menu language is significant.
    func newBrowserWindow() -> Bool {
        guard let menu = value(kAXMenuBarAttribute), CFGetTypeID(menu) == AXUIElementGetTypeID() else { return false }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            element.value(kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        for entry in children(menu as! AXUIElement) {
            for submenu in children(entry) {
                for item in children(submenu) {
                    guard item.value(kAXMenuItemCmdCharAttribute) as? String == "N",
                          item.value(kAXMenuItemCmdModifiersAttribute) as? Int == 0,
                          item.flag(kAXEnabledAttribute) else { continue }
                    return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                }
            }
        }
        return false
    }

    var windows: [AXUIElement]? { value(kAXWindowsAttribute) as? [AXUIElement] }

    var standard: Bool {
        (value(kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole && !flag(kAXModalAttribute)
    }

    var resizable: Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, kAXSizeAttribute as CFString, &settable) == .success && settable.boolValue
    }

    var blocked: Bool {
        flag("AXFullScreen") || flag(kAXModalAttribute) ||
        (value("AXSheets") as? [AXUIElement])?.isEmpty == false ||
        (value(kAXChildrenAttribute) as? [AXUIElement])?.contains {
            $0.value(kAXRoleAttribute) as? String == kAXSheetRole
        } == true
    }

    var frame: CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let point = value(kAXPositionAttribute), let size = value(kAXSizeAttribute),
              CFGetTypeID(point) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(point as! AXValue, .cgPoint, &p),
              AXValueGetValue(size as! AXValue, .cgSize, &s),
              s.width > 0, s.height > 0 else { return nil }
        return CGRect(origin: p, size: s)
    }

    func set(_ key: String, _ value: CFTypeRef) {
        AXUIElementSetAttributeValue(self, key as CFString, value)
    }

    @discardableResult
    func raise() -> Bool { AXUIElementPerformAction(self, kAXRaiseAction as CFString) == .success }

    // Move inward before growing. A window on the right can have its width
    // clamped to the remaining space if we resize it at its old origin.
    @discardableResult
    func place(_ target: CGRect) -> CGRect? {
        guard let before = frame else { return nil }
        return FramePlacement.apply(from: before, to: target, move: { point in
            var origin = point
            if let v = AXValueCreate(.cgPoint, &origin) { set(kAXPositionAttribute, v) }
        }, resize: { requested in
            var size = requested
            if let v = AXValueCreate(.cgSize, &size) { set(kAXSizeAttribute, v) }
        }, read: { self.frame })
    }
}

struct Window {
    let id: WindowID
    let ax: AXUIElement

    init?(_ element: AXUIElement) {
        guard let key = element.id else { return nil }
        id = key
        ax = element
    }

    var live: Bool { ax.id == id }

    var app: NSRunningApplication? { NSRunningApplication(processIdentifier: id.pid) }

    func restore() {
        if app?.isHidden == true { app?.unhide() }
        if ax.flag(kAXMinimizedAttribute) { ax.set(kAXMinimizedAttribute, kCFBooleanFalse) }
    }

    func focus(activate: Bool = true) {
        guard live else { return }
        ax.set(kAXMainAttribute, kCFBooleanTrue)
        ax.raise()
        if activate { app?.activate() }
    }
}

struct StackEntry {
    let id: WindowID
    let frame: CGRect

    static func visible(_ options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]) -> [StackEntry] {
        guard let rows = CGWindowListCopyWindowInfo(options, 0)
                as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard row[kCGWindowLayer as String] as? Int == 0,
                  let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                  let number = row[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return nil }
            return StackEntry(id: WindowID(pid: pid, number: number), frame: frame)
        }
    }
}

extension CGRect {
    func matches(_ target: CGRect) -> Bool {
        abs(minX - target.minX) < 1 && abs(minY - target.minY) < 1 &&
        abs(width - target.width) < 1 && abs(height - target.height) < 1
    }

    func flipped(screenHeight: CGFloat) -> CGRect {
        CGRect(x: minX, y: screenHeight - maxY, width: width, height: height)
    }
}

extension Display {
    static func screens() -> [Display] {
        let screens = NSScreen.screens
        let height = screens.first?.frame.height ?? 0
        return screens.map { Display(bounds: $0.frame.flipped(screenHeight: height),
                                     usable: $0.visibleFrame.flipped(screenHeight: height)) }
    }
}
