import AppKit

// The bundle URL is the drag payload System Settings accepts in its app list.
private final class AppTile: NSView, NSDraggingSource {
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        guard let bitmap = bitmapImageRepForCachingDisplay(in: bounds) else { return }
        cacheDisplay(in: bounds, to: bitmap)
        let preview = NSImage(size: bounds.size)
        preview.addRepresentation(bitmap)
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .generic]
    }
}

final class PermissionSetup: NSObject, NSWindowDelegate {
    private let enabled: () -> Void
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 318),
                                  styleMask: [.titled, .closable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
    private let guide = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 492, height: 152),
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let allow = NSButton()
    private let skip = NSButton()
    private let done = NSTextField(labelWithString: "Allowed ✓")
    private let arrow = NSImageView()
    private var timer: Timer?
    private var guiding = false
    private var trusted = false

    init(enabled: @escaping () -> Void) {
        self.enabled = enabled
        super.init()
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.title = "Lightwing Permissions"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        let root = material(window.contentView!.bounds)
        window.contentView = root
        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        image(icon, in: root, frame: NSRect(x: 268, y: 226, width: 64, height: 64))
        label("Enable Lightwing", in: root, frame: NSRect(x: 30, y: 174, width: 540, height: 34),
              font: .boldSystemFont(ofSize: 26), centered: true)
        label("Allow Accessibility so Lightwing can bring windows forward,\nresize them and arrange pairs when you use a shortcut.",
              in: root, frame: NSRect(x: 30, y: 128, width: 540, height: 40),
              secondary: true, centered: true)
        skip.isBordered = false
        skip.contentTintColor = .secondaryLabelColor
        button(skip, in: root, frame: NSRect(x: 515, y: 277, width: 65, height: 34),
               title: "Skip", action: #selector(closeSetup))
        let card = NSBox(frame: NSRect(x: 41, y: 32, width: 518, height: 80))
        card.boxType = .custom
        card.cornerRadius = 24
        card.fillColor = .controlBackgroundColor
        card.borderWidth = 1
        card.borderColor = .separatorColor
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 12
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.12)
        card.shadow = shadow
        root.addSubview(card)
        let artwork = NSWorkspace.shared.icon(forFile:
            "/System/Library/ExtensionKit/Extensions/AccessibilitySettingsExtension.appex")
        image(artwork, in: root, frame: NSRect(x: 52, y: 42, width: 60, height: 60))
        label("Accessibility", in: root, frame: NSRect(x: 125, y: 72, width: 274, height: 22),
              font: .systemFont(ofSize: 16, weight: .semibold))
        label("Focus, move and resize windows", in: root,
              frame: NSRect(x: 125, y: 51, width: 274, height: 19), secondary: true)
        button(allow, in: root, frame: NSRect(x: 411, y: 55, width: 130, height: 34),
               title: "Allow", action: #selector(openSettings))
        done.frame = NSRect(x: 408, y: 61, width: 126, height: 22)
        done.textColor = .systemGreen
        done.font = .systemFont(ofSize: 14, weight: .semibold)
        done.alignment = .right
        root.addSubview(done)
        window.center()
        buildGuide(icon)
    }

    private func material(_ rect: NSRect) -> NSVisualEffectView {
        let view = NSVisualEffectView(frame: rect)
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    private func label(_ text: String, in view: NSView, frame: NSRect,
                       font: NSFont = .systemFont(ofSize: 13),
                       secondary: Bool = false, centered: Bool = false) {
        let field = NSTextField(wrappingLabelWithString: text)
        field.frame = frame
        field.font = font
        field.textColor = secondary ? .secondaryLabelColor : .labelColor
        field.alignment = centered ? .center : .left
        view.addSubview(field)
    }

    private func image(_ icon: NSImage, in view: NSView, frame: NSRect) {
        let image = NSImageView(image: icon)
        image.imageScaling = .scaleProportionallyUpOrDown
        image.frame = frame
        view.addSubview(image)
    }

    private func button(_ control: NSButton, in view: NSView, frame: NSRect,
                        title: String, action: Selector) {
        control.bezelStyle = .rounded
        control.title = title
        control.target = self
        control.action = action
        control.frame = frame
        view.addSubview(control)
    }

    private func buildGuide(_ icon: NSImage) {
        guide.isOpaque = false
        guide.backgroundColor = .clear
        guide.hidesOnDeactivate = false
        guide.isMovable = false
        guide.level = .floating
        guide.collectionBehavior = [.moveToActiveSpace, .transient, .ignoresCycle]
        let pane = material(NSRect(x: 0, y: 0, width: 492, height: 106))
        pane.wantsLayer = true
        pane.layer?.cornerRadius = 22
        pane.layer?.masksToBounds = true
        guide.contentView?.addSubview(pane)
        let back = NSButton()
        button(back, in: pane, frame: NSRect(x: 11, y: 14, width: 40, height: 40),
               title: "", action: #selector(backToSetup))
        back.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")
        back.isBordered = false
        label("Turn on Lightwing. If it’s missing, drag it into the list above.",
              in: pane, frame: NSRect(x: 54, y: 65, width: 428, height: 22),
              font: .systemFont(ofSize: 13, weight: .medium))
        let tile = AppTile(frame: NSRect(x: 54, y: 13, width: 416, height: 44))
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 12
        tile.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
        image(icon, in: tile, frame: NSRect(x: 7, y: 4, width: 36, height: 36))
        label("Lightwing", in: tile, frame: NSRect(x: 50, y: 12, width: 230, height: 20))
        label("Drag to add", in: tile, frame: NSRect(x: 323, y: 12, width: 90, height: 20), secondary: true)
        pane.addSubview(tile)
        arrow.image = NSImage(systemSymbolName: "arrowshape.up.fill", accessibilityDescription: nil)
        arrow.symbolConfiguration = .init(pointSize: 26, weight: .bold)
        arrow.contentTintColor = .systemBlue
        arrow.frame = NSRect(x: 62, y: 109, width: 30, height: 32)
        guide.contentView?.addSubview(arrow)
    }

    func show() {
        guiding = false
        guide.orderOut(nil)
        timer?.invalidate()
        trusted = AXIsProcessTrusted()
        render()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func render() {
        allow.isHidden = trusted
        done.isHidden = !trusted
        skip.title = trusted ? "Done" : "Skip"
        skip.keyEquivalent = trusted ? "\r" : "\u{1b}"
        allow.keyEquivalent = trusted ? "" : "\r"
    }

    @objc private func closeSetup() { window.close() }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        guiding = false
        guide.orderOut(nil)
    }

    @objc private func openSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!
        guard NSWorkspace.shared.open(url) else { NSSound.beep(); return }
        guiding = true
        allow.title = "Open Settings"
        tick()
    }

    @objc private func backToSetup() { show() }

    private func tick() {
        let granted = AXIsProcessTrusted()
        if granted != trusted {
            trusted = granted
            render()
            if granted {
                window.close()
                enabled()
                return
            }
        }
        guard guiding else { return }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == "com.apple.systempreferences",
              let height = NSScreen.screens.first?.frame.height,
              let settings = StackEntry.visible().filter({ $0.id.pid == app.processIdentifier })
                .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
              settings.frame.width > guide.frame.width, settings.frame.height > 300 else {
            guide.orderOut(nil)
            return
        }
        let frame = settings.frame.flipped(screenHeight: height)
        let origin = NSPoint(x: frame.maxX - guide.frame.width - 10, y: frame.minY + 10)
        if guide.frame.origin != origin { guide.setFrameOrigin(origin) }
        if !guide.isVisible {
            guide.orderFrontRegardless()
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let bounce = CABasicAnimation(keyPath: "transform.translation.y")
                bounce.fromValue = 0
                bounce.toValue = 6
                bounce.duration = 0.48
                bounce.autoreverses = true
                bounce.repeatCount = .infinity
                arrow.wantsLayer = true
                arrow.layer?.add(bounce, forKey: "bounce")
            }
        }
    }
}
