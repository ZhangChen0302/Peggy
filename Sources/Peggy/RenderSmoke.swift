import AppKit
import PeggyCore

// Inspect only the test window's content, never the desktop or its title bar.
@MainActor
private func renderedPixels(_ window: NSWindow) -> [UInt8]? {
    guard window.isVisible, !window.isMiniaturized, window.screen != nil,
          let view = window.contentView, view.window === window, !view.isHiddenOrHasHiddenAncestor,
          view.bounds.width > 0, view.bounds.height > 0 else { return nil }
    view.layoutSubtreeIfNeeded()
    view.needsDisplay = true
    window.display()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let image = rep.cgImage else { return nil }
    // Normalize Retina and non-Retina frames and release the full bitmap before the next pass.
    let w = 320, h = 200
    var bytes = [UInt8](repeating: 0, count: w*h*4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return true
    }
    guard drawn, (0..<4).contains(where: { channel in
        let values = stride(from: channel, to: bytes.count, by: 4).lazy.map { bytes[$0] }
        return Int(values.max() ?? 0) - Int(values.min() ?? 0) > 12
    }) else { return nil }
    return bytes
}

@MainActor
func checkRendering(_ drawer: Drawer, hooks: Hooks) async {
    func fail(_ reason: String) -> Never { print("FAIL render", reason); exit(1) }
    func verify(_ name: String, _ window: NSWindow?, change: (() -> Void)? = nil) async {
        guard let window else { fail(name + " missing window") }
        func frame(_ phase: String, differentFrom prior: [UInt8]? = nil) async -> [UInt8] {
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(100))
                if let bytes = autoreleasepool(invoking: { renderedPixels(window) }), bytes != prior { return bytes }
            }
            fail(name + " missing, blank or unchanged " + phase)
        }
        let before = await frame("first frame")
        if let change { change() }
        else {
            guard window.styleMask.contains(.resizable) else { fail(name + " needs a redraw action") }
            var size = window.frame.size
            size.width += size.width > window.minSize.width + 100 ? -80 : 80
            window.setFrame(CGRect(origin: window.frame.origin, size: size), display: true)
        }
        try? await Task.sleep(for: .milliseconds(200))
        _ = await frame("redraw", differentFrom: before)
        print("PASS render", name, "first frame and redraw")
        fflush(stdout)
    }

    let dark = ProcessInfo.processInfo.arguments.contains("--dark-appearance")
    Appearance.shared.look = Look(mode: dark ? .dark : .light)
    print("Render checks", dark ? "dark" : "light")
    // A visible window with no content must not pass just because its chrome drew.
    let blank = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 240, height: 120),
                        styleMask: [.titled], backing: .buffered, defer: false)
    blank.isReleasedWhenClosed = false
    blank.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 240, height: 120))
    blank.center()
    blank.orderFrontRegardless()
    guard blank.isVisible, renderedPixels(blank) == nil else { fail("blank window accepted") }
    blank.close()
    print("PASS reject blank content")

    let shot = hooks.screenshot
    let screen = drawer.screen
    let bounds = CGRect(origin: .zero, size: screen.frame.size)
    guard shot.pasteboard.name != .general, hooks.history.store.board.name != .general,
          let ctx = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { fail("isolated fixtures") }
    ctx.setFillColor(gray: 0.8, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
    guard let image = ctx.makeImage() else { fail("fixture image") }
    hooks.managePegs()
    let settings = NSApp.windows.compactMap { $0 as? BoardSettingsWindow }.first
    await verify("设置", settings) { settings?.route.page = .appearance }
    settings?.close()

    // Exhaustive switch: a new peg must supply its own safe launch and redraw path.
    for peg in Peg.allCases {
        let name = peg.title
        print("Rendering", name)
        fflush(stdout)
        let window: NSWindow?
        switch peg {
        case .screenshot:
            shot.present(image, screen: screen, initial: bounds.insetBy(dx: 100, dy: 100))
            let canvas = shot.canvas
            canvas?.window?.orderFrontRegardless()
            await verify(name, canvas?.window) { canvas?.setSelection(bounds.insetBy(dx: 180, dy: 160)) }
            shot.cancel()
            continue
        case .liveInk:
            shot.showLive(on: screen)
            guard let canvas = shot.canvas, let overlay = canvas.window else { fail(name) }
            overlay.orderFrontRegardless()
            canvas.liveBar.window?.orderFrontRegardless()
            func stroke(_ y: CGFloat) {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
                    let point = CGPoint(x: bounds.width * (type == .leftMouseDown ? 0.25 : 0.75), y: y)
                    guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                        windowNumber: overlay.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
                    else { fail(name) }
                    switch type {
                    case .leftMouseDown: canvas.mouseDown(with: event)
                    case .leftMouseDragged: canvas.mouseDragged(with: event)
                    default: canvas.mouseUp(with: event)
                    }
                }
            }
            stroke(bounds.midY)
            await verify(name, overlay) { stroke(bounds.midY + 90) }
            shot.cancel()
            continue
        case .pickColor:
            for action in [ShotAction.pickColor, .pickSeries] {
                shot.present(image, screen: screen, action: action)
                guard let picker = shot.sampler else { fail(name) }
                picker.move(to: CGPoint(x: 20, y: 20))
                picker.window?.orderFrontRegardless()
                await verify(action.title, picker.window) { picker.move(to: CGPoint(x: bounds.midX, y: bounds.midY)) }
                shot.cancel()
            }
            shot.colors.open()
            window = shot.colors.panel
        case .ocr:
            shot.reader.open(image, [CapturedLine(text: "Peggy 示例", box: CGRect(x: 0.1, y: 0.4, width: 0.7, height: 0.2))],
                             screen: screen, protectedClipboard: false)
            window = shot.reader.review
        case .canvas: hooks.canvas.open(); window = hooks.canvas.window
        case .scratch: hooks.scratch.open(); window = hooks.scratch.panel
        case .shelf: hooks.shelf.open(); window = hooks.shelf.panel
        case .qr:
            shot.qr.open()
            await verify(name, shot.qr.panel) { shot.qr.update("Peggy render check") }
            shot.qr.panel?.close()
            continue
        case .diff: hooks.diff.open("Peggy"); window = hooks.diff.panel
        case .json: hooks.json.open(#"{"title":"Peggy"}"#); window = hooks.json.panel
        case .clipboard: hooks.history.open(); window = hooks.history.panel
        case .translation:
            hooks.launch(.typeTranslation)
            let entry = hooks.translator.last
            await verify(name, entry) { entry?.model.expanded.toggle() }
            entry?.close()
            continue
        case .todo:
            drawer.openTodo()
            await verify(name, drawer.widgetPanel) {
                guard let field = drawer.widgetPanel?.firstResponder as? NSTextView else { fail(name) }
                field.insertText("Peggy 示例待办", replacementRange: field.selectedRange())
            }
            drawer.closeWidget()
            continue
        case .awake:
            hooks.save(SlotLayout([.awake]))
            drawer.show()
            drawer.setPinned(true)
            await verify(name, drawer.panel) { drawer.beginEditing() }
            drawer.finishEditing(save: false)
            drawer.setPinned(false)
            drawer.hide(immediate: true)
            continue
        }
        await verify(peg == .pickColor ? "取色 · 色板" : name, window)
        window?.close()
    }
}
