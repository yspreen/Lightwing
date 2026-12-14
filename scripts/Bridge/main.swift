// Isolated test. Only our child process's nonactivating panels may be raised.
// Neither the installed Rust service nor any user's browser window is touched.
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

func child() {
    // Do not let the helper request activation during AppKit startup.
    app.setActivationPolicy(.prohibited)
    app.finishLaunching()
    let panels = (0..<3).map { index in
        let panel = NSPanel(contentRect: NSRect(x: 10, y: 90, width: 220, height: 200),
                            styleMask: [.titled, .nonactivatingPanel, .closable], backing: .buffered, defer: false)
        panel.title = "Lightwing test \(index)"
        panel.isOpaque = false
        panel.backgroundColor = .black
        panel.alphaValue = 0.01
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .normal
        panel.orderFrontRegardless()
        panel.display()
        return panel
    }
    print(panels.map { String($0.windowNumber) }.joined(separator: " "))
    fflush(stdout)
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { exit(1) }
    withExtendedLifetime(panels) {
        while let event = app.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 12), inMode: .default, dequeue: true) {
            app.sendEvent(event)
        }
    }
}

func verifyPanels() throws -> Bool {
    guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
        print("Requires a terminal with Accessibility permission.")
        return false
    }
    let child = Process(), pipe = Pipe()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--panels"]
    child.standardOutput = pipe
    try child.run()
    defer { child.terminate() }
    let output = String(data: pipe.fileHandleForReading.availableData, encoding: .utf8) ?? ""
    let ids = output.split(whereSeparator: { $0.isWhitespace }).compactMap { token in
        UInt32(token).map { WindowID(pid: child.processIdentifier, number: $0) }
    }
    guard ids.count == 3 else { return false }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front else {
        print("Foreground changed while preparing the probe. Aborting.")
        return false
    }
    let root = AXUIElement.app(child.processIdentifier)
    let windows = (root.windows ?? []).reduce(into: [WindowID: AXUIElement]()) { result, element in
        if let id = element.id, ids.contains(id) { result[id] = element }
    }
    func stack() -> [StackEntry] { StackEntry.visible().filter { ids.contains($0.id) } }
    let before = stack()
    guard before.count == 3, let agent = before.first?.id else { return false }
    guard let test = windows[agent], let original = test.frame else { return false }
    let target = original.offsetBy(dx: 8, dy: 6)
    guard test.place(target)?.matches(target) == true, test.place(original)?.matches(original) == true else {
        print("The helper did not accept a reversible frame change.")
        return false
    }
    let plan = AgentStack.repairPlan(before, agents: [agent])
    guard plan.count == 2, AgentStack.safePrefix(plan, stack: before, agents: [agent]),
          AgentStack.promote(plan, windows: windows, foreground: front) else { return false }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    let after = stack()
    let sameFocus = NSWorkspace.shared.frontmostApplication?.processIdentifier == front
    print("Isolated window order: \(before.map { $0.id.number }) -> \(after.map { $0.id.number }). Foreground unchanged: \(sameFocus).")
    return sameFocus && after.map(\.id) == Array(before.dropFirst()).map(\.id) + [agent]
}

func verifyPort(_ rustPath: String) throws -> Bool {
    let check = AgentPort { id in id == WindowID(pid: 111, number: 1) }
    let name = "local.lightwing.test." + UUID().uuidString
    guard check.start(queue: DispatchQueue(label: name), name: name) else { return false }
    let rust = Process()
    rust.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    rust.arguments = ["cargo", "test", "--offline", "--locked", "lightwing::tests::swift_receiver", "--", "--ignored", "--exact"]
    rust.currentDirectoryURL = URL(fileURLWithPath: rustPath)
    rust.environment = ProcessInfo.processInfo.environment.merging(["LIGHTWING_TEST_PORT": name]) { _, new in new }
    try rust.run()
    withExtendedLifetime(check) { rust.waitUntilExit() }
    return rust.terminationStatus == 0
}

if CommandLine.arguments[1] == "--panels" {
    child()
} else {
    guard try verifyPort(CommandLine.arguments[1]) else { exit(1) }
    print("Rust/Swift acknowledgement passed.")
    if CommandLine.arguments.contains("--check-order") {
        guard try verifyPanels() else { exit(1) }
        print("Isolated Accessibility ordering passed.")
    }
}
