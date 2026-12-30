import AppKit
import SwiftUI
import PeggyCore

// Synthetic pixels and private pasteboard only. Never trigger screen recording during tests.
@MainActor
func checkScreenshot(_ drawer: Drawer, hooks: Hooks, sample: (String) -> Void = { _ in }) async {
    func check(_ ok: Bool, _ message: String) {
        print(ok ? "PASS" : "FAIL", message)
        if !ok { exit(1) }
    }
    drawer.show()
    drawer.setPinned(true)
    try? await Task.sleep(for: .milliseconds(300))
    drawer.beginEditing()
    drawer.editor.edit = LayoutEdit(SlotLayout([]))
    drawer.editor.openLibrary(at: 0)
    try? await Task.sleep(for: .milliseconds(350))
    guard let panel = drawer.panel else { exit(2) }
    let capturePolicy = CaptureWindows(windows: NSApp.windows)
    let drawerID = CGWindowID(panel.windowNumber)
    check(capturePolicy.excluded.isEmpty && capturePolicy.canSnap(drawerID, layer: panel.level.rawValue),
          "ordinary screenshot includes drawer and snaps to it")
    let control = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 36, height: 32),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let special = CaptureWindows(windows: NSApp.windows, excluding: [control])
    check(special.excluded == [CGWindowID(control.windowNumber)] && special.canSnap(drawerID, layer: panel.level.rawValue),
          "only controls belonging to the current capture are excluded")
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let point = NSPoint(x: drawer.edge == .left ? 532 : 166, y: panel.frame.height - 130)
        if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1) { panel.sendEvent(event) }
        try? await Task.sleep(for: .milliseconds(120))
    }
    check(drawer.editor.edit?.draft[0] == .canvas, "add standalone board from library")
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        drawer.editor.undo()
        drawer.editor.openLibrary(at: 0)
        try? await Task.sleep(for: .milliseconds(300))
        if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/extras-library.png"))
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let point = NSPoint(x: (drawer.edge == .left ? 364 : 0) + 62, y: panel.frame.height - 346)
            panel.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            try? await Task.sleep(for: .milliseconds(140))
        }
        check(drawer.editor.edit?.draft[0]?.shotAction == .liveInk, "add live ink from library")
    }
    let colorTest = ProcessInfo.processInfo.arguments.contains("--color-only")
    if colorTest || ProcessInfo.processInfo.arguments.contains("--ocr-only") {
        drawer.editor.undo()
        drawer.editor.openLibrary(at: 0)
        try? await Task.sleep(for: .milliseconds(200))
        if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/ocr-library.png"))
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let point = NSPoint(x: drawer.edge == .left ? 426 : 62, y: panel.frame.height - (colorTest ? 238 : 202))
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            panel.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(120))
        }
        check(drawer.editor.edit?.draft[0]?.shotAction == (colorTest ? .pickColor : .ocr), "add requested tool to preferred slot")
    }
    drawer.finishEditing(save: false)
    drawer.setPinned(false)
    drawer.hide(immediate: true)
    let screen = drawer.screen
    if ProcessInfo.processInfo.arguments.contains("--dark-appearance") {
        Appearance.shared.look = Look(mode: .dark, accent: .violet)
    }
    let controller = hooks.screenshot
    sample("MEM library closed")
    let board = controller.pasteboard
    precondition(board.name != .general)
    defer { board.releaseGlobally() }
    board.clearContents()
    board.setString("Peggy fixture", forType: .string)
    var original = board.changeCount
    let size = screen.frame.size
    let rect = CGRect(x: (size.width / 2 - 330).rounded(), y: (size.height / 2 - 140).rounded(), width: 660, height: 280)
    let ctx = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: 2, y: 2)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSColor(white: 0.91, alpha: 1).setFill()
    CGRect(origin: .zero, size: size).fill()
    NSColor.white.setFill()
    NSBezierPath(roundedRect: rect.insetBy(dx: -36, dy: -38), xRadius: 16, yRadius: 16).fill()
    ctx.translateBy(x: rect.minX, y: rect.minY)
    func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ color: NSColor = .darkGray, _ font: CGFloat = 16) {
        (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: font, weight: .medium), .foregroundColor: color])
    }
    label("API  /  请求详情", 22, 230, .black, 19)
    label("GET   /v1/orders/summary", 22, 177, .systemBlue)
    label("502 Bad Gateway", 390, 177, .systemRed)
    label("User ID     demo-0921-8816", 22, 124)
    label("Duration    3000 ms", 22, 82)
    label("Upstream connection timed out.", 22, 32)
    NSColor.red.setFill()
    CGRect(x: 0, y: 270, width: 10, height: 10).fill()
    NSColor.blue.setFill()
    CGRect(x: 0, y: 0, width: 10, height: 10).fill()
    NSGraphicsContext.restoreGraphicsState()
    let image = ctx.makeImage()!
    func open(_ action: ShotAction = .screenshot) -> ShotCanvas {
        controller.present(image, screen: screen, action: action)
        return controller.canvas!
    }
    func drag(_ view: ShotCanvas, _ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat, flags: NSEvent.ModifierFlags = []) {
        for (i, type) in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp].enumerated() {
            let p = CGPoint(x: rect.minX + (i == 0 ? x : endX), y: rect.minY + (i == 0 ? y : endY))
            let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: view.window!.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
    }
    func key(_ view: ShotCanvas, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window!.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        view.keyDown(with: e)
    }
    func openPaletteSample(_ canvas: ShotCanvas, name: String = "ink-palette") -> Bool {
        if name == "ink-palette" { canvas.showColors() } else { canvas.showWidths() }
        defer { canvas.ink.close() }
        guard let view = canvas.ink.panel?.contentView else { return false }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
        if name != "ink-palette" { return view.bounds.width >= 200 && view.bounds.height > 180 }
        return view.bounds.width >= 260 && view.bounds.height > 300
    }
    func snapshot(_ view: NSView, _ name: String) {
        let box = rect.insetBy(dx: -84, dy: -96)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: box) else { exit(4) }
        view.cacheDisplay(in: box, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/" + name + ".png"))
    }
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        let prefs = UserDefaults(suiteName: "local.peggy.smoke")!
        prefs.removeObject(forKey: "annotation.colors.v1")
        defer { prefs.removeObject(forKey: "annotation.colors.v1") }
        let fixtureFrame = ShotFrame(image: image, bounds: CGRect(origin: .zero, size: size))
        let anchor = CGPoint(x: rect.minX + 12, y: rect.maxY - 12)
        let mixed = ShotMark(tool: .text, start: anchor, end: anchor, color: .red, width: 3, text: "标注 👩🏽‍💻 e\u{301} · مرحبا")
        let badge = ShotMark(tool: .number, start: rect.origin, end: rect.origin, color: .blue, width: 3, text: "12")
        check(rect.contains(mixed.textFrame) && !mixed.textFrame.isEmpty &&
              (0..<12).allSatisfy { _ in autoreleasepool { fixtureFrame.render(rect, marks: [mixed, badge]) != nil } },
              "repeat mixed-script text and badge rendering with fallback fonts")
        controller.showLive(on: screen)
        guard let overlay = controller.canvas else { exit(1) }
        check(overlay.live && !overlay.isOpaque && overlay.tool == .pen, "transparent drawing layer")
        drag(overlay, 28, 28, 155, 74)
        key(overlay, 0)
        drag(overlay, 245, 120, 380, 180)
        key(overlay, 15)
        drag(overlay, 387, 169, 570, 205)
        check(overlay.marks.map(\.tool) == [.pen,.arrow,.rectangle], "live pen arrow rectangle")
        snapshot(overlay, "live-ink")
        let bar = overlay.liveBar
        let controls = bar.subviews.compactMap { $0 as? HintButton }
        check(!controls.isEmpty && controls.allSatisfy { !$0.hint.isEmpty }, "all live toolbar buttons have hover hints")
        let camera = controls.first { $0.title == "截图" }!
        let region = camera.subviews.compactMap { $0 as? HintRegion }.first!
        check(region.enabled && region.hitTest(.zero) == nil, "hover does not intercept clicks")
        camera.isEnabled = false
        check(!region.enabled, "disabled control suppresses hover")
        camera.isEnabled = true
        if let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds) {
            bar.cacheDisplay(in: bar.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/ink-tools.png"))
        }
        key(overlay, 9)
        check(overlay.window?.ignoresMouseEvents == true && !bar.isHidden, "pointer mode passes through")
        overlay.select(.pen)
        check(overlay.window?.ignoresMouseEvents == false, "resume drawing")
        key(overlay, 14)
        drag(overlay, 28, 28, 48, 52)
        check(overlay.marks.first?.start == CGPoint(x: rect.minX + 48, y: rect.minY + 52), "move live stroke without passing through")
        key(overlay, 51)
        check(overlay.marks.count == 2, "delete live stroke")
        key(overlay, 6, .command)
        key(overlay, 6, [.shift, .command])
        check(overlay.marks.count == 2, "redo live deletion")
        key(overlay, 6, .command)
        key(overlay, 6, .command)
        key(overlay, 45)
        drag(overlay, 50, 60, 50, 60)
        check(overlay.marks.last?.text == "1", "live step number")
        key(overlay, 6, .command)
        overlay.clearLive()
        check(overlay.marks.isEmpty, "clear live marks")
        key(overlay, 6, .command)
        check(overlay.marks.count == 3, "undo live clear")
        key(overlay, 17)
        drag(overlay, 60, 140, 60, 140)
        guard let input = overlay.subviews.compactMap({ $0 as? NSTextView }).first else { exit(1) }
        input.string = "检查接口"
        let custom = Swatch(r: 0, g: 170, b: 204)
        check(Swatch.hex(" #0ac ") == custom && Swatch.hex("00AACC") == custom && Swatch.hex("123xyz") == nil, "parse short and full custom colors")
        let firstColor = overlay.marks[0].color
        overlay.showColors()
        check(overlay.ink.panel != nil && InkPalette.presets.count == 24, "open live ink color palette")
        overlay.ink.choose(custom)
        check(overlay.ink.panel == nil && input.textColor == custom.color && overlay.marks[0].color == firstColor, "recolor active text only")
        for color in InkPalette.presets.prefix(10) { overlay.ink.choose(color) }
        overlay.ink.choose(custom)
        overlay.ink.choose(custom)
        check(overlay.ink.recent.count == 8 && overlay.ink.recent.last == InkPalette.presets[3], "recent ink colors deduplicate and cap at eight")
        let sample = openPaletteSample(overlay)
        check(sample, "render custom color picker")
        check(openPaletteSample(overlay, name: "ink-size"), "show type sizes while editing")
        overlay.chooseWidth(5)
        check(input.font?.pointSize == 27 && input.string == "检查接口", "change active text size in place")
        overlay.select(.pen)
        check(overlay.marks.last?.text == "检查接口", "commit live text")
        check(openPaletteSample(overlay, name: "ink-width"), "show line weight samples on live toolbar")
        overlay.chooseWidth(7)
        drag(overlay, 33, 77, 230, 88)
        check(overlay.marks.last?.width == 7 && overlay.marks.first?.width == 3, "line width applies to new strokes only")
        key(overlay, 53)
        check(!controller.active && board.changeCount == original, "exit without copying")
        let still = open()
        drag(still, 0, 0, 660, 280)
        still.select(.arrow)
        drag(still, 22, 33, 80, 45)
        check(still.marks.last?.color == custom.color, "screenshot inherits live ink color")
        still.select(.mosaic)
        check(openPaletteSample(still, name: "ink-block"), "show mosaic size picker")
        still.chooseWidth(1.5)
        still.select(.rectangle)
        drag(still, 90, 30, 140, 80)
        check(still.marks.last?.width == 3, "mosaic size independent of line weight")
        key(still, 14)
        drag(still, 100, 80, 100, 80)
        drag(still, 140, 80, 158, 87, flags: .shift)
        check(still.marks.last?.frame.size == CGSize(width: 68, height: 68), "resize square from selected corner")
        still.chooseWidth(5)
        still.ink.choose(InkPalette.presets[5])
        check(still.marks.last?.width == 5 && still.marks.last?.color == InkPalette.presets[5].color, "edit existing stroke width and color")
        drag(still, 22, 33, 22, 33)
        drag(still, 80, 45, 190, 42, flags: .shift)
        check(still.marks[0].end == CGPoint(x: rect.minX + 190, y: rect.minY + 33), "constrain arrow endpoint")
        key(still, 51)
        key(still, 6, .command)
        check(still.marks.count == 2 && still.marks[0].tool == .arrow, "undo restores mark at original depth")
        still.select(.mosaic)
        drag(still, 160, 115, 260, 150)
        key(still, 14)
        drag(still, 210, 125, 240, 83)
        let movedBlock = still.marks[2]
        check(movedBlock.frame.minX == rect.minX + 190 && movedBlock.mosaic != nil &&
              movedBlock.mosaic?.shotPNG == still.source.pixelate(movedBlock.frame, block: InkSize.mosaic.points(movedBlock.width))?.shotPNG,
              "moved mosaic resamples new source")
        key(still, 45)
        drag(still, 355, 187, 355, 187)
        drag(still, 355, 80, 355, 80)
        check(still.marks.suffix(2).map(\.text) == ["1","2"], "sequential number marks")
        key(still, 14)
        drag(still, 100, 98, 100, 98)

        key(still, 6, .command)
        key(still, 45)
        drag(still, 315, 65, 315, 65)
        key(still, 6, [.command, .shift])
        check(still.marks.count == 5 && still.marks.last?.start.x == rect.minX + 315, "new mark clears redo")
        still.select(.arrow)
        drag(still, 220, 44, 230, 142, flags: .shift)
        check(still.marks.last?.start.x == still.marks.last?.end.x, "shift draws vertical arrow")
        still.showColors()
        controller.cancel()
        check(still.ink.panel == nil && board.changeCount == original, "cancel closes color panel without copying")
        controller.showLive(on: screen)
        drag(controller.canvas!, 28, 28, 155, 74)
        controller.canvas?.output = { action in
            if action == .copy { controller.copyLive(over: image) }
        }
        controller.start(.screenshot)
        let ink = NSBitmapImageRep(data: board.data(forType: .png)!)!.cgImage!
        check(!controller.active && ink.width == image.width && pixels(ink) != pixels(image), "live capture composites marks")
        let full = image.cropping(to: CGRect(x: Int(rect.minX * 2), y: Int(rect.minY * 2), width: 1320, height: 560))!
        let first = full.cropping(to: CGRect(x: 0, y: 0, width: 1320, height: 330))!
        var strip = ScrollStrip(first)
        var prior = ScrollRows(first)!
        check(prior.shift(to: prior) == 0, "stationary frame")
        var offset = 0
        for delta in [91, 139] {
            offset += delta
            let frame = full.cropping(to: CGRect(x: 0, y: offset, width: 1320, height: 330))!
            let next = ScrollRows(frame)!
            let dy = prior.shift(to: next)
                check(dy == delta && strip.append(frame, shift: dy!), "match scrolling offset")
            prior = next
        }
        guard let stitched = strip.result() else { exit(1) }
        func pixels(_ source: CGImage) -> Data {
            let bitmap = CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: source.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            bitmap.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            return Data(bytes: bitmap.data!, count: source.width * source.height * 4)
        }
        check(stitched.height == 560 && pixels(stitched) == pixels(full), "pixel exact join without duplicate rows")
        check(prior.shift(to: ScrollRows(first)!) == nil, "reject backward jump")
        check(!strip.append(first, shift: 0), "reject empty strip")
        func sticky(_ source: CGImage) -> CGImage {
            let ctx = CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
            for y in [0, source.height - 30] { ctx.fill(CGRect(x: 0, y: y, width: source.width, height: 30)) }
            return ctx.makeImage()!
        }
        let second = sticky(full.cropping(to: CGRect(x: 0, y: 91, width: 1320, height: 330))!)
        var fixed = ScrollStrip(sticky(first))
        check(ScrollRows(sticky(first))!.shift(to: ScrollRows(second)!) == 91 && fixed.append(second, shift: 91) &&
              pixels(fixed.result()!) == pixels(sticky(full.cropping(to: CGRect(x: 0, y: 0, width: 1320, height: 421))!)), "sticky header and footer appear once")
        func fixture(_ offset: Int, sticky: Int = 0, sidebar: Bool = false, period: Int = 10000) -> CGImage {
            let ctx = CGContext(data: nil, width: 240, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            for row in 0..<400 {
                let key = (row + offset) % period
                let n = CGFloat((key * (key + 37)) % 1009) / 1009
                ctx.setFillColor(gray: row < sticky || row >= 400 - sticky ? 0 : n, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 399 - row, width: 240, height: 1))
            }
            if sidebar {
                ctx.setFillColor(gray: 1, alpha: 1)
                ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 400))
            }
            return ctx.makeImage()!
        }
        let base = fixture(0, sticky: 75)
        let later = fixture(106, sticky: 75)
        var joined = ScrollStrip(base)
        check(ScrollRows(base)!.shift(to: ScrollRows(later)!) == 106 && joined.append(later, shift: 106),
              "match tall sticky header and footer")
        let interior = joined.result()!.cropping(to: CGRect(x: 0, y: 75, width: 240, height: 356))!
        check(pixels(interior) == pixels(fixture(75).cropping(to: CGRect(x: 0, y: 0, width: 240, height: 356))!),
              "middle seam excludes both sticky bars")
        check(ScrollRows(base)!.shift(to: ScrollRows(fixture(106, sticky: 75, sidebar: true))!) == 106,
              "ignore changing side strip")
        check(ScrollRows(fixture(0))!.shift(to: ScrollRows(fixture(326))!) == 326, "fast scroll with short overlap")
        check(ScrollRows(fixture(0, period: 40))!.shift(to: ScrollRows(fixture(13, period: 40))!) == nil,
              "ambiguous periodic rows never extend strip")
        check(ScrollRows(fixture(0))!.shift(to: ScrollRows(fixture(900))!) == nil,
              "unrelated frames do not extend strip")
        let page = CGContext(data: nil, width: full.width, height: full.height * 6, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for i in 0..<6 {
            page.draw(full, in: CGRect(x: 0, y: full.height * i, width: full.width, height: full.height))
        }
        let tall = page.makeImage()!
        check(strip.result(maxWidth: 132)?.height == 56, "compact stitching preview")
        let session = controller.beginScroll(strip, screen: screen)
        check(controller.active, "scrolling owns capture")
        session.finish()
        check(!controller.active && controller.canvas == nil, "finish releases capture without editor")
        guard let data = board.data(forType: .png), let result = NSBitmapImageRep(data: data)?.cgImage else { exit(1) }
        check(pixels(result) == pixels(full), "finish copies stitched pixels without second confirmation")
        let afterFinish = board.changeCount
        session.finish()
        check(board.changeCount == afterFinish, "repeated finish is inert")
        _ = controller.beginScroll(strip, screen: screen)
        controller.start(.screenshot)
        check(!controller.active && board.changeCount != afterFinish, "shortcut finishes next scroll directly")
        let beforeEditing = board.changeCount
        controller.beginScroll(strip, screen: screen).cancel()
        check(!controller.active && board.changeCount == beforeEditing, "cancel scroll leaves clipboard untouched")
        controller.beginScroll(ScrollStrip(tall), screen: screen).editImage()
        check(controller.active && board.changeCount == beforeEditing, "explicit long edit waits for confirmation")
        guard let preview = controller.canvas, let root = preview.window?.contentView else { exit(1) }
        check(preview.enclosingScrollView != nil && preview.visibleRect.height < preview.bounds.height &&
              preview.visibleRect.maxY >= preview.bounds.maxY - 1 && preview.window!.frame.width < screen.frame.width, "windowed long preview starts at top")
        if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
            root.cacheDisplay(in: root.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/scroll-preview.png"))
        }
        preview.select(.rectangle)
        root.layoutSubtreeIfNeeded()
        check(root.bounds.contains(preview.liveBar.frame) && preview.liveBar.frame.minY >= preview.enclosingScrollView!.frame.maxY, "preview tools clear of scroll area")
        key(preview, 36)
        let copied = NSBitmapImageRep(data: board.data(forType: .png)!)!
        check(!controller.active && copied.pixelsHigh == tall.height && copied.pixelsWide == tall.width, "preview copies all rows at native resolution")
        original = board.changeCount
        try? stitched.shotPNG?.write(to: URL(fileURLWithPath: ".build/scroll-output.png"))
    }
    if colorTest {
        let shelf = controller.colors
        shelf.format = .hex
        shelf.groups = [:]
        let red = Swatch(r: 255, g: 0, b: 0), blue = Swatch(r: 0, g: 0, b: 255)
        check(ShortcutBindings.presets["pickColor"]?.title == "⌃⌥I", "picker shortcut")
        check(red.value(.rgb) == "rgb(255, 0, 0)" && blue.value(.hsl) == "hsl(240, 100%, 50%)", "CSS values")
        check(Swatch(r: 128, g: 128, b: 128).value(.hsl) == "hsl(0, 0%, 50%)", "gray saturation")
        let p3 = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                           space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Set P3 bytes directly. setFillColor(red:...) uses device RGB.
        let bytes = p3.data!.assumingMemoryBound(to: UInt8.self)
        bytes[0] = 255
        bytes[1] = 128
        bytes[2] = 0
        bytes[3] = 255
        let orange = Swatch.sample(p3.makeImage()!, pixel: .zero)!
        let reference = NSColor(displayP3Red: 1, green: 128.0/255.0, blue: 0, alpha: 1).usingColorSpace(.sRGB)!
        check(orange.r == 255 && abs(CGFloat(orange.g) - reference.greenComponent * 255) <= 1 && orange.b == 0, "Display P3 converted to sRGB")
        func press(_ picker: ColorSampler, _ code: UInt16) {
            picker.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: picker.window!.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
        }
        let top = CGPoint(x: rect.minX + 5, y: rect.maxY - 5)
        let bottom = CGPoint(x: rect.minX + 5, y: rect.minY + 5)
        controller.present(image, screen: screen, action: .pickColor)
        let single = controller.sampler!
        single.window!.orderFrontRegardless()
        single.window!.display()
        func showsValue(_ picker: ColorSampler, _ expected: String) -> Bool {
            picker.layoutSubtreeIfNeeded()
            picker.window!.displayIfNeeded()
            return picker.subviews.compactMap { $0 as? NSTextField }.contains {
                $0.stringValue == expected && picker.bounds.contains($0.frame) &&
                    picker.hitTest(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) === picker
            }
        }
        single.move(to: top)
        check(showsValue(single, "#FF0000"), "single picker displays HEX and labels pass clicks through")
        press(single, 3)
        check(showsValue(single, "rgb(255, 0, 0)"), "redraw RGB in the visible loupe")
        press(single, 3)
        single.move(to: bottom)
        check(showsValue(single, "hsl(240, 100%, 50%)"), "moving picker redraws HSL")
        press(single, 3)
        single.move(to: top)
        let before = single.pixel
        press(single, 124); press(single, 125)
        check(single.pixel.x == before.x + 1 && single.pixel.y == before.y + 1, "one pixel keyboard step at 2x")
        press(single, 3)
        check(shelf.format == .rgb && board.changeCount == original, "format preview leaves clipboard alone")
        press(single, 53)
        check(!controller.active && board.changeCount == original, "escape without copying")
        controller.present(image, screen: screen, action: .pickColor)
        let next = controller.sampler!
        next.move(to: top)
        shelf.format = .hex
        press(next, 36)
        check(board.string(forType: .string) == "#FF0000" && !controller.active, "upper pixel HEX and close")
        let count = board.changeCount
        controller.present(image, screen: screen, action: .pickSeries)
        let series = controller.sampler!
        for pos in [bottom, top, top] {
            series.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: pos, modifierFlags: [], timestamp: 0,
                windowNumber: series.window!.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        press(series, 51)
        check(series.picked == [blue, red] && board.changeCount == count, "ordered continuous samples and undo")
        series.move(to: CGPoint(x: rect.minX + 29, y: rect.minY + 183))
        snapshot(series, "color-picker")
        check(showsValue(series, "已选 2 · 空格取色 · 回车查看"), "continuous picker redraws count after undo")
        press(series, 36)
        check(!controller.active && shelf.panel != nil && shelf.recent == [blue, red] && board.changeCount == count, "review without copying")
        let demo = [Swatch(r: 246, g: 118, b: 50), Swatch(r: 255, g: 189, b: 73), Swatch(r: 36, g: 162, b: 144), Swatch(r: 42, g: 64, b: 93)]
        shelf.groups["示例"] = demo
        shelf.recent = demo
        let restored = ColorShelf(defaults: UserDefaults(suiteName: "local.peggy.smoke")!, board: board)
        check(restored.groups["示例"] == demo, "restore group in order")
        check(shelf.copy([blue,red], css: true) && board.string(forType: .string) == ":root {\n  --color-1: #0000FF;\n  --color-2: #FF0000;\n}", "CSS order")
        try? await Task.sleep(for: .milliseconds(350))
        let view = shelf.panel!.contentView!
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/color-panel.png"))
        shelf.panel?.close()
        check(shelf.panel == nil, "palette released")
        return
    }
    if ProcessInfo.processInfo.arguments.contains("--ocr-only") {
        let reader = controller.reader
        func waitForText() async {
            let start = ContinuousClock.now
            for _ in 0..<900 where reader.busy { try? await Task.sleep(for: .milliseconds(50)) }
            print("Vision elapsed", start.duration(to: .now))
            check(!reader.busy, "recognition completed")
        }
        check(Hook.restore("ocr")?.shotAction == .ocr && Hook.restore("ocrReview")?.shotAction == .ocrReview, "restore OCR actions")
        check(ShortcutBindings.presets["ocr"]?.title == "⌃⌥O", "OCR preset")
        key(open(.ocr), 53)
        check(!reader.busy && board.changeCount == original, "escape preserves clipboard")
        drag(open(.ocr), 0, 0, 660, 280)
        await waitForText()
        let result = board.string(forType: .string) ?? ""
        print("OCR fixture", result)
        check(result.contains("请求") && result.contains("502") && result.contains("Gateway") && result.contains("\n"), "mixed Chinese and English OCR")
        let rows = result.components(separatedBy: "\n")
        check(rows.first?.contains("请求") == true && rows.first?.contains("API") == true &&
              rows.contains { $0.contains("GET") && $0.contains("502") }, "group by visual row")
        check(reader.review?.isVisible == true, "quick OCR opens review directly")
        guard let firstReview = reader.review else { exit(1) }
        check(firstReview.level.rawValue > NSWindow.Level.floating.rawValue &&
              firstReview.collectionBehavior.contains([.moveToActiveSpace, .fullScreenAuxiliary]), "foreground OCR on active space")
        let copied = board.changeCount
        drag(open(.ocr), 10, 10, 450, 61)
        await waitForText()
        let cropped = board.string(forType: .string) ?? ""
        check(board.changeCount != copied && cropped.contains("connection") && !cropped.contains("502"), "only selected pixels")
        check(reader.review?.isVisible == true, "quick OCR opens review directly")
        guard let second = reader.review else { exit(1) }
        let beforeRecall = board.changeCount
        let entries = WindowList.menu().items.filter { $0.title.hasPrefix("取字结果") }
        check(entries.count == 2 && Set(entries.map(\.title)).count == 2, "two distinct private OCR entries")
        firstReview.orderOut(nil)
        let menu = WindowList.menu()
        guard let index = menu.items.firstIndex(where: { $0.target === firstReview }) else { check(false, "hidden result listed"); return }
        menu.performActionForItem(at: index)
        try? await Task.sleep(for: .milliseconds(200))
        check(firstReview.isVisible && firstReview.level.rawValue > NSWindow.Level.floating.rawValue &&
              board.changeCount == beforeRecall && !reader.busy, "recall hidden result without running OCR or copying")
        firstReview.toolAccessory?.toggle()
        second.recallPeggyWindow()
        check(firstReview.level == .floating && firstReview.toolAccessory?.pinned == true, "OCR pin survives switching results")
        firstReview.toolAccessory?.toggle()
        check(firstReview.level == .normal, "unpin OCR restores normal level")
        firstReview.miniaturize(nil)
        try? await Task.sleep(for: .milliseconds(600))
        check(firstReview.isMiniaturized && WindowList.current.contains(firstReview), "minimized OCR remains reachable")
        firstReview.recallPeggyWindow()
        try? await Task.sleep(for: .milliseconds(600))
        check(!firstReview.isMiniaturized && firstReview.isVisible, "restore minimized OCR result")
        firstReview.close()
        check(!WindowList.current.contains(firstReview) && WindowList.current.contains(second), "remove only closed result")
        second.close()
        let baseline = board.changeCount
        drag(open(.ocr), 415, 15, 645, 108)
        await waitForText()
        check(board.changeCount == baseline, "empty image preserves clipboard")
        drag(open(.ocr), 0, 0, 660, 280)
        board.clearContents()
        board.setString("later copy", forType: .string)
        let changed = board.changeCount
        await waitForText()
        check(board.changeCount == changed, "newer clipboard wins")
        check(reader.review?.isVisible == true, "quick OCR opens review directly")
        reader.review?.close()
        drag(open(.ocr), 0, 0, 660, 280)
        reader.cancel()
        drag(open(.ocrReview), 0, 0, 660, 280)
        await waitForText()
        check(board.changeCount == changed && reader.review != nil, "cancel and review preserve clipboard")
        try? await Task.sleep(for: .milliseconds(350))
        guard let view = reader.review?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/ocr.png"))
        reader.review?.close()
        check(reader.review == nil, "release OCR review")
        reader.cancel()
        let temp = URL(fileURLWithPath: ".build/ocr-import.png")
        try! Screenshot.save(image, at: temp)
        reader.readFile(temp)
        await waitForText()
        check(reader.review != nil && board.changeCount == changed, "import image without copying")
        reader.review?.close()
        func transferred<T: Transferable>(_ provider: NSItemProvider, as type: T.Type) async -> T? {
            await withCheckedContinuation { continuation in
                _ = provider.loadTransferable(type: type) { continuation.resume(returning: try? $0.get()) }
            }
        }
        let png = NSItemProvider(item: image.shotPNG! as NSData, typeIdentifier: "public.png")
        let file = NSItemProvider(object: temp as NSURL)
        guard let raw = await transferred(png, as: DroppedImage.self),
              let local = await transferred(file, as: DroppedImage.self) else {
            check(false, "decode PNG and Finder drop providers"); return
        }
        check(hooks.dropImages([raw], on: .screenshot(.ocr)), "accept clipboard image for OCR")
        await waitForText()
        check(reader.review != nil && board.changeCount == changed, "dropped image opens review without copying")
        reader.review?.close()
        check(!hooks.dropImages([raw, local], on: .screenshot(.ocr)), "reject multiple OCR images")
        let prior = hooks.canvas.files.count
        check(hooks.dropImages([raw, local], on: .canvas), "drop image and file together on board")
        for _ in 0..<200 where hooks.canvas.importing { try? await Task.sleep(for: .milliseconds(25)) }
        check(hooks.canvas.files.count == prior + 2 && hooks.canvas.notice == nil, "board stores both dropped images")
        hooks.canvas.window?.close()
        try? FileManager.default.removeItem(at: temp)
        let payload = "拖入文字\nTest"
        let text = await transferred(NSItemProvider(object: payload as NSString), as: String.self)
        check(text == payload && hooks.dropText([text ?? ""], on: .scratch) &&
              hooks.scratch.editor.string == payload, "drop multiline text into a new draft")
        check(!hooks.dropText(["  "], on: .scratch), "ignore empty draft drop")
        check(hooks.dropText([payload], on: .translate) && hooks.translator.last?.model.editing == true &&
              hooks.translator.last?.model.query == nil, "dropped text needs confirmation before translation")
        hooks.translator.last?.close()
        let source = open()
        drag(source, 0, 0, 660, 280)
        source.complete(.translate)
        await waitForText()
        guard let card = hooks.translator.last else { check(false, "open translation"); return }
        check(card.model.input.contains("502") && card.model.editing && card.model.query == nil &&
              !card.model.requesting && reader.review == nil, "OCR prefill waits for confirmation")
        card.close()
        let previous = hooks.scratch.current
        previous.editor.string = "Original"
        reader.sendText("选中文字", .draft)
        check(hooks.scratch.current !== previous && previous.editor.string == "Original" &&
              hooks.scratch.editor.string == "选中文字" && hooks.scratch.current.count == "选中文字".count, "OCR creates separate draft")
        hooks.scratch.panel?.close()
        hooks.history.sendText("https://example.org", .code)
        check(controller.qr.text == "https://example.org" && controller.qr.panel != nil, "history opens QR generator")
        controller.qr.panel?.close()
        hooks.history.sendText("Example", .translate)
        check(hooks.translator.last?.model.input == "Example" && hooks.translator.last?.model.editing == true,
              "history prefill waits for confirmation")
        hooks.translator.last?.close()
        if let code = QRCodec.generate("Peggy-42") {
            check(hooks.dropImages([.bytes(code.shotPNG!)], on: .qr), "accept dropped QR image")
            for _ in 0..<100 where controller.qr.reading { try? await Task.sleep(for: .milliseconds(50)) }
            check(controller.qr.results == ["Peggy-42"], "decode dropped QR image")
            controller.qr.panel?.close()
            hooks.history.sendImage(code, .scan)
            for _ in 0..<100 where controller.qr.reading { try? await Task.sleep(for: .milliseconds(50)) }
            check(controller.qr.results == ["Peggy-42"], "history image opens decoded QR")
            controller.qr.panel?.close()
        } else { check(false, "generate QR fixture") }
        let count = hooks.canvas.files.count
        hooks.history.sendImage(image, .board)
        check(hooks.canvas.files.count == count + 1, "history image joins active board")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        hooks.shelf = FileShelf(hooks.defaults, directory: root)
        hooks.canvas.sendImage(image, .shelf)
        check(hooks.shelf.current.entries.count == 1, "board image reaches shelf as file")
        hooks.shelf.closeWindows()
        try? FileManager.default.removeItem(at: root)
        hooks.history.sendImage(image, .pin)
        check(controller.pins.count == 1 && board.changeCount == changed, "history pin and handoffs preserve pasteboard")
        (controller.pins.first?.contentView as? PinnedShot)?.dismiss()
        return
    }
    for action in ShotAction.allCases {
        check(Hook.restore(action.rawValue)?.shotAction == action, "restore " + action.rawValue)
    }
    let keyPrefs = UserDefaults(suiteName: "local.peggy.smoke.shotKeys")!
    keyPrefs.removeObject(forKey: "shortcuts.v1")
    let shortcuts = HotKeys(defaults: keyPrefs, hooks: hooks, toggle: {})
    for id in ShortcutBindings.presets.keys { shortcuts.assign(nil, to: id) }
    shortcuts.start()
    let shortcut = Shortcut(1, Shortcut.control | Shortcut.option | Shortcut.shift)
    shortcuts.assign(shortcut, to: "screenshot")
    check(shortcuts.bindings.values["screenshot"] == shortcut, "register screenshot shortcut")
    let boardKey = Shortcut(11, Shortcut.control | Shortcut.option | Shortcut.shift)
    shortcuts.assign(boardKey, to: "canvas")
    check(shortcuts.bindings.values["canvas"] == boardKey && HotKeys.actions.contains("canvas"), "register independent board shortcut")
    shortcuts.stop()
    keyPrefs.removeObject(forKey: "shortcuts.v1")
    let secondary = CGRect(x: -1000, y: -100, width: 1000, height: 800)
    check(Screenshot.localWindow(CGRect(x: -200, y: 20, width: 400, height: 300), display: secondary)
          == CGRect(x: 800, y: 380, width: 200, height: 300), "clip window on secondary screen")
    let snap = open()
    let inside = CGPoint(x: rect.midX, y: rect.midY)
    snap.installWindows([rect, rect.insetBy(dx: -40, dy: -40)], pointer: inside)
    check(snap.hoveredWindow == rect && snap.selection.isEmpty, "frontmost window preview")
    func saveSample(_ view: NSView, name: String) {
        guard ProcessInfo.processInfo.arguments.contains("--board-preview"),
              let rep = view.bitmapImageRepForCachingDisplay(in: view.visibleRect) else { return }
        view.cacheDisplay(in: view.visibleRect, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/\(name).png"))
    }
    saveSample(snap, name: "snap-window")
    drag(snap, 100, 80, 100, 80, flags: .option)
    check(snap.selection.isEmpty, "option bypasses window selection")
    drag(snap, 100, 80, 101, 81)
    check(snap.selection == rect && snap.hoveredWindow == nil, "click selects window despite jitter")
    controller.cancel()
    let canceled = open()
    canceled.installWindows([rect.insetBy(dx: -40, dy: -40)], pointer: inside)
    drag(canceled, 0, 0, 660, 280)
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        let finish = canceled.output
        var requested = false
        canceled.output = { requested = $0 == .longShot }
        let bar = canceled.liveBar as! NSStackView
        bar.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.title == "长截图" }?.performClick(nil)
        check(requested && canceled.selection == rect, "ordinary screenshot toolbar starts scroll with existing selection")
        canceled.output = finish
    }
    key(canceled, 53)
    check(!controller.active && board.changeCount == original, "escape preserves clipboard")
    let view = open()
    drag(view, 660, 280, 0, 0)
    check(view.selection == rect && board.changeCount == original, "reverse drag freezes selection")
    view.select(.rectangle)
    drag(view, 380, 169, 552, 204)
    view.select(.arrow)
    drag(view, 332, 108, 404, 164)
    view.select(.pen)
    drag(view, 21, 25, 316, 25)
    key(view, 6, .command)
    check(view.marks.count == 2, "undo pen")
    view.select(.text)
    drag(view, 385, 99, 385, 99)
    guard let field = view.subviews.compactMap({ $0 as? NSTextView }).first else { exit(3) }
    field.string = "检查上游超时"
    view.select(.mosaic)
    drag(view, 138, 116, 294, 150)
    check(view.marks.count == 4 && view.marks.last?.mosaic != nil, "text and mosaic")
    let anchor = view.marks.first!.start
    drag(view, 660, 140, 350, 140)
    check(view.selection.width == 350 && view.marks.first?.start == anchor, "crop keeps annotations in source coordinates")
    drag(view, 350, 140, 660, 140)
    check(view.selection == rect && view.marks.count == 4, "expansion restores annotations")
    snapshot(view, "shot-editor")
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        key(view, 45)
        drag(view, 354, 187, 354, 187)
        drag(view, 354, 88, 354, 88)
        key(view, 14)
        drag(view, 414, 204, 414, 204)
        snapshot(view, "editable-ink")
        key(view, 6, .command)
        key(view, 6, .command)
        view.select(.mosaic)
    }
    let output = view.source.render(rect, marks: view.marks)!
    let bitmap = NSBitmapImageRep(cgImage: output)
    check(output.width == 1320 && output.height == 560, "2x output dimensions")
    check(bitmap.colorAt(x: 5, y: 5)!.redComponent > 0.9 && bitmap.colorAt(x: 5, y: 550)!.blueComponent > 0.9, "crop orientation")
    check(bitmap.colorAt(x: 761, y: 185)!.greenComponent < 0.65, "annotation in output")
    let masked = Set((280..<580).map { Int((bitmap.colorAt(x: $0, y: 290)?.redComponent ?? 0) * 255) })
    check(masked.count > 1 && masked.count <= 16, "mosaic produces blocks in exported pixels")
    try! Screenshot.save(output, at: URL(fileURLWithPath: ".build/shot-output.png"))
    view.complete(.pin)
    check(!controller.active && controller.pins.count == 1 && board.changeCount == original, "pin does not write clipboard")
    guard let pin = controller.pins.first?.contentView as? PinnedShot else { exit(3) }
    check(pin.image.width == output.width && pin.image.shotPNG == output.shotPNG, "pin matches PNG")
    pin.sendToBoard()
    check(hooks.canvas.files.count == 1 && board.changeCount == original, "board leaves clipboard untouched")
    let file = hooks.canvas.files[0]
    check((try? Data(contentsOf: file)) == output.shotPNG, "board uses annotated PNG")
    hooks.canvas.remove(file)
    pin.dismiss()
    check(controller.pins.isEmpty, "pin releases window")
    let quickPin = open(.shotPin)
    drag(quickPin, 10, 10, 120, 50)
    check(controller.pins.count == 1 && !controller.active && board.changeCount == original, "quick pin")
    (controller.pins.first?.contentView as? PinnedShot)?.dismiss()
    let quick = open(.shotCopy)
    drag(quick, 0, 0, 100, 51)
    check(!controller.active && board.changeCount != original && NSBitmapImageRep(data: board.data(forType: .png)!)?.pixelsHigh == 102, "quick copy")
    let normal = open()
    drag(normal, 0, 0, 660, 280)
    key(normal, 36)
    check(!controller.active && NSBitmapImageRep(data: board.data(forType: .png)!)?.pixelsWide == 1320, "return copies and exits")
    check(Hook.restore("canvas") == .canvas && Hook.canvas.shotAction == nil, "restore standalone board")
    let canvas = hooks.canvas
    sample("MEM screenshots done")
    let unchanged = board.changeCount
    hooks.launch(.canvas)
    guard let window = canvas.window, window.isVisible else { exit(5) }
    check(canvas.files.isEmpty && !controller.active, "open empty board without screenshot")
    hooks.launch(.canvas)
    check(canvas.window === window, "reuse board window")
    canvas.paste(board)
    check(canvas.files.count == 1 && board.changeCount == unchanged, "paste private image into board")
    let saved = canvas.files[0]
    let originalPNG = try? Data(contentsOf: saved)
    canvas.load([saved])
    func waitForLoad() async {
        for _ in 0..<250 where canvas.importing { try? await Task.sleep(for: .milliseconds(20)) }
    }
    await waitForLoad()
    check(canvas.files.count == 2 && canvas.files[1] != saved, "import independent image copy")
    for _ in 0..<100 where canvas.document?.previewCount != 2 { try? await Task.sleep(for: .milliseconds(30)) }
    guard let doc = canvas.document else { check(false, "board document"); return }
    print("board", doc.frame, doc.visibleRect, doc.cards.map(\.frame), doc.previewCount)
    check(doc.cards.count == 2 && doc.previewCount == 2, "load both visible previews")
    func gesture(_ p: CGPoint, _ dx: CGFloat = 0, _ dy: CGFloat = 0, clicks: Int = 1,
                 flags: NSEvent.ModifierFlags = [], during: (() -> Void)? = nil) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let target = type == .leftMouseDown ? p : CGPoint(x: p.x + dx, y: p.y + dy)
            let e = NSEvent.mouseEvent(with: type, location: doc.convert(target, to: nil), modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
            if type == .leftMouseDown { doc.mouseDown(with: e) }
            else if type == .leftMouseDragged { doc.mouseDragged(with: e); during?() }
            else { doc.mouseUp(with: e) }
        }
    }
    func clickHint(_ title: String) async -> Bool {
        func find(_ view: NSView) -> HintRegion? {
            if let region = view as? HintRegion, region.text.hasPrefix(title), !region.visibleRect.isEmpty { return region }
            for child in view.subviews { if let result = find(child) { return result } }
            return nil
        }
        try? await Task.sleep(for: .milliseconds(300))
        for panel in NSApp.windows where panel.isVisible {
            guard let root = panel.contentView, let region = find(root) else { continue }
            let box = region.convert(region.bounds, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: box.midX, y: box.midY),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                panel.sendEvent(event)
                try? await Task.sleep(for: .milliseconds(50))
            }
            return true
        }
        return false
    }
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        check(await clickHint("选择标注颜色"), "open board palette")
        check(await clickHint("#FF3B30") && canvas.inkStyle.color == .custom(InkPalette.presets[0]), "pick board swatch")
        check(await clickHint("线条粗细"), "open board width picker")
        check(await clickHint("线条粗细 · 5 pt") && canvas.inkStyle.width == 5, "pick five point stroke")
        check(await clickHint("荧光笔") && canvas.inkStyle.kind == .highlight && canvas.inkStyle.width == 3, "separate highlighter width")
        check(await clickHint("画笔") && canvas.inkStyle.kind == .line && canvas.inkStyle.width == 5, "return to ordinary pen")
        canvas.inkStyle.width = 3
        doc.choose(.select)
    }
    sample("MEM board open")
    let a = doc.cards[0], b = doc.cards[1]
    let grab = CGPoint(x: b.frame.midX, y: b.frame.midY)
    gesture(grab, -17, 4, flags: .option) {
        check(doc.guides.isEmpty && doc.cards[1].frame == b.frame.offsetBy(dx: -17, dy: 4), "option allows precise position")
    }
    doc.undoLayout()
    var clean: Data?
    gesture(grab, -17, 4) {
        check(doc.guides.count == 2, "show vertical and horizontal guides during drag")
        saveSample(doc, name: "snap-board")
        clean = doc.composite(full: true)?.shotPNG
    }
    check(clean != nil && clean == doc.composite(full: true)?.shotPNG, "guides excluded from PNG")
    check(doc.cards[1].frame.minX == a.frame.maxX && doc.cards[1].frame.minY == a.frame.minY && doc.guides.isEmpty,
          "snap adjacent edges and clear guides")
    doc.undoLayout()
    check(doc.cards == [a,b], "undo snap in one step")
    gesture(CGPoint(x: b.frame.midX, y: b.frame.midY), -40, 92)
    let moved = doc.cards[1]
    check(moved.frame == b.frame.offsetBy(dx: -40, dy: 92) && doc.cards[0] == a, "move one card independently")
    gesture(moved.corners[3], -70, -48)
    let smaller = doc.cards[1]
    check(smaller.frame.width < b.frame.width && smaller.zoom == 1, "corner changes frame only")
    let center = CGPoint(x: smaller.viewport.midX, y: smaller.viewport.midY)
    doc.zoom(at: center, factor: 2.8)
    check(doc.cards[1].frame == smaller.frame && doc.cards[1].zoom == 2.8 && doc.cards[0] == a, "independent inner zoom")
    let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
    func panBoard(_ p: CGPoint, dx: CGFloat, dy: CGFloat) {
        let start = doc.convert(p, to: nil)
        window.makeFirstResponder(doc)
        window.sendEvent(space)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let location = type == .leftMouseDown ? start : CGPoint(x: start.x + dx, y: start.y + dy)
            window.sendEvent(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        window.sendEvent(NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!)
        let end = doc.convert(p, to: nil)
        check(hypot(end.x - start.x - dx, end.y - start.y - dy) < 2, "space drag tracks pointer at scale " + String(Double(canvas.viewScale)))
    }
    let zoomed = doc.cards
    panBoard(center, dx: 50, dy: -35)
    panBoard(CGPoint(x: -20, y: -15), dx: -50, dy: 35)
    check(doc.cards == zoomed, "canvas pan preserves image zoom and order")
    gesture(center, clicks: 2)
    gesture(center, 50, 0)
    gesture(center, clicks: 2)
    check(doc.cards[1].offset.x > 0 && doc.cards[1].frame == smaller.frame, "double click pans image only")
    let placed = doc.cards
    let left = a.imageRect(CGSize(width: 1320, height: 560))
    let right = placed[1].imageRect(CGSize(width: 1320, height: 560))
    func normalized(_ r: CGRect, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
    }
    doc.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15)!)
    check(canvas.inkStyle.tool == .rectangle, "keyboard selects rectangle")
    gesture(normalized(left, 0.575, 0.28), left.width * 0.25, left.height * 0.15)
    check(doc.marks.count == 1 && doc.marks[0].layer == a.name, "rectangle binds to left source")
    doc.choose(.arrow)
    canvas.inkStyle.choose(Swatch.hex("1671EE")!)
    let tail = normalized(left, 0.83, 0.36)
    let tip = normalized(right, 0.58, 0.36)
    gesture(tail, tip.x - tail.x, tip.y - tail.y)
    check(doc.marks.count == 2, "commit connector")
    let arrow = doc.marks[1]
    check(arrow.space?.file == a.name && arrow.target?.file == b.name && arrow.layer == nil, "independent arrow anchors")
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        doc.choose(.select)
        gesture(tip)
        gesture(tip, 10 - tip.x, 12 - tip.y)
        check(doc.marks[1].target == nil && doc.marks[1].space == arrow.space && doc.cards == placed,
              "detach only target of cross-card arrow")
        doc.undoLayout()
        check(doc.marks[1] == arrow, "undo restores connector anchor")
        let redo = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "Z", charactersIgnoringModifiers: "Z", isARepeat: false, keyCode: 6)!
        check(window.performKeyEquivalent(with: redo), "board redo shortcut")
        check(doc.marks[1].target == nil, "redo endpoint adjustment")
        doc.undoLayout()
        let corner = doc.marks[0].project(doc.cards)!.handles[0]
        gesture(corner)
        gesture(corner, -20, -8, flags: .shift)
        let box = doc.marks[0].project(doc.cards)!.path.bounds
        check(abs(box.width - box.height) < 0.01, "square in projected card coordinates")
        doc.updateSelected(width: 7)
        doc.updateSelected(color: .orange)
        check(doc.marks[0].width == 7 && doc.marks[0].color == .orange, "restyle selected board rectangle")
        for _ in 0..<3 { doc.undoLayout() }
        doc.choose(.number)
        gesture(normalized(left, 0.3, 0.45))
        gesture(CGPoint(x: 12, y: 12))
        check((try? JSONDecoder().decode([BoardInk].self, from: JSONEncoder().encode(doc.marks))) == doc.marks, "persist numbered annotations")
        check(doc.marks[2].layer == a.name && doc.marks[3].layer == nil &&
              doc.marks.suffix(2).map(\.text) == ["1","2"], "number on card and board")
        doc.undoLayout()
        doc.undoLayout()
        check(doc.marks.count == 2 && doc.marks[1] == arrow && doc.cards == placed, "restore fixture after edits")
    }
    var changed = placed
    changed[1].move(CGPoint(x: 65, y: 36))
    let shifted = arrow.project(changed)!
    check(shifted.contains(tail) && shifted.contains(CGPoint(x: tip.x + 65, y: tip.y + 36)), "connector follows moved card")
    changed[1].pan(CGPoint(x: 9000, y: 0), source: CGSize(width: 1320, height: 560))
    check(arrow.project(changed)?.flags.count == 1 && arrow.project(placed)?.flags.isEmpty == true, "hidden endpoint clamps and returns")
    doc.choose(.pen)
    canvas.inkStyle.highlight = true
    canvas.inkStyle.choose(InkPalette.presets[1])
    gesture(normalized(left, 0.03, 0.69), left.width * 0.29, 0)
    check(doc.marks.last?.highlight == true && doc.marks.last?.layer == a.name, "image highlighter")
    doc.choose(.text)
    canvas.inkStyle.choose(Swatch.hex("1671EE")!)
    let note = CGPoint(x: a.frame.minX + 26, y: a.frame.maxY + 25)
    gesture(note)
    guard let input = doc.subviews.compactMap({ $0 as? NSTextField }).first else { check(false, "inline text editor"); return }
    input.stringValue = "接口超时 · 对照右图的 502"
    check(input.font?.pointSize == 21, "board font matches screenshot size")
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        check(await clickHint("文字大小"), "open font picker during inline editing")
        check(await clickHint("文字大小 · 27 pt"), "pick board font size")
    } else {
        doc.updateTextStyle(size: 27)
    }
    check(input.font?.pointSize == 27 && input.stringValue.hasPrefix("接口超时"), "adjust inline board type")
    doc.updateTextStyle(size: 21)
    doc.finishText()
    check(doc.marks.count == 4 && doc.marks.last?.space == nil && doc.marks.last?.text == input.stringValue, "board text stays independent")
    doc.choose(.select)
    let annotated = doc.marks
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        let names: Set<String> = [a.name, b.name]
        let pointA = CGPoint(x: a.frame.minX + 42, y: a.frame.minY + 19)
        let pointB = CGPoint(x: placed[1].frame.minX + 42, y: placed[1].frame.minY + 19)
        gesture(CGPoint(x: 10, y: 10), pointB.x, pointB.y)
        check(doc.selection == names && canvas.selectedCount == 2, "marquee selects intersecting cards")
        gesture(pointB, flags: .shift)
        check(doc.selection == [a.name], "shift removes selected card")
        let solo = doc.composite(full: true, selectedOnly: true)
        check(solo?.width == Int((a.frame.width + 32) * 2), "selected PNG excludes unselected card and outgoing arrow")
        gesture(pointB, flags: .command)
        check(doc.selection == names, "command adds card")
        gesture(pointA, -60, 23)
        check(doc.cards[0].frame.minX == 10 && doc.cards[1].frame.minX == placed[1].frame.minX - 10 &&
            doc.cards[1].offset == placed[1].offset && doc.cards[1].zoom == placed[1].zoom, "group clamps as one and retains viewports")
        check(arrow.project(doc.cards)?.contains(CGPoint(x: tail.x - 10, y: tail.y + 23)) == true, "connector follows selected group")
        doc.undoLayout()
        check(doc.cards == placed && doc.selection == names, "one undo restores group")
        doc.applyBatch(.row)
        check(doc.cards[1].frame.minX == doc.cards[0].frame.maxX + 20 && doc.cards[1].zoom == placed[1].zoom, "batch row preserves zoom")
        doc.undoLayout()
        doc.applyBatch(.reset)
        check(doc.cards.allSatisfy { $0.zoom == 1 }, "batch resets all image views")
        doc.undoLayout()
        gesture(CGPoint(x: 10, y: 10))
        check(doc.selection.isEmpty, "background clears selection")
        let all = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        check(window.performKeyEquivalent(with: all) && doc.selection == names, "command A selects cards")
        let beforePin = board.changeCount
        doc.sendCollage(.pin)
        check(controller.pins.count == 1 && board.changeCount == beforePin && doc.selection == names,
              "pin selected collage without copying or losing selection")
        (controller.pins.first?.contentView as? PinnedShot)?.dismiss()
        try? await Task.sleep(for: .milliseconds(200))
        if let view = window.contentView { saveSample(view, name: "board-multi") }
        if let selectedPNG = doc.composite(full: true, selectedOnly: true)?.shotPNG {
            try? selectedPNG.write(to: URL(fileURLWithPath: ".build/board-selection.png"))
            check(selectedPNG != doc.composite(full: true)?.shotPNG, "selected collage excludes independent text")
        } else { check(false, "export selection") }
        gesture(CGPoint(x: 10, y: 10))
        check(doc.cards == placed && doc.marks == annotated, "batch undo preserves annotations and original layout")
    }
    let old = #"{"id":"12345678-1234-1234-1234-123456789ABC","tool":"t","color":"深灰","width":3,"highlight":false,"points":[[42,30]],"text":"旧标注"}"#
    let legacy = try? JSONDecoder().decode(BoardInk.self, from: Data(old.utf8))
    check(legacy?.color == .gray && legacy?.fontSize == 18, "old board names and text size remain readable")
    check(annotated.last?.fontSize == 21 && annotated.last?.color == .custom(Swatch.hex("1671EE")!), "preserve new font and hex color")
    try? await Task.sleep(for: .milliseconds(300))
    if ProcessInfo.processInfo.arguments.contains("--board-preview"),
       let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/annotated-board.png"))
    }
    sample("MEM annotated")
    let export = NSPasteboard.withUniqueName()
    check(doc.copyVisible(to: export) && export.data(forType: .png) != nil, "copy annotated viewport")
    if ProcessInfo.processInfo.arguments.contains("--board-preview") {
        try? export.data(forType: .png)?.write(to: URL(fileURLWithPath: ".build/ink-output.png"))
    }
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        if ProcessInfo.processInfo.arguments.contains("--dark-appearance") {
            let dark = doc.composite(full: true)?.shotPNG
            Appearance.shared.look = Look(mode: .light, accent: .rose)
            check(dark != nil && dark == doc.composite(full: true)?.shotPNG, "theme independent full PNG")
            Appearance.shared.look = Look(mode: .dark, accent: .violet)
        }
        let visible = doc.visibleRect
        gesture(CGPoint(x: smaller.frame.minX + 55, y: smaller.frame.minY + 18), visible.width + 48, 0)
        doc.scroll(visible.origin)
        doc.refresh()
        for _ in 0..<100 where doc.previewCount == 0 { try? await Task.sleep(for: .milliseconds(20)) }
        check(!doc.cards[1].frame.intersects(doc.visibleRect) && doc.previewCount == 1, "second card outside viewport")
        guard let whole = doc.composite(full: true) else { print("FAIL full board composite"); exit(1) }
        check(CGFloat(whole.width) > visible.width * 2 && doc.previewCount == 1, "export offscreen without changing preview cache")
        try? whole.shotPNG?.write(to: URL(fileURLWithPath: ".build/whole-board.png"))
        let spread = doc.cards
        func command(_ key: String, _ code: UInt16) -> Bool {
            window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
        }
        check(command("0", 29), "fit shortcut handled")
        try? await Task.sleep(for: .milliseconds(350))
        check(canvas.viewScale < 1 && spread.allSatisfy { doc.visibleRect.contains($0.frame) }, "fit all cards into window")
        doc.choose(.rectangle)
        panBoard(note, dx: 24, dy: -12)
        let pinned = doc.convert(note, to: nil)
        let fitted = canvas.viewScale
        doc.scaleBoard(to: fitted * 1.1, anchor: note)
        let projected = doc.convert(note, to: nil)
        check(hypot(projected.x - pinned.x, projected.y - pinned.y) < 2, "zoom keeps pointer after canvas pan")
        doc.scaleBoard(to: fitted, anchor: note)
        panBoard(note, dx: -24, dy: 12)
        doc.choose(.select)
        check(doc.cards == spread && doc.marks == annotated, "canvas zoom preserves image view and ink")
        check(doc.composite(full: true)?.width == whole.width, "whole export independent of zoom")
        let viewport = doc.composite(full: false)
        check(viewport?.width == Int(ceil(visible.width * window.backingScaleFactor))
              && viewport?.height == Int(ceil(visible.height * window.backingScaleFactor)), "viewport copy keeps screen resolution")
        if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/board-fit.png"))
        }
        check(command("1", 18) && canvas.viewScale == 1, "reset board scale")
        let clicked = await clickHint("放大画板")
        check(clicked && canvas.viewScale == 1.25, "click board zoom button")
        check(command("-", 27) && canvas.viewScale == 1, "zoom out shortcut")
        doc.scroll(.zero)
        let anchor = CGPoint(x: 150, y: 130)
        let beforeZoom = doc.convert(anchor, to: nil)
        doc.scaleBoard(to: 2, anchor: anchor)
        let afterZoom = doc.convert(anchor, to: nil)
        check(hypot(beforeZoom.x - afterZoom.x, beforeZoom.y - afterZoom.y) < 2, "board zoom anchored at pointer")
        doc.scaleBoard(to: 1)
        doc.scroll(.zero)
        doc.undoLayout()
        check(doc.cards == placed && doc.marks == annotated, "full export keeps zoom and marks")
        for _ in 0..<100 where doc.previewCount != 2 { try? await Task.sleep(for: .milliseconds(20)) }
    }
    sample("MEM copied")
    export.releaseGlobally()
    gesture(CGPoint(x: note.x + 8, y: note.y + 6), 20, 0)
    check(doc.marks.last?.points.first?.x == note.x + 20 && doc.cards == placed, "move selected note")
    doc.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 51)!)
    check(doc.marks.count == 3, "delete selected mark")
    doc.undoLayout()
    doc.undoLayout()
    check(doc.marks == annotated, "undo note move")
    doc.eraseInk()
    check(doc.marks.isEmpty && doc.cards == placed, "clear marks preserves cards")
    doc.undoLayout()
    check(doc.marks == annotated, "restore annotations")
    gesture(CGPoint(x: smaller.frame.maxX - 72, y: smaller.frame.minY + 18))
    check(doc.cards[1] == smaller, "badge resets inner view")
    doc.undoLayout()
    check(doc.cards == placed, "undo reset")
    doc.arrange(stacked: true)
    check(doc.cards[1].frame.minY > doc.cards[0].frame.maxY, "stack comparison")
    doc.undoLayout()
    check(doc.cards == placed, "undo arrangement restores views")
    sample("MEM before close")
    window.close()
    check(doc.previewCount == 0, "release board previews on close")
    sample("MEM closed")
    hooks.launch(.canvas)
    check(canvas.files.count == 2 && canvas.window?.isVisible == true, "reopen populated board")
    try? await Task.sleep(for: .milliseconds(350))
    check(canvas.document === doc && canvas.document?.cards == placed, "reopen restores positions and independent zoom")
    let inkURL = saved.deletingLastPathComponent().appendingPathComponent("annotations.json")
    check((try? JSONDecoder().decode([BoardInk].self, from: Data(contentsOf: inkURL))) == annotated && doc.marks == annotated, "annotation persistence")
    check((try? Data(contentsOf: saved)) == originalPNG, "annotating keeps PNG intact")
    let layoutURL = saved.deletingLastPathComponent().appendingPathComponent("layout.json")
    check((try? JSONDecoder().decode([BoardCard].self, from: Data(contentsOf: layoutURL))) == placed, "persist layout separately from PNGs")
    if ProcessInfo.processInfo.arguments.contains("--board-repeat") {
        for i in 1...10 {
            canvas.window?.close()
            hooks.launch(.canvas)
            for _ in 0..<100 where canvas.document?.previewCount != 2 { try? await Task.sleep(for: .milliseconds(20)) }
            check(canvas.document?.cards == placed && canvas.document?.previewCount == 2, "board cycle " + String(i))
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            print("board footprint MB", Double(info.phys_footprint) / 1e6)
            canvas.document?.zoom(at: center, factor: 1.15)
            canvas.document?.undoLayout()
            try? await Task.sleep(for: .milliseconds(150))
        }
    }
    sample("MEM reopened")
    canvas.load([saved], action: .pin)
    await waitForLoad()
    check(controller.pins.count == 1 && canvas.files.count == 2, "pin board original without modifying board")
    (controller.pins.first?.contentView as? PinnedShot)?.dismiss()
    canvas.load([saved], action: .annotate)
    await waitForLoad()
    check(controller.active && canvas.files.count == 2, "annotate board image without changing original")
    key(controller.canvas!, 53)
    canvas.window?.close()
    if ProcessInfo.processInfo.arguments.contains("--shot-only") {
        canvas.open()
        canvas.document?.scaleBoard(to: 0.75)
        canvas.window?.close()
        try? await Task.sleep(for: .milliseconds(650))
        canvas.open()
        try? await Task.sleep(for: .milliseconds(350))
        check(canvas.document !== doc && canvas.document?.enclosingScrollView?.magnification == 0.75 &&
              canvas.document?.cards == placed, "restore scale after rebuilding board window")
        if let current = canvas.document, let panel = canvas.window {
            let rootFolder = saved.deletingLastPathComponent()
            let baseline = current.marks
            canvas.newPage()
            check(canvas.pageTitle == "画板 2", "quick create second board")
            canvas.newPage()
            check(canvas.catalog.pages.count == 3 && canvas.pageTitle == "画板 3", "quick create third board")
            canvas.forgetEmptyPage()
            canvas.switchPage(canvas.catalog.pages[1].id)
            let pageID = canvas.catalog.current
            check(pageID != nil && current.cards.isEmpty && current.marks.isEmpty && canvas.viewScale == 1, "new board isolated")
            try? canvas.add(image, notify: false)
            current.sync()
            canvas.setPageName("第三版", create: false)
            canvas.flush()
            let restarted = ShotBoard(testing: true, testRoot: rootFolder)
            check(restarted.pageTitle == "第三版" && restarted.files.count == 1 && restarted.layout.count == 1, "persist active page and rename")
            canvas.switchPage(nil)
            check(current.cards == placed && current.marks == baseline && canvas.viewScale == 0.75, "restore default board with ink and scale")
            try? await Task.sleep(for: .milliseconds(350))
            if let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/board-tabs.png"))
            }
            current.confirmClear()
            guard let sheet = panel.attachedSheet else { check(false, "clear confirmation"); return }
            panel.endSheet(sheet, returnCode: .alertSecondButtonReturn)
            try? await Task.sleep(for: .milliseconds(400))
            check(current.cards.isEmpty && current.marks.isEmpty && canvas.removedCount == 2, "clear all cards and ink")
            canvas.switchPage(pageID)
            check(current.cards.count == 1, "clear leaves other page intact")
            canvas.switchPage(nil)
            current.undoLayout()
            check(current.cards == placed && current.marks == baseline, "undo clear after page switch")
            for _ in 0..<100 where current.previewCount != 2 { try? await Task.sleep(for: .milliseconds(20)) }
            check(current.previewCount == 2, "switch reloads both previews")
            current.selectCards()
            try? await Task.sleep(for: .milliseconds(150))
            current.applyBatch(.equalWidth)
            check(current.cards[0].frame.width == current.cards[1].frame.width && current.cards[1].zoom == placed[1].zoom, "equalize widths preserving image zoom")
            current.undoLayout()
            current.applyBatch(.equalHeight)
            check(current.cards[0].frame.height == current.cards[1].frame.height, "equalize heights")
            current.undoLayout()
            let options = BoardExport(layout: .row, background: .clear, padding: 32, gap: 40)
            guard let result = current.composite(full: true, selectedOnly: true, options: options) else { check(false, "custom export"); return }
            let expected = Int(ceil(placed[0].frame.width + placed[1].frame.width + 104)) * 2
            check(result.width == expected && NSBitmapImageRep(cgImage: result).colorAt(x: 0, y: 0)?.alphaComponent == 0, "transparent padding and exact spacing")
            check(current.cards == placed && current.marks == baseline, "export doesn't rearrange board")
            var format = BoardExport()
            format.format = .jpeg
            let jpeg = try? format.data(result)
            check(jpeg.flatMap { NSBitmapImageRep(data: $0) }?.pixelsWide == result.width, "JPEG roundtrip")
            format.format = .pdf
            let pdf = try? format.data(result)
            check(pdf.flatMap { NSPDFImageRep(data: $0) }?.pageCount == 1, "one-page PDF")
            if ProcessInfo.processInfo.arguments.contains("--board-preview") {
                try? result.shotPNG?.write(to: URL(fileURLWithPath: ".build/custom-collage.png"))
                if let view = panel.contentView { saveSample(view, name: "pages-board") }
                let optionsView = NSHostingView(rootView: ExportOptions(board: canvas, visible: .constant(true))
                    .fixedSize().background(Color(nsColor: .windowBackgroundColor)))
                let sample = NSPanel(contentRect: CGRect(origin: .zero, size: optionsView.fittingSize),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
                sample.contentView = optionsView
                sample.orderFront(nil)
                optionsView.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(150))
                saveSample(optionsView, name: "export-options")
                sample.orderOut(nil)
            }
            current.confirmRemoval()
            guard let cancel = panel.attachedSheet else { check(false, "batch confirmation"); return }
            panel.endSheet(cancel, returnCode: .alertFirstButtonReturn)
            try? await Task.sleep(for: .milliseconds(400))
            check(canvas.files.count == 2 && current.selection.count == 2, "cancel preserves files and selection")
            current.confirmRemoval()
            guard let remove = panel.attachedSheet else { check(false, "batch removal"); return }
            panel.endSheet(remove, returnCode: .alertSecondButtonReturn)
            try? await Task.sleep(for: .milliseconds(400))
            check(canvas.files.isEmpty && current.cards.isEmpty && current.selection.isEmpty, "confirmed removal clears selected copies")
            let recovery = ShotBoard(testing: true, testRoot: rootFolder)
            check(recovery.removedCount == 2 && recovery.files.isEmpty, "recovery survives restart")
            let corrupt = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: corrupt) }
            do {
                try FileManager.default.createDirectory(at: corrupt, withIntermediateDirectories: true)
                let card = try JSONSerialization.jsonObject(with: JSONEncoder().encode(placed[0]))
                let record: [String: Any] = ["names": [placed[0].name], "layout": [card, card], "marks": [], "markOrder": []]
                try JSONSerialization.data(withJSONObject: record).write(to: corrupt.appending(path: "removed.json"))
                check(ShotBoard(testing: true, testRoot: corrupt).removedCount == 0, "reject duplicate cards in removal record")
            } catch { check(false, "prepare corrupt removal record") }
            current.undoLayout()
            check(current.cards == placed && current.marks == baseline, "undo removal restores positions and annotations")
            canvas.switchPage(pageID)
            check(current.cards.count == 1 && canvas.removedCount == 0, "deletion isolated per board")
            let oldCard = current.cards[0]
            canvas.removeFiles(canvas.files, includingAllMarks: true)
            try? canvas.add(image, notify: false)
            current.sync()
            let added = current.cards[0]
            canvas.restoreRemoval()
            check(current.cards.count == 2 && current.cards.first == oldCard &&
                  current.cards.last?.name == added.name && !current.cards[1].frame.intersects(oldCard.frame),
                  "restoring old image keeps new image visible")
            let file = canvas.files[0]
            canvas.removeFiles(canvas.files)
            try? canvas.purgeRemoval()
            check(!FileManager.default.fileExists(atPath: file.path) && canvas.removedCount == 0, "permanent purge removes only staged copy")
            let note = BoardInk(tool: .text, color: .red, width: 3, highlight: false, points: [CGPoint(x: 80, y: 90)], text: "独立标注")
            canvas.saveMarks([note])
            current.reloadPage()
            current.confirmClear()
            guard let inkSheet = panel.attachedSheet else { check(false, "ink clear confirmation"); return }
            panel.endSheet(inkSheet, returnCode: .alertSecondButtonReturn)
            try? await Task.sleep(for: .milliseconds(400))
            check(current.marks.isEmpty && canvas.canRestore, "ink-only clear records recovery")
            let afterClear = ShotBoard(testing: true, testRoot: rootFolder)
            check(afterClear.clearedInk == [note], "ink recovery survives restart")
            canvas.switchPage(nil)
            canvas.switchPage(pageID)
            current.undoLayout()
            check(current.marks == [note] && !canvas.canRestore, "undo ink-only clear after page switch")
            current.eraseInk()
            canvas.forgetEmptyPage()
            check(canvas.catalog.pages.count == 1 && current.cards == placed, "forget empty page returns to original")
        }
        canvas.window?.close()
    }
    sample("MEM last close")
    canvas.removeFiles(canvas.files)
    check(canvas.marks.count == 1 && canvas.marks.first?.text.isEmpty == false, "remove cards prunes bound marks only")
    check(!controller.active && board.changeCount == unchanged && canvas.files.isEmpty, "board cleanup preserves clipboard")
}

