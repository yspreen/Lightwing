import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var issues: [String] = []
    private var active = false
    private var registered = false
    private let agentPort = AgentPort()
    private lazy var manager = Manager(picker: Picker()) { [weak self] message in
        DispatchQueue.main.async { self?.notice(message) }
    }
    private lazy var shortcuts = HotKeys { [weak self] key in
        guard let self, self.active else { return }
        guard AXIsProcessTrusted() else {
            self.configure()
            return
        }
        self.manager.shortcut(key)
    }
    private let popover = NSPopover()
    private var hide: DispatchWorkItem?
    private lazy var permissions = PermissionSetup { [weak self] in self?.configure() }
    private var config = try? Configuration.loaded.get()
    private var padding: Int {
        get { config?.padding ?? max(0, UserDefaults.standard.integer(forKey: "padding")) }
        set { UserDefaults.standard.set(newValue, forKey: "padding") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["padding": 12])
        item.button?.image = MenuIcon.make()
        item.button?.toolTip = "Lightwing"
        menu.delegate = self
        item.menu = menu
        configure()
        if CommandLine.arguments.contains("--setup") { permissions.show() }
    }

    @objc private func configure() {
        guard AXIsProcessTrusted() else {
            shortcuts.unregister()
            registered = false
            permissions.show()
            return
        }
        if case .failure = Configuration.loaded {
            notice("Invalid ~/.config/lightwing/config.json. Using built-in defaults.")
        }
        if !active {
            guard agentPort.start(queue: manager.queue) else {
                notice("Another Lightwing service owns the agent port. Quit the duplicate before retrying.")
                return
            }
            active = true
            let workspace = NSWorkspace.shared.notificationCenter
            workspace.addObserver(self, selector: #selector(launched), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
            workspace.addObserver(self, selector: #selector(activation), name: NSWorkspace.didActivateApplicationNotification, object: nil)
            workspace.addObserver(self, selector: #selector(termination), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
            workspace.addObserver(self, selector: #selector(screens), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(screens),
                                                   name: NSApplication.didChangeScreenParametersNotification, object: nil)
            screens()
            manager.startIndexing()
            let value = CGFloat(padding)
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            manager.queue.async {
                self.manager.padding = value
                if let front { self.manager.activated(front) }
                let agents = AgentSnapshot()
                if !agents.creating && !AgentStack.reconcile(agents.ids) {
                    DispatchQueue.main.async { self.notice("Agent order could not be verified. Check the active browser sessions.") }
                }
            }
        }
        issues = shortcuts.register()
        registered = true
        if !issues.isEmpty { notice("Shortcut conflict: " + issues.joined(separator: ", ") + ". Release these shortcuts, then retry.") }
    }

    @objc private func launched(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.activationPolicy == .regular else { return }
        manager.index(app.processIdentifier)
    }

    @objc private func activation(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        manager.queue.async { self.manager.activated(app.processIdentifier) }
    }

    @objc private func termination(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        manager.queue.async { self.manager.terminated(app.processIdentifier) }
    }

    @objc private func screens() {
        let displays = Display.screens()
        manager.queue.async {
            self.manager.displays = displays
            self.manager.cancelPicker()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector? = nil) -> NSMenuItem {
            let row = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            row.target = self
            return row
        }
        _ = add("Lightwing")
        _ = add("Permissions…", #selector(showPermissions))
        if AXIsProcessTrusted() && (!registered || !issues.isEmpty) {
            if !issues.isEmpty { _ = add("Unavailable: " + issues.joined(separator: ", ")) }
            _ = add(active ? "Retry Shortcuts" : "Enable Lightwing", #selector(configure))
        }
        menu.addItem(.separator())
        let shortcuts = NSMenu()
        for binding in Binding.all {
            shortcuts.addItem(withTitle: "⌥\(binding.letter)    \(binding.name)", action: nil, keyEquivalent: "")
        }
        add("Shortcuts").submenu = shortcuts
        _ = add("Padding…    \(padding) pt", #selector(editPadding))
        menu.addItem(.separator())
        _ = add("Quit Lightwing", #selector(quit))
    }

    @objc private func showPermissions() {
        if AXIsProcessTrusted(), !registered { configure() }
        permissions.show()
    }

    @objc private func editPadding() {
        let alert = NSAlert()
        alert.messageText = "Window padding"
        alert.informativeText = "Spacing in points at display edges and between paired windows. Use 0 for no gaps."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = String(padding)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let points = Int(field.stringValue), points >= 0 else {
            notice("Enter a nonnegative whole number of points.")
            return
        }
        if var settings = config {
            do {
                settings.padding = points
                try settings.save(to: Configuration.url)
                config = settings
            } catch {
                notice("Could not save padding: " + error.localizedDescription)
                return
            }
        }
        padding = points
        manager.queue.async { self.manager.padding = CGFloat(points) }
    }

    private func notice(_ message: String) {
        guard let button = item.button else { return }
        hide?.cancel()
        popover.close()
        let label = NSTextField(wrappingLabelWithString: message)
        label.frame = NSRect(x: 14, y: 12, width: 280, height: 100)
        let height = label.cell?.cellSize(forBounds: label.frame).height ?? 50
        label.frame.size.height = ceil(height) + 4
        let controller = NSViewController()
        controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 308, height: label.frame.height + 24))
        controller.view.addSubview(label)
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        let task = DispatchWorkItem { [weak self] in self?.popover.close() }
        hide = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: task)
    }

    @objc private func quit() {
        shortcuts.unregister()
        manager.queue.async {
            self.manager.cancelPicker()
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
