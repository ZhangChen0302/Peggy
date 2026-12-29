import AppKit
import PeggyCore

@MainActor
func checkQR(_ drawer: Drawer, hooks: Hooks) async {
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
    await click(CGPoint(x: drawer.edge == .left ? 532 : 168, y: panel.frame.height - 310), in: panel)
    check(drawer.editor.edit?.draft[0] == .qr, "add from library")
    drawer.finishEditing(save: true)
    try? await Task.sleep(for: .milliseconds(400))
    let center = CGPoint(x: 54, y: panel.frame.height - 96)
    check(Hook.restore("qr") == .qr && ShortcutBindings.presets["qr"]?.title == "⌃⌥Q", "restore hook and shortcut")
    await click(center, in: panel)
    let shot = hooks.screenshot
    let tool = shot.qr
    let board = shot.pasteboard
    func wait() async {
        for _ in 0..<150 {
            try? await Task.sleep(for: .milliseconds(40))
            if !tool.reading && (tool.image != nil || !tool.message.isEmpty) { return }
        }
    }
    func preview(_ name: String) async {
        try? await Task.sleep(for: .milliseconds(240))
        guard let view = tool.panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
    }
    check(tool.panel?.isVisible == true && tool.text.isEmpty, "blank QR panel")
    let url = "https://example.org/peggy?from=mac&view=board"
    let words = "你好，Peggy 👋\n第二行 & C++"
    tool.update(url)
    await wait()
    guard let image = tool.image, let other = QRCodec.generate(words) else { print("FAIL generate"); exit(2) }
    check((try? QRCodec.decode(image)) == [url] && tool.link?.absoluteString == url, "link round trip")
    check((try? QRCodec.decode(other)) == [words], "Unicode round trip")
    await preview("qr-generate")
    tool.copyImage()
    check(board.data(forType: .png) != nil, "copy PNG")
    tool.update("")
    let paste = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: tool.panel!.windowNumber, context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9)!
    check(tool.panel!.performKeyEquivalent(with: paste), "command V paste image")
    await wait()
    check(tool.text == url, "read pasted PNG")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: file) }
    try! Screenshot.save(other, at: file)
    tool.readFile(file)
    await wait()
    check(tool.text == words, "open PNG")
    board.clearContents()
    board.writeObjects([file as NSURL])
    tool.update("")
    check(tool.pasteImage(), "paste Finder file URL")
    await wait()
    check(tool.text == words, "decode file on clipboard")
    tool.copyText()
    check(board.string(forType: .string) == words, "copy decoded text")
    let change = board.changeCount
    let ctx = CGContext(data: nil, width: 1000, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 500))
    let blank = ctx.makeImage()!
    ctx.draw(image, in: CGRect(x: 10, y: 10, width: 480, height: 480))
    ctx.draw(other, in: CGRect(x: 510, y: 10, width: 480, height: 480))
    let both = ctx.makeImage()!
    tool.read(both)
    await wait()
    check(Set(tool.results) == Set([url,words]), "two QR codes")
    await preview("qr-results")
    tool.read(blank)
    await wait()
    check(tool.results.isEmpty && !tool.message.isEmpty, "no QR feedback")
    tool.read(other)
    tool.update("javascript:alert(1)")
    await wait()
    check(tool.link == nil && tool.text == "javascript:alert(1)", "ignore stale response and non-web scheme")
    tool.update(String(repeating: "长", count: 900))
    check(tool.image == nil && !tool.message.isEmpty, "oversized input")
    let rect = CGRect(x: 0, y: 0, width: 500, height: 250)
    shot.present(both, screen: drawer.screen, action: .scanQR, imageFrame: rect)
    let view = shot.canvas!
    for (i, type) in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp].enumerated() {
        let p = CGPoint(x: i == 0 ? 0 : 250, y: i == 0 ? 0 : 250)
        let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: view.window!.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        default: view.mouseUp(with: event)
        }
    }
    await wait()
    check(!shot.active && tool.results == [url], "drag selection decodes only first code")
    check(board.changeCount == change, "reading leaves clipboard alone")
    tool.panel?.close()
    check(tool.text.isEmpty && tool.results.isEmpty && tool.image == nil, "clear on close")
    drawer.hide(immediate: true)
    try? await Task.sleep(for: .seconds(2))
}
