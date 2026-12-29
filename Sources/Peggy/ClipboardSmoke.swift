import AppKit
import Carbon.HIToolbox
import PeggyCore

@MainActor
func checkClipboard(_ drawer: Drawer, hooks: Hooks) async {
    func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    func check(_ success: Bool, _ label: String) {
        print(success ? "PASS" : "FAIL", label)
        if !success { exit(1) }
    }
    func capture(_ panel: NSPanel?, _ name: String) {
        guard !ProcessInfo.processInfo.arguments.contains("--no-captures") else { return }
        guard let view = panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
    }
    let history = hooks.history
    let store = history.store
    let board = store.board
    precondition(!store.isLive && board.name != .general)
    defer { board.releaseGlobally() }
    func write(_ string: String, source: String = "local.editor") {
        board.clearContents()
        board.setString(string, forType: .string)
        store.poll(source: source)
    }
    func key(_ code: UInt16, _ text: String = "") {
        guard let window = history.panel, let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { exit(4) }
        window.sendEvent(event)
    }
    if ProcessInfo.processInfo.arguments.contains("--no-captures") {
        store.record(true)
        for i in 1...100 { write("测试剪贴板历史 · 示例记录 \(i)") }
        for _ in 0..<12 {
            history.open()
            await wait(180)
            history.close()
            await wait(120)
        }
        check(store.items.count == 100, "100 entries and 12 open-close cycles")
        store.clearHistory()
        store.record(false)
        return
    }
    write("before")
    let keyPrefs = UserDefaults(suiteName: "local.peggy.smoke.clipKeys")!
    keyPrefs.removeObject(forKey: "shortcuts.v1")
    let keys = HotKeys(defaults: keyPrefs, hooks: hooks, toggle: {})
    for id in ShortcutBindings.presets.keys { keys.assign(nil, to: id) }
    keys.start()
    let combination = Shortcut(9, Shortcut.control | Shortcut.option | Shortcut.shift)
    keys.assign(combination, to: "clipboard")
    check(keys.bindings.values["clipboard"] == combination, "register clipboard shortcut")
    var event: EventRef?
    CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyReleased), GetCurrentEventTime(), 0, &event)
    guard let event else { exit(4) }
    var id = EventHotKeyID(signature: 0x50656779, id: 1)
    SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      MemoryLayout<EventHotKeyID>.size, &id)
    let unchanged = board.changeCount
    SendEventToEventTarget(event, GetApplicationEventTarget())
    ReleaseEvent(event)
    keys.stop()
    keyPrefs.removeObject(forKey: "shortcuts.v1")
    await wait(420)
    check(history.panel != nil && board.changeCount == unchanged, "shortcut opens without copying before attaching")
    guard let initial = history.panel, let screen = initial.screen else { exit(4) }
    check(initial.styleMask.contains(.resizable) && abs(initial.frame.midX - screen.visibleFrame.midX) <= 1 &&
          abs(initial.frame.midY - screen.visibleFrame.midY) <= 1, "clipboard starts centered in usable area")
    capture(history.panel, "clipboard-empty")
    check(!store.policy.recording && store.items.isEmpty, "opt-in, no initial capture")
    history.close()
    store.record(true)
    store.poll(source: "local.editor")
    store.configure { $0.excluded.insert("local.excluded") }
    write("excluded", source: "local.excluded")
    board.clearContents()
    board.setString("private", forType: .string)
    board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
    store.poll(source: "local.editor")
    check(store.items.isEmpty, "excluded app and sensitive type")
    store.record(false, pauseFor: 0.12)
    write("paused")
    await wait(250)
    store.poll(source: "local.editor")
    check(store.policy.recording && store.items.isEmpty, "timed resume skips last paused item")
    write("整理评审反馈，确认上线时间")
    write("SELECT * FROM orders WHERE status = 'open'")
    let favorite = store.items[0]
    store.update(favorite.id) { $0.favorite = true; $0.group = "常用 SQL" }
    write("https://example.org/peggy")
    board.clearContents()
    board.writeObjects([URL(fileURLWithPath: "/tmp/开发笔记.md") as NSURL])
    store.poll(source: "com.apple.finder")
    check(store.items.first?.kind == .files, "file references")
    board.clearContents()
    board.setString("会议纪要", forType: .string)
    board.setData(Data("{\\rtf1 example}".utf8), forType: .rtf)
    store.poll(source: "local.editor")
    await wait(300)
    let rich = store.items[0]
    check(rich.format == "rtf" && store.copy(rich) && board.data(forType: .rtf) != nil, "rich text roundtrip")
    check(store.copy(rich, plain: true) && board.data(forType: .rtf) == nil, "plain text strips formatting")
    board.clearContents()
    let icon = NSImage(systemSymbolName: "rectangle.stack.fill", accessibilityDescription: nil)!
    board.setData(icon.tiffRepresentation!, forType: .tiff)
    store.poll(source: "local.editor")
    await wait(400)
    let image = store.items[0]
    check(image.kind == .image && store.image(image) != nil && store.copy(image) && board.data(forType: .tiff) != nil, "image attachment and thumbnail")
    write("#FF6B35")
    write("swift test --filter ClipboardTests")
    let count = board.changeCount
    history.open()
    await wait(500)
    capture(history.panel, "clipboard-history")
    check(history.results.count == 8 && board.changeCount == count, "open leaves clipboard unchanged")
    history.query = "常用"
    check(history.results.first?.id == favorite.id, "group search")
    history.query = ""
    key(125)
    key(49, " ")
    check(history.preview && board.changeCount == count, "navigate and preview without copy")
    key(53)
    key(53)
    check(history.panel == nil && board.changeCount == count, "escape preserves clipboard")
    history.open()
    let first = history.results.first
    write("一条新记录")
    check(history.results.first == first && history.revision != store.revision, "stable list while copying")
    history.query = "SELECT"
    key(36, "\r")
    check(history.panel == nil && board.string(forType: .string) == favorite.text, "return copies selected original")
    store.poll(source: "local.editor")
    check(store.items.count == 9, "self write does not duplicate")
    guard let toast = history.copyToast else { check(false, "copy feedback"); return }
    check(toast.isVisible && toast.ignoresMouseEvents && !toast.isKeyWindow && toast.frame.width > 50,
          "copy confirmation survives history without stealing input")
    capture(toast, "clipboard-copied")
    await wait(600)
    history.choose(rich, board: true, copyOnly: true, plain: true)
    await wait(650)
    check(history.copyToast === toast && toast.isVisible && board.string(forType: .string) == rich.text,
          "repeat tile copy reuses confirmation and resets timeout")
    await wait(650)
    check(history.copyToast == nil && !toast.isVisible, "release copy confirmation")
    store.enqueue(favorite.id)
    store.enqueue(image.id)
    store.moveUp(image.id)
    history.pasteNext()
    check(store.next?.id == image.id && store.queue.count == 2, "no target leaves queue intact")
    store.endQueue()
    history.open()
    history.settings = true
    await wait(400)
    capture(history.panel, "clipboard-settings")
    guard let clip = history.panel, let content = clip.contentView else { exit(3) }
    // NSWindow.center() positions above the midpoint. Leave room for the
    // three upward drags and two resizes so AppKit need not clamp the frame.
    guard let area = clip.screen?.visibleFrame else { exit(3) }
    clip.setFrameOrigin(CGPoint(x: (area.midX - clip.frame.width / 2).rounded(),
                                y: (area.midY - clip.frame.height / 2).rounded()))
    var y: CGFloat { clip.frame.height - 31 }
    func handle(_ x: CGFloat) -> PanelDragArea.Handle? {
        content.hitTest(CGPoint(x: x, y: y)) as? PanelDragArea.Handle
    }
    func drag(_ x: CGFloat, _ delta: CGFloat) -> Bool {
        guard let target = handle(x) else { return false }
        let before = clip.frame.origin
        func event(_ type: NSEvent.EventType, _ dx: CGFloat, _ dy: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: x + dx, y: y + dy), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: clip.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        target.mouseDown(with: event(.leftMouseDown, 0, 0))
        target.mouseDragged(with: event(.leftMouseDragged, delta, 20))
        target.mouseUp(with: event(.leftMouseUp, 0, 0))
        return clip.frame.origin == CGPoint(x: before.x + delta, y: before.y + 20)
    }
    check(drag(84, 60) && drag(300, -60), "drag clipboard settings by title and empty header")
    check(handle(clip.frame.width - 64) == nil && handle(clip.frame.width - 27) == nil, "exclude back and close controls")
    func resize(_ left: Bool, _ top: Bool, _ dx: CGFloat, _ dy: CGFloat) {
        let original = clip.frame
        let point = CGPoint(x: left ? original.minX + 9 : original.maxX - 9,
                            y: top ? original.maxY - 9 : original.minY + 9)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let p = type == .leftMouseDown ? point : CGPoint(x: point.x + dx, y: point.y + dy)
            clip.sendEvent(NSEvent.mouseEvent(with: type, location: clip.convertPoint(fromScreen: p),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: clip.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        let w = max(clip.minSize.width, original.width + (left ? -dx : dx))
        let h = max(clip.minSize.height, original.height + (top ? dy : -dy))
        check(clip.frame == CGRect(x: left ? original.maxX - w : original.minX, y: top ? original.minY : original.maxY - h,
                                   width: w, height: h), "clipboard corner keeps opposite edge fixed")
    }
    resize(false, false, 40, -20)
    resize(true, true, -20, 20)
    let moved = clip.frame
    key(53)
    await wait(200)
    check(!history.settings && clip.frame == moved, "return to history without moving panel")
    check(drag(26, 40) && handle(300) == nil, "drag history by icon without blocking search")
    resize(false, true, 20, 20)
    resize(true, false, 360, 300)
    await wait(200)
    check(clip.frame.size == ClipPanel.minimum && content.frame.size == clip.frame.size, "minimum history size protects controls")
    capture(clip, "clipboard-small")
    resize(true, false, -200, -140)
    let lastFrame = clip.frame
    history.close()
    history.open()
    await wait(200)
    check(history.panel?.frame == lastFrame, "restore moved and resized history")
    history.close()
    let saved = hooks.layout
    drawer.show()
    drawer.setPinned(true)
    await wait(300)
    drawer.beginEditing()
    drawer.editor.edit = LayoutEdit(SlotLayout([]))
    drawer.editor.openLibrary(at: 0)
    await wait(350)
    capture(drawer.panel, "clipboard-library")
    guard let panel = drawer.panel else { exit(2) }
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let point = NSPoint(x: drawer.edge == .left ? 532 : 166, y: panel.frame.height - 100)
        if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
             context: nil, eventNumber: 1, clickCount: 1, pressure: 1) { panel.sendEvent(event) }
        await wait(120)
    }
    check(drawer.editor.edit?.draft[0]?.isClipboard == true, "click clipboard in library")
    drawer.finishEditing(save: true)
    await wait(400)
    capture(drawer.panel, "clipboard-board")
    check(hooks.layout[0]?.isClipboard == true && hooks.layout.size(at: 0) == .large, "board clipboard 4x2")
    drawer.hide(immediate: true)
    drawer.applyMode(.persistent)
    drawer.hoverWidget(true, hook: .clipboard)
    await wait(450)
    capture(drawer.widgetPanel, "clipboard-hover")
    check(drawer.widgetPanel?.isKeyWindow == false, "hover preview does not take focus")
    drawer.hide(immediate: true)
    drawer.applyMode(.quick)
    drawer.show()
    drawer.beginEditing()
    drawer.editor.edit = LayoutEdit(saved)
    drawer.finishEditing(save: true)
    drawer.hide(immediate: true)
    let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let defaults = UserDefaults(suiteName: "local.peggy.smoke.clipPersistence")!
    let writer = ClipStore(defaults, board: board, directory: temp)
    writer.record(true)
    board.clearContents()
    board.setString("重启恢复", forType: .string)
    writer.poll(source: "local.editor")
    writer.update(writer.items[0].id) { $0.pinned = true; $0.favorite = true; $0.group = "示例" }
    let reader = ClipStore(defaults, board: board, directory: temp)
    check(reader.items == writer.items && reader.items.first?.group == "示例", "restore local pins, groups and original text")
    writer.record(false)
    reader.record(false)
    try? FileManager.default.removeItem(at: temp)
    defaults.removeObject(forKey: "clipboard.policy.v1")
    store.clearHistory()
    check(store.items.count == 1 && store.items.first?.group == "常用 SQL", "clear preserves favorites")
    store.remove([favorite.id])
    store.record(false)
    drawer.show()
    drawer.setPinned(true)
    await wait(350)
    drawer.beginEditing()
    drawer.editor.edit = LayoutEdit(SlotLayout([.clipboard], sizes: [0: .large]))
    drawer.finishEditing(save: true)
    await wait(420)
    capture(drawer.panel, "clipboard-start")
    guard let tilePanel = drawer.panel else { exit(2) }
    let previous = board.changeCount
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let point = NSPoint(x: 182, y: tilePanel.frame.height - 157)
        if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: tilePanel.windowNumber,
             context: nil, eventNumber: 1, clickCount: 1, pressure: 1) { tilePanel.sendEvent(event) }
        await wait(120)
    }
    check(store.policy.recording && history.panel == nil && board.changeCount == previous,
          "one click starts recording on tile without opening history")
    await wait(750)
    check(store.items.isEmpty, "timer skips previous clipboard")
    board.clearContents()
    board.setString("首次开启后的新内容", forType: .string)
    await wait(900)
    check(store.items.count == 1 && store.items.first?.text == "首次开启后的新内容", "timer captures new text without manual polling")
    store.record(false)
    store.clearHistory()
    drawer.beginEditing()
    drawer.editor.edit = LayoutEdit(saved)
    drawer.finishEditing(save: true)
    drawer.hide(immediate: true)
}
