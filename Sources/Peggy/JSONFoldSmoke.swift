import AppKit

@MainActor
func checkJSONFolds(_ hooks: Hooks, _ check: (Bool, String) -> Void) async {
    let raw = #"""
    {
      "name": "Peggy",
      "data": {
        "title": "测试🙂 \"[{}]\"",
        "tags": [
          "tools",
          "macOS"
        ],
        "count": 2
      },
      "active": true
    }
    """#
    hooks.json.open()
    let page = hooks.json.current
    page.replace(raw)
    try? await Task.sleep(for: .milliseconds(550))
    let editor = page.editor
    guard let layout = editor.layoutManager, let container = editor.textContainer,
          let panel = hooks.json.panel, let view = panel.contentView else { exit(2) }
    let index = JSONFolds(raw)
    check(index.rows.count == 3, "ignore quoted braces and escaped quotes")
    func click(_ token: String) {
        let pos = (raw as NSString).range(of: token).location
        let glyph = layout.glyphIndexForCharacter(at: pos)
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let point = editor.convert(CGPoint(x: 48, y: editor.textContainerOrigin.y + line.midY), to: nil)
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        editor.mouseDown(with: event)
    }
    func capture(_ name: String) -> CGFloat {
        layout.ensureLayout(for: container)
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/fold-\(name).png"))
        let h = layout.usedRect(for: container).height
        print(name,h)
        return h
    }
    let full = capture("before")
    click("tags")
    let array = capture("array")
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    page.copy(page.source, to: pasteboard)
    check(pasteboard.string(forType: .string) == raw, "copy entire folded document")
    click("data")
    let object = capture("object")
    check(object < array && array < full, "collapse array and parent")
    check(page.source == raw && editor.string == raw, "source untouched")
    click("data")
    check(capture("restored") == array, "nested fold retained")
    click("tags")
    check(capture("after") == full, "expand all with gutter")
    click("{")
    check(capture("root") < object, "collapse root")
    page.replace("[1,2]")
    check(page.source == "[1,2]" && capture("edited") < object, "replace while folded")
    editor.undoManager?.undo()
    check(page.source == raw && capture("undo") == full, "undo restores actual JSON")
    check(JSONFolds(raw.replacingOccurrences(of: "\n", with: "\r\n")).counts[0] == 10, "CRLF lines")
}
