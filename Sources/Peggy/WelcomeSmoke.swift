import AppKit
import PeggyCore

@MainActor
func checkWelcome(_ drawer: Drawer, _ hooks: Hooks, _ settings: BoardSettings, _ check: (Bool, String) -> Void) async {
    func wait() async { try? await Task.sleep(for: .milliseconds(330)) }
    await wait()
    guard let window = NSApp.windows.compactMap({ $0 as? BoardSettingsWindow }).first,
          let content = window.contentView else { exit(2) }
    check(window.isVisible && window.route.guide == 0, "new user sees welcome")
    let domain = "local.peggy.check." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    check(WelcomePlan.isNew(defaults), "clean preferences")
    defaults.set(true, forKey: "shortcuts.ocrAdded")
    check(!WelcomePlan.isNew(defaults), "legacy shortcut migration suppresses welcome")
    let old = Hooks(defaults)
    old.place(.canvas, onBoard: true)
    old.setQuick(.canvas, enabled: true)
    old.setEnabled(.todo, false)
    defaults.set(true, forKey: WelcomePlan.flag)
    let saved = old.layout
    let originalQuick = old.quickIDs
    let existing = BoardSettings(defaults)
    var plan = WelcomePlan(old, existing)
    check(plan.selected.isEmpty, "replay starts with no additions")
    plan.selected = WelcomePlan.Preset.office.pegs
    plan.apply(old, existing)
    check(saved.slots.indices.allSatisfy { old.layout[$0] == saved[$0] } && old.quickIDs == originalQuick, "replay preserves existing positions and shortcuts")
    check(!old.items.contains(.todo) && !old.enabled(.todo), "no disabled tools reactivated")
    let store = hooks.history.store
    let permissions = PermissionList(store: store, selected: [.ocr], clipboardEnabled: true)
    check(permissions.capture && !permissions.clipboard && !permissions.accessibility && !permissions.reminders, "OCR asks for screen only")
    let office = PermissionList(store: store, selected: Set(WelcomePlan.Preset.office.pegs), clipboardEnabled: true)
    check(office.capture && office.clipboard && office.accessibility && office.reminders, "office permissions")
    let initial = hooks.layout
    func click(_ x: CGFloat, _ y: CGFloat, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(60))
        }
        await wait()
    }
    if ProcessInfo.processInfo.arguments.contains("--skip-guide") {
        await click(56, 32, in: window)
        check(!window.isVisible && hooks.defaults.bool(forKey: WelcomePlan.flag), "skip closes first launch and persists")
        check(hooks.layout == initial && !store.policy.recording, "skip leaves original board and recording unchanged")
        return
    }
    for step in 0...4 {
        check(window.route.guide == step, "welcome step " + String(step))
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { exit(3) }
        content.cacheDisplay(in: content.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/welcome-\(step).png"))
        check(hooks.layout == initial && !store.policy.recording, "no implicit changes")
        await click(content.bounds.width - 60, 32, in: window)
    }
    check(!window.isVisible && hooks.defaults.bool(forKey: WelcomePlan.flag), "finish and persist")
    check(WelcomePlan.Preset.office.pegs.allSatisfy { hooks.items.contains($0.hooks[0]) } && !store.policy.recording, "office layout and recording off")
    check(drawer.expanded || NSApp.windows.contains { $0.isVisible && $0 is NSPanel }, "open actual drawer")
    hooks.managePegs()
    await wait()
    guard let replay = NSApp.windows.compactMap({ $0 as? BoardSettingsWindow }).first(where: { $0.isVisible }) else { exit(4) }
    replay.route.page = .general
    await wait()
    guard let view = replay.contentView else { exit(5) }
    await click(view.bounds.width - 88, view.bounds.height - 127, in: replay)
    check(replay.route.guide == 0, "reopen welcome from general")
    replay.setContentSize(NSSize(width: 750, height: 490))
    replay.route.guide = 3
    await wait()
    check(view.bounds.width == 750 && view.bounds.height == 490, "permissions at minimum size")
    if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/welcome-small.png"))
    }
    let placed = hooks.layout
    await click(56, 32, in: replay)
    check(replay.isVisible && replay.route.guide == nil && hooks.layout == placed, "skip from settings returns unchanged")
}
