import AppKit
import PeggyCore

@MainActor
func checkAwake(_ drawer: Drawer, hooks: Hooks) async {
    func check(_ ok: Bool, _ name: String) {
        print(ok ? "PASS" : "FAIL", name)
        if !ok { exit(1) }
    }
    func assertions() -> [String] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        process.standardOutput = pipe
        try! process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        check(process.terminationStatus == 0, "read power assertions")
        return output.components(separatedBy: "\n").filter { $0.contains("pid \(getpid())(") && $0.contains("PreventUserIdle") }
    }
    let pref = UserDefaults(suiteName: "local.peggy.smoke")!
    let awake = hooks.awake
    check(!awake.active && assertions().isEmpty, "off at launch")
    check(Hook.restore("awake") == .awake && ShortcutBindings.presets["awake"]?.title == "⌃⌥K", "restore hook and shortcut")
    if awake.display { awake.changeDisplay() }
    drawer.show()
    drawer.setPinned(true)
    drawer.beginEditing()
    drawer.editor.edit = LayoutEdit(SlotLayout([]))
    drawer.editor.openLibrary(at: 0)
    try? await Task.sleep(for: .milliseconds(500))
    guard let panel = drawer.panel else { exit(2) }
    func click(_ point: CGPoint) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            panel.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            try? await Task.sleep(for: .milliseconds(150))
        }
    }
    await click(CGPoint(x: drawer.edge == .left ? 532 : 168, y: panel.frame.height - 274))
    check(drawer.editor.edit?.draft[0] == .awake, "add from library")
    drawer.finishEditing(save: true)
    try? await Task.sleep(for: .milliseconds(400))
    let center = CGPoint(x: 54, y: panel.frame.height - 96)
    await click(center)
    check(awake.active, "click cup to enable")
    await click(center)
    check(!awake.active, "click cup to disable")
    awake.start(60)
    try? await Task.sleep(for: .milliseconds(450))
    check(awake.active && awake.remaining == "60 分钟" && assertions().first?.contains("PreventUserIdleSystemSleep") == true, "allow display sleep")
    let end = awake.deadline
    awake.changeDisplay()
    let running = assertions()
    check(running.count == 1 && running[0].contains("PreventUserIdleDisplaySleep") && awake.deadline == end, "switch without extending")
    if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/awake.png"))
    }
    hooks.remove(.awake)
    check(awake.active && !hooks.items.contains(.awake), "detaching keeps timer")
    hooks.launch(.awake)
    check(!awake.active && assertions().isEmpty, "manual stop")
    awake.changeDisplay()
    awake.start(0)
    check(awake.active && awake.deadline == nil && assertions().count == 1, "until stopped")
    awake.install(until: .now.advanced(by: .milliseconds(300)), display: false)
    awake.start(15)
    try? await Task.sleep(for: .milliseconds(550))
    check(awake.active && assertions().count == 1, "old timer cannot stop replacement")
    let restored = Awake(pref)
    check(restored.minutes == 15 && !restored.active, "only preferences persist")
    awake.stop()
    awake.resumeForUpdate("0")
    check(!awake.active, "expired update does not restart")
    awake.resumeForUpdate(String(Date().timeIntervalSince1970 + 1))
    check(awake.active && awake.minutes == 15 && awake.deadline != nil, "update keeps original expiry and preset")
    try? await Task.sleep(for: .milliseconds(1300))
    check(!awake.active && assertions().isEmpty, "automatic release")
    drawer.hide(immediate: true)
}
