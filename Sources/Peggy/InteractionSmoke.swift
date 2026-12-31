import AppKit
import PeggyCore

@MainActor
func checkInteractions(_ drawers: [Drawer], _ hooks: Hooks, _ check: (Bool, String) -> Void) async {
    func wait(_ ms: Int = 250) async { try? await Task.sleep(for: .milliseconds(ms)) }
    func command(_ window: NSWindow, _ code: UInt16, _ character: String) -> Bool {
        window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: character,
            charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!)
    }
    let first = drawers[0]
    let display = first.screen
    let other = drawers.last!.screen
    let frames = drawers.map { $0.screen.frame }
    let layout = hooks.layout
    first.show()
    first.setPinned(true)
    await wait()
    first.beginEditing()
    first.editor.addHook(.canvas)
    let draft = first.editor.edit?.draft
    let panel = first.panel
    first.relocate(to: other, edge: .left, frames: frames)
    await wait()
    check(first.editor.active && first.editor.edit?.draft == draft && draft != layout, "display change keeps uncommitted layout")
    check(first.panel === panel && first.pinned && other.visibleFrame.contains(panel!.frame), "same pinned panel moves to new display")
    first.editor.undo()
    check(first.editor.edit?.draft == layout, "undo survives relocation")
    first.finishEditing(save: false)
    first.hide(immediate: true)
    first.relocate(to: display, edge: .right, frames: frames)
    first.openTodo()
    await wait()
    guard let todo = first.widgetPanel, let view = todo.contentView else { exit(2) }
    let start = CGPoint(x: 66, y: todo.frame.height - 25)
    guard let handle = view.hitTest(start) as? PanelDragArea.Handle else {
        check(false, "quick todo title hit")
        return
    }
    let before = todo.frame
    func mouse(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: todo.windowNumber,
                           context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    handle.mouseDown(with: mouse(.leftMouseDown, at: start))
    handle.mouseDragged(with: mouse(.leftMouseDragged, at: CGPoint(x: start.x + 60, y: start.y - 40)))
    handle.mouseUp(with: mouse(.leftMouseUp, at: start))
    check(todo.frame.origin == before.offsetBy(dx: 60, dy: -40).origin, "drag quick todo by header")
    guard let editor = todo.firstResponder as? NSTextView else { check(false, "todo field focused"); return }
    editor.insertText("新建待办", replacementRange: editor.selectedRange())
    check(command(todo, 0, "a") && editor.selectedRange().length == 4, "select all in quick todo")
    first.relocate(to: other, edge: .top, frames: frames)
    drawers.last?.openTodo()
    check(first.widgetPanel === todo && editor.string == "新建待办" && WindowList.current.filter { $0.peggyLabel == "快速待办" }.count == 1, "reopen across screens keeps draft in a single panel")
    check(command(todo, 13, "w") && first.widgetPanel == nil, "command W closes quick todo")
    hooks.history.open()
    await wait()
    guard let clip = hooks.history.panel else { exit(3) }
    let lost = NSPoint(x: frames.map(\.maxX).max()! + 2000, y: 2000)
    clip.setFrameOrigin(lost)
    hooks.history.open()
    check(NSScreen.screens.contains { $0.visibleFrame.contains(clip.frame) }, "recall off-screen clipboard")
    check(command(clip, 13, "w") && hooks.history.panel == nil, "command W closes clipboard")
    hooks.scratch.open()
    await wait()
    guard let pad = hooks.scratch.panel else { exit(4) }
    let sheet = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    pad.beginSheet(sheet) { _ in }
    await wait()
    _ = command(pad, 13, "w")
    check(pad.isVisible && pad.attachedSheet === sheet, "command W does not close sheet parent")
    pad.endSheet(sheet)
    await wait(450)
    pad.close()
}

@MainActor
func checkHints(_ check: (Bool, String) -> Void) async {
    let screen = NSScreen.main!.visibleFrame.insetBy(dx: 4, dy: 4)
    let small = CGRect(x: -310, y: -80, width: 298, height: 420)
    let cases = [
        ("search", "查找字段或 JSONPath ⌘F"),
        ("map", "上一个匹配项 ⇧⌘G"),
        ("path", "/Users/demo/Documents/" + String(repeating: "项目资料📁/", count: 8) + "验收报告.pdf"),
        ("long", String(repeating: "PeggyText", count: 16) + " ⌃⌥S"),
        ("lines", "拖动窗口，双击恢复自动大小\n按 Esc 关闭")
    ]
    for (name, text) in cases {
        let narrow = HintBubble(text: text, area: small)
        for x in [small.minX, small.maxX] {
            for y in [small.minY, small.maxY] {
                check(small.contains(narrow.placement(at: CGPoint(x: x, y: y))), "hint fits at edge " + name)
            }
        }
        let bubble = HintBubble(text: text, area: screen)
        let panel = bubble.makePanel(at: CGPoint(x: screen.midX, y: screen.midY), above: .normal)
        panel.appearance = NSAppearance(named: name == "path" ? .aqua : .darkAqua)
        panel.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(100))
        panel.display()
        let label = bubble.label
        let layout = label.layoutManager!, container = label.textContainer!
        layout.ensureLayout(for: container)
        let chars = layout.characterRange(forGlyphRange: layout.glyphRange(for: container), actualGlyphRange: nil)
        check(chars.length == text.utf16.count && label.bounds.contains(layout.usedRect(for: container))
              && bubble.bounds.contains(label.frame), "full label " + name)
        check((bubble.bounds.height > 28) == (name != "search" && name != "map"), "hint wrapping " + name)
        check(panel.ignoresMouseEvents && !panel.isKeyWindow, "noninteractive " + name)
        let rep = bubble.bitmapImageRepForCachingDisplay(in: bubble.bounds)!
        bubble.cacheDisplay(in: bubble.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/hint-\(name).png"))
        panel.orderOut(nil)
    }
}