// Isolated stress case. Keep the files when closing, as a real board does.
@MainActor
func checkBoardMemory(_ board: ShotBoard, sample: (String) -> Void) async {
    precondition(ProcessInfo.processInfo.arguments.contains("--smoke-test") && board.files.isEmpty)
    for i in 0..<10 {
        autoreleasepool {
            let context = CGContext(data: nil, width: 3840, height: 2160, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(gray: 0.96, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 3840, height: 2160))
            for line in 0..<100 {
                context.setFillColor(red: CGFloat(i) / 12, green: 0.4, blue: 0.7, alpha: 1)
                context.fill(CGRect(x: 80, y: 64 + line * 20, width: 500 + (line * 97 + i * 293) % 3000, height: 8))
            }
            try! board.add(context.makeImage()!, notify: false)
        }
    }
    sample("MEM 10x4K prepared")
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    for round in 1...3 {
        board.open()
        for _ in 0..<150 where (board.document?.previewCount ?? 0) < 2 { try? await Task.sleep(for: .milliseconds(20)) }
        guard let doc = board.document, doc.cards.count == 10, doc.previewCount >= 2 else { print("FAIL 4K open"); exit(1) }
        for card in doc.cards {
            doc.scrollToVisible(card.frame)
            try? await Task.sleep(for: .milliseconds(80))
        }
        doc.scrollToVisible(doc.cards[0].frame)
        for _ in 0..<150 where doc.previewCount < doc.cards.filter({ $0.frame.intersects(doc.visibleRect) }).count {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let frame = doc.cards[0].viewport
        doc.zoom(at: CGPoint(x: frame.midX, y: frame.midY), factor: 2)
        try? await Task.sleep(for: .milliseconds(450))
        sample("MEM 4K open " + String(round))
        guard doc.cards[0].zoom == 2, doc.copyVisible(to: pasteboard) else { print("FAIL 4K copy"); exit(1) }
        doc.undoLayout()
        board.window?.close()
        precondition(doc.previewCount == 0)
        try? await Task.sleep(for: .seconds(1))
        guard board.document == nil && board.window == nil else { print("FAIL idle board release"); exit(1) }
        sample("MEM 4K closed " + String(round))
        fflush(stdout)
    }
    print("PASS repeat 10x4K zoom and copy")
}
