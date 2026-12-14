import AppKit

struct Candidate {
    let id: WindowID
    let name: String
    let title: String
}

private final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var key: ((UInt16) -> Bool)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, key?(event.keyCode) == true { return }
        super.sendEvent(event)
    }
}

final class Picker: NSObject, NSWindowDelegate, NSTableViewDelegate, NSTableViewDataSource {
    private let panel = PickerPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                                    backing: .buffered, defer: false)
    private let list = NSTableView()
    private var candidates: [Candidate] = []
    private var completion: ((WindowID?) -> Void)?

    override init() {
        super.init()
        panel.level = .floating
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.title = "Choose a partner"
        let surface = NSVisualEffectView()
        surface.material = .popover
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 16
        surface.layer?.masksToBounds = true
        panel.contentView = surface

        let title = NSTextField(labelWithString: "Pair with")
        title.font = .systemFont(ofSize: 21, weight: .semibold)
        let hint = NSTextField(labelWithString: "↑ ↓  Select       ↩  Pair       Esc  Cancel")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        list.headerView = nil
        list.backgroundColor = .clear
        list.style = .sourceList
        list.rowHeight = 56
        list.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        list.addTableColumn(NSTableColumn(identifier: .init("window")))
        list.target = self
        list.action = #selector(click)
        list.delegate = self
        list.dataSource = self
        scroll.documentView = list
        for view in [title, scroll, hint] {
            view.translatesAutoresizingMaskIntoConstraints = false
            surface.addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 22),
            title.topAnchor.constraint(equalTo: surface.topAnchor, constant: 18),
            scroll.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: hint.topAnchor, constant: -12),
            hint.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            hint.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -16)
        ])
        panel.key = { [weak self] code in
            guard let self else { return false }
            switch code {
            case 53: finish(nil)
            case 36, 76: choose(list.selectedRow)
            case 125, 126:
                let row = max(0, min(candidates.count - 1, list.selectedRow + (code == 125 ? 1 : -1)))
                list.selectRowIndexes([row], byExtendingSelection: false)
                list.scrollRowToVisible(row)
            default: return false
            }
            return true
        }
    }

    func present(_ rows: [Candidate], at rect: CGRect, completion: @escaping (WindowID?) -> Void) {
        self.completion = completion
        candidates = rows
        panel.setFrame(rect.flipped(screenHeight: NSScreen.screens.first?.frame.height ?? 0), display: true)
        list.reloadData()
        list.selectRowIndexes([0], byExtendingSelection: false)
        list.scrollRowToVisible(0)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(list)
    }

    func dismiss() {
        completion = nil
        panel.orderOut(nil)
        candidates = []
    }

    private func finish(_ result: WindowID?) {
        let handler = completion
        dismiss()
        handler?(result)
    }

    func windowDidResignKey(_ notification: Notification) {
        if completion != nil { finish(nil) }
    }

    @objc private func click() { choose(list.clickedRow) }
    private func choose(_ row: Int) {
        if candidates.indices.contains(row) { finish(candidates[row].id) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { candidates.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = candidates[row]
        let icon = NSImageView()
        icon.image = NSRunningApplication(processIdentifier: item.id.pid)?.icon
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 34).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let name = NSTextField(labelWithString: item.name)
        name.font = .systemFont(ofSize: 14, weight: .medium)
        let title = NSTextField(labelWithString: item.title.isEmpty ? "Untitled" : item.title)
        title.font = .systemFont(ofSize: 12)
        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let labels = NSStackView(views: [name, title])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        let cell = NSStackView(views: [icon, labels])
        cell.spacing = 10
        cell.edgeInsets = .init(top: 4, left: 6, bottom: 4, right: 6)
        cell.toolTip = item.title
        return cell
    }
}
