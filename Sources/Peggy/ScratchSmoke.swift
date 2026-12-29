import AppKit
import PeggyCore

@MainActor
func checkScratch(_ drawer: Drawer, hooks: Hooks) async {
    func check(_ ok: Bool, _ name: String) {
        print(ok ? "PASS" : "FAIL", name)
        if !ok { exit(1) }
    }
    drawer.show()
    drawer.setPinned(true)
    drawer.beginEditing()
    drawer.editor.edit = LayoutEdit(SlotLayout([]))
    drawer.editor.openLibrary(at: 0)
    try? await Task.sleep(for: .milliseconds(780))
    guard let panel = drawer.panel else { exit(2) }
    func click(_ point: CGPoint, in panel: NSPanel) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            panel.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            try? await Task.sleep(for: .milliseconds(150))
        }
    }
    await click(CGPoint(x: drawer.edge == .left ? 470 : 105, y: panel.frame.height - 310), in: panel)
    check(drawer.editor.edit?.draft[0] == .scratch, "add from library")
    drawer.finishEditing(save: true)
    try? await Task.sleep(for: .milliseconds(400))
    let center = CGPoint(x: 54, y: panel.frame.height - 96)
    check(Hook.restore("scratch") == .scratch && ShortcutBindings.presets["scratch"]?.title == "⌃⌥N", "restore hook and shortcut")
    await click(center, in: panel)
    let pad = hooks.scratch
    guard let win = pad.panel else { print("FAIL open"); exit(1) }
    let editor = pad.editor
    check(win.isVisible && win.firstResponder === editor && editor.string.isEmpty, "open focused blank page")
    let json = #"{"status":"ready","requestId":12345678901234567890,"items":["接口联调","补充文档"]}"#
    let prefix = "周一 · 发布前检查 📝\n\n"
    let suffix = "\n\n回归时确认超时重试和网络恢复。"
    editor.insertText(prefix + json + suffix, replacementRange: editor.selectedRange())
    editor.setSelectedRange((editor.string as NSString).range(of: json))
    pad.transform({ ScratchText.json($0, pretty: true) }, error: "failed")
    let expected = ScratchText.json(json, pretty: true)!
    check(editor.string == prefix + expected + suffix && pad.count == editor.string.count, "transform only selected range")
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    pad.copy(to: board)
    check(board.string(forType: .string) == expected, "copy selection")
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    pad.copy(to: board)
    check(board.string(forType: .string) == editor.string, "copy all")
    win.toolAccessory?.toggle()
    check(win.level == .floating, "pin")
    win.toolAccessory?.toggle()
    check(win.level == .normal, "unpin")
    win.close()
    hooks.launch(.scratch)
    check(win.isVisible && editor.string == prefix + expected + suffix, "reopen keeps draft")
    editor.insertText("✓ ", replacementRange: NSRange(location: 0, length: 0))
    try? await Task.sleep(for: .milliseconds(320))
    check(editor.bounds.width > 300 && editor.bounds.height > 100, "editor size")
    let first = pad.current
    first.name = "发布前检查"
    editor.setSelectedRange(NSRange(location: 2, length: 2))
    let newKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: win.windowNumber, context: nil, characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45)!
    check(win.performKeyEquivalent(with: newKey) && pad.pages.count == 2 && pad.editor.string.isEmpty, "new page via command N")
    try? await Task.sleep(for: .milliseconds(220))
    let second = pad.current
    check(win.firstResponder === pad.editor, "new page focused")
    second.name = "接口联调"
    pad.editor.insertText("调整超时重试策略", replacementRange: pad.editor.selectedRange())
    try? await Task.sleep(for: .milliseconds(100))
    pad.create(copying: second)
    try? await Task.sleep(for: .milliseconds(180))
    check(pad.editor.string == second.editor.string, "duplicate page")
    pad.current.name = "会议速记"
    pad.editor.insertText("周四下午确认上线窗口", replacementRange: NSRange(location: 0, length: pad.editor.string.utf16.count))
    check(second.editor.string == "调整超时重试策略", "edits isolated")
    let third = pad.current
    pad.remove(third)
    check(pad.current === second && pad.pages.count == 2, "remove and select neighbor")
    pad.restore()
    check(pad.current === third && pad.editor.string == "周四下午确认上线窗口", "restore deleted page")
    pad.step(-1)
    try? await Task.sleep(for: .milliseconds(230))
    check(pad.current === first && win.firstResponder === editor, "cycle pages and focus")
    check(editor.selectedRange() == NSRange(location: 2, length: 2), "selection restored")
    let top = win.contentView!.bounds.height
    await click(CGPoint(x: 61, y: top - 89), in: win)
    check(pad.current === third && win.firstResponder === third.editor, "select page by clicking preview")
    await click(CGPoint(x: 61, y: top - 258), in: win)
    check(pad.current === first, "return to original by click")
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    win.close()
    pad.open()
    try? await Task.sleep(for: .milliseconds(300))
    check(pad.pages.count == 3 && pad.current === first, "reopen all pages")
    if let view = win.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/scratch.png"))
    }
    let original = editor.string
    pad.transform({ ScratchText.date($0) }, error: "invalid")
    check(editor.string == original && pad.message == "invalid", "invalid input preserved")
    pad.clear()
    check(editor.string.isEmpty && pad.count == 0, "clear")
    let undo = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: win.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
    check(win.performKeyEquivalent(with: undo) && editor.string == original, "undo clear")
    check(second.editor.string == "调整超时重试策略" && third.editor.string == "周四下午确认上线窗口", "undo isolated")
    for page in pad.pages { pad.remove(page) }
    check(pad.pages.count == 1 && pad.editor.string.isEmpty, "last deletion leaves blank page")
    check(Scratchpad().editor.string.isEmpty, "new session starts empty")
    win.close()
    drawer.hide(immediate: true)
}
