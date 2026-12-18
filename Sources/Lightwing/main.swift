import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private lazy var updates = UpdateChecker(report: { [weak self] in self?.notice($0) },
                                             restart: { [weak self] in self?.quit() })
    private var issues: [String] = []
    private var active = false
    private var registered = false
    private lazy var agentPort = AgentPort { [weak manager = self.manager] id in
        manager?.layoutAgents(require: id) ?? false
    }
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
    private var bindings = [Binding]()
    private var padding = 12
    private lazy var config = ConfigFile { [weak self] settings in
        guard let self else { return }
        self.bindings = settings?.bindings() ?? []
        let keep = settings?.keepWindowSize ?? []
        self.manager.queue.async { self.manager.keepWindowSize = keep }
        self.setPadding(settings?.padding ?? 12)
        if self.active { self.configure() }
    }

    private func setPadding(_ value: Int) {
        padding = value
        guard active else { return }
        manager.queue.async {
            self.manager.padding = CGFloat(value)
            self.manager.layoutAgents()
        }
    }

    @objc private func openConfig() {
        do {
            _ = try config.prepare()
            if !NSWorkspace.shared.open(config.url) { notice("Could not open " + config.url.path) }
        } catch { notice(error.localizedDescription) }
    }

    @objc private func reloadConfig() {
        do {
            let created = try config.prepare()
            try config.reload()
            if created { openConfig() }
        } catch {
            notice("Could not load config. " + error.localizedDescription)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.image = MenuIcon.make()
        item.button?.toolTip = "Lightwing"
        menu.delegate = self
        item.menu = menu
        reloadConfig()
        configure()
        updates.schedule()
        if CommandLine.arguments.contains("--setup") { permissions.show() }
    }

    @objc private func configure() {
        guard AXIsProcessTrusted() else {
            shortcuts.unregister()
            registered = false
            permissions.show()
            return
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
            let initialDisplays = Display.screens()
            manager.startIndexing()
            let value = CGFloat(padding)
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            manager.queue.async {
                self.manager.displays = initialDisplays
                self.manager.padding = value
                self.manager.watchAgents()
                if let front { self.manager.activated(front) }
                if !self.manager.layoutAgents() {
                    DispatchQueue.main.async { self.notice("Agent layout could not be verified. Check the active browser sessions.") }
                }
            }
        }
        issues = shortcuts.register(bindings)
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
            self.manager.layoutAgents()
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
        _ = add("Open Config…", #selector(openConfig))
        _ = add("Reload Config", #selector(reloadConfig))
        if config.waiting { _ = add("Waiting for config…") }
        let shortcuts = NSMenu()
        for binding in bindings {
            shortcuts.addItem(withTitle: "⌥\(binding.letter)    \(binding.name)", action: nil, keyEquivalent: "")
        }
        if !config.waiting {
            add("Shortcuts").submenu = shortcuts
            _ = add("Padding…    \(padding) pt", #selector(editPadding))
        }
        menu.addItem(.separator())
        if updates.checking { _ = add("Checking for Updates…") }
        else { _ = add("Check for Updates…", #selector(checkForUpdates)) }
        _ = add("Quit Lightwing", #selector(quit))
    }

    @objc private func checkForUpdates() { updates.check(manual: true) }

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
        do {
            try Configuration.savePadding(points, to: config.url)
            setPadding(points)
        } catch {
            notice("Could not save padding. " + error.localizedDescription)
        }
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
