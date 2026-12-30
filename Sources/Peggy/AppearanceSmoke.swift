import AppKit
import PeggyCore

@MainActor
func checkAppearance(_ drawer: Drawer, _ hooks: Hooks, _ settings: BoardSettings, _ check: (Bool, String) -> Void) async throws {
    func wait() async { try? await Task.sleep(for: .milliseconds(420)) }
    func capture(_ panel: NSWindow, _ name: String) throws -> Data {
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileReadUnknown) }
        view.cacheDisplay(in: view.bounds, to: rep)
        let data = rep.representation(using: .png, properties: [:])!
        try data.write(to: URL(fileURLWithPath: ".build/look-" + name + ".png"))
        return data
    }
    let style = Appearance.shared
    defer { style.look = Look() }
    check(style.look == Look() && NSApp.appearance == nil, "fresh follows system")
    hooks.managePegs()
    guard let window = NSApp.windows.compactMap({ $0 as? BoardSettingsWindow }).first else { exit(2) }
    window.route.page = .appearance
    let tools = [Hook.screenshot(.screenshot), .diff, .json, .scratch, .canvas, .screenshot(.pickColor),
                 .screenshot(.ocr), .qr, .translate, .screenshot(.liveInk), .awake, .typeTranslation]
    check(Set(tools.map(\.toolTint)).count == 11, "distinct tool colors with shared translation family")
    check(Peg.allCases.allSatisfy { peg in peg.hooks.allSatisfy { $0.toolTint == peg.tint } }, "all hook variants use owner color")
    let colors = tools.map(\.toolTint)
    hooks.save(SlotLayout(tools))
    hooks.place(.clipboard, onBoard: true)
    hooks.place(.todo, onBoard: true)
    drawer.applyMode(.persistent)
    await wait()
    guard let strip = drawer.bar else { exit(4) }
    _ = try capture(strip, "quick")
    check(strip.frame.size == QuickBar.size(count: hooks.quickItems.count,
        vertical: strip.frame.width == 56, visible: drawer.screen.visibleFrame.size), "quick bar fitted to its tools")
    drawer.applyMode(.board)
    let top = Drawer(screen: drawer.screen, edge: .top, hooks: hooks, neighbors: [])
    top.applyMode(.persistent)
    await wait()
    guard let horizontal = top.bar else { exit(4) }
    _ = try capture(horizontal, "quick-top")
    check(horizontal.frame.size == QuickBar.size(count: hooks.quickItems.count,
        vertical: false, visible: drawer.screen.visibleFrame.size), "horizontal quick bar fitted to its tools")
    top.hide(immediate: true)
    drawer.show()
    drawer.setPinned(true)
    hooks.history.open()
    guard let board = drawer.panel, let clip = hooks.history.panel else { exit(3) }
    style.look.mode = .light
    await wait()
    let light = try capture(board, "light-board")
    _ = try capture(window, "light")
    _ = try capture(clip, "light-clip")
    check(board.effectiveAppearance.bestMatch(from: [.aqua,.darkAqua]) == .aqua, "light board")
    style.look.mode = .dark
    await wait()
    let dark = try capture(board, "dark-board")
    check(light != dark && [window, board, clip].allSatisfy { $0.effectiveAppearance.bestMatch(from: [.aqua,.darkAqua]) == .darkAqua }, "open settings, clipboard and drawer change together")
    style.look.accent = .teal
    await wait()
    check(tools.map(\.toolTint) == colors, "accent change preserves tool colors")
    let themed = try capture(board, "teal-board")
    check(themed != dark, "live accent changes drawer")
    style.look.surface = .tinted
    style.look.dots = 12
    style.look.transparency = 35
    await wait()
    let tinted = try capture(board, "tinted-board")
    check(themed != tinted && drawer.panel === board && drawer.pinned, "live finish keeps pinned window")
    _ = try capture(window, "dark")
    _ = try capture(clip, "dark-clip")
    hooks.history.settings = true
    await wait()
    _ = try capture(clip, "dark-clip-settings")
    hooks.history.close()
    drawer.beginEditing()
    drawer.editor.openLibrary(at: 0)
    await wait()
    _ = try capture(board, "dark-library")
    drawer.finishEditing(save: false)
    let saved = style.look
    check(Appearance.saved(hooks.defaults) == saved, "persist appearance")
    let keys = HotKeys(defaults: hooks.defaults, hooks: hooks) {}
    let backup = SettingsBackup(hooks, settings, keys)
    let data = try JSONEncoder().encode(backup)
    let decoded = try JSONDecoder().decode(SettingsBackup.self, from: data)
    check(decoded.appearance == saved, "backup contains style")
    var dict = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    dict.removeValue(forKey: "appearance")
    let legacy = try JSONDecoder().decode(SettingsBackup.self, from: JSONSerialization.data(withJSONObject: dict))
    check(legacy.appearance == nil, "legacy config decodes without style")
    var bad = saved
    bad.transparency = 101
    dict["appearance"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(bad))
    let invalid = try JSONDecoder().decode(SettingsBackup.self, from: JSONSerialization.data(withJSONObject: dict))
    check((try? invalid.preview(hooks, keys)) == nil, "reject invalid transparency")
    let previous = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: previous) }
    try legacy.apply(hooks, settings, keys, previous: previous)
    check(style.look == saved, "legacy import keeps appearance")
    style.look = Look()
    try decoded.apply(hooks, settings, keys, previous: previous)
    check(style.look == saved, "import applies saved look")
    try SettingsBackup.read(previous).apply(hooks, settings, keys, previous: previous)
    check(NSApp.appearance == nil && Appearance.saved(hooks.defaults) == Look(), "reset to system")
}
