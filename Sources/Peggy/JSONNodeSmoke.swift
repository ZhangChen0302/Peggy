import AppKit

@MainActor
func checkNodeEditor(_ hooks: Hooks, _ check: (Bool, String) -> Void) async {
    func settle() async { try? await Task.sleep(for: .milliseconds(350)) }
    let tool = hooks.json
    tool.open()
    let page = tool.current
    let long = (1...60).map { "第 \($0) 段  ·  测试长文本、自动换行与多行编辑。 JSON node editor" }.joined(separator: "\n")
    let data = try! JSONEncoder().encode(["content": long, "role": "assistant"])
    let raw = String(decoding: data, as: UTF8.self)
    page.replace(raw)
    await settle()
    page.render()
    await settle()
    guard let session = page.map, let parent = tool.panel,
          let shortID = session.tree.nodes.first(where: { $0.key == "role" })?.id,
          let longID = session.tree.nodes.first(where: { $0.key == "content" })?.id else { exit(2) }
    session.beginEdit(shortID)
    await settle()
    guard let short = session.editorPanel else { exit(3) }
    let initial = short.frame.size
    check(short.isVisible && short.parent === parent && short.isMovable && short.styleMask.contains(.resizable), "movable resizable child")
    short.close()
    await settle()
    check(session.editing == nil && page.source == raw && short.parent == nil, "close cancels edit")
    session.beginEdit(longID)
    await settle()
    guard let panel = session.editorPanel, let view = panel.contentView else { exit(4) }
    check(panel.frame.width > initial.width && panel.frame.height > initial.height, "long value adapts on open")
    check(panel.screen?.visibleFrame.contains(panel.frame) == true, "fits display")
    func capture(_ name: String) {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(6) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/json-node-\(name).png"))
    }
    capture("edit")
    guard let text = panel.firstResponder as? NSTextView else { check(false, "text focus"); return }
    check(text.string == long && text.enclosingScrollView != nil, "scrollable text receives initial focus")
    let target = panel.frame.origin.applying(CGAffineTransform(translationX: 12, y: 14))
    panel.setFrameOrigin(target)
    check(panel.frame.origin == target, "move child independently")
    panel.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification))
    panel.setContentSize(panel.contentMinSize)
    await settle()
    capture("min")
    check(view.frame.width == panel.contentMinSize.width && panel.draft.value.text == long, "resize keeps full text")
    text.insertText("追加文字", replacementRange: NSRange(location: long.utf16.count, length: 0))
    await settle()
    check(view.frame.size == panel.contentMinSize && panel.draft.value.text.hasSuffix("追加文字"), "user resize wins while editing")
    panel.fit(requested: true)
    await settle()
    check(panel.frame.height > initial.height, "fit after resize")
    panel.draft.value.text = "第一行\n第二行"
    tool.add()
    await settle()
    check(!panel.isVisible, "switch tabs hides child")
    tool.index = 0
    await settle()
    guard let restored = session.editorPanel else { exit(5) }
    check(restored.isVisible && restored.draft.value.text == "第一行\n第二行", "restore draft after tab switch")
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
        windowNumber: restored.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
        isARepeat: false, keyCode: 36)!
    check(restored.performKeyEquivalent(with: event), "command return handled")
    await settle()
    check(session.editing == nil && !restored.isVisible && session.tree.edit(longID).text == "第一行\n第二行", "multiline saved")
    session.undo(page)
    check(page.source == raw, "undo after editing")
    session.beginEdit(longID)
    await settle()
    parent.close()
    await settle()
    check(session.editorPanel?.isVisible != true, "parent close hides child")
}
