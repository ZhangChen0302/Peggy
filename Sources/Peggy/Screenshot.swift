import AppKit
import ScreenCaptureKit
import PeggyCore

@MainActor
func peggyCaptureFilter(_ content: SCShareableContent, display: SCDisplay) -> SCContentFilter {
    let ids = JSONWindow.captureIDs
    let own = content.applications.filter { $0.processID == getpid() }
    let documents = content.windows.filter { ids.contains($0.windowID) && $0.owningApplication?.processID == getpid() }
    return SCContentFilter(display: display, excludingApplications: own, exceptingWindows: documents)
}

enum ShotAction: String, CaseIterable {
    case screenshot, shotCopy, shotPin, shotAgain, ocr, ocrReview, pickColor, pickSeries, scanQR, liveInk

    var isColor: Bool { self == .pickColor || self == .pickSeries }

    var isOCR: Bool { self == .ocr || self == .ocrReview }

    var title: String {
        switch self {
        case .liveInk: "屏幕标注"
        case .scanQR: "框选识别二维码"
        case .screenshot: "截图"
        case .shotCopy: "框选即复制"
        case .shotPin: "截图并钉屏"
        case .shotAgain: "再截同一区域"
        case .pickColor: "取色"
        case .pickSeries: "连续取色"
        case .ocr: "取字"
        case .ocrReview: "交互取字"
        }
    }
    var symbol: String {
        switch self {
        case .liveInk: "pencil.and.outline"
        case .scanQR: "qrcode.viewfinder"
        case .screenshot: "viewfinder"
        case .shotCopy: "doc.on.doc"
        case .shotPin: "pin.fill"
        case .shotAgain: "arrow.clockwise"
        case .pickColor: "eyedropper"
        case .pickSeries: "swatchpalette"
        case .ocr: "text.viewfinder"
        case .ocrReview: "text.magnifyingglass"
        }
    }
}

private final class ShotPanel: TranslationWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var onClose: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let canvas = firstResponder as? ShotCanvas, attachedSheet == nil,
           event.modifierFlags.intersection([.command, .option, .control]) == .command, event.keyCode == 6 {
            canvas.keyDown(with: event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func performClose(_ sender: Any?) {
        if let onClose { onClose() } else { super.performClose(sender) }
    }
}

@MainActor
final class Screenshot {
    private var palette: NSPanel?
    private var scrolling: ScrollCapture?
    private var overlay: NSPanel?
    private var capture: Task<Void, Never>?
    private var previous: (display: CGDirectDisplayID, frame: CGRect, pixels: CGSize, selection: CGRect)?
    private var currentDisplay: CGDirectDisplayID?
    private(set) var pins: [NSPanel] = []
    var active: Bool { overlay != nil || capture != nil || scrolling != nil }
    private weak var previewCanvas: ShotCanvas?
    var canvas: ShotCanvas? { overlay?.contentView as? ShotCanvas ?? previewCanvas }
    var shelve: ([NSPasteboardWriting]) -> Void = { _ in }
    var didFinish: () -> Void = {}
    private let testing = ProcessInfo.processInfo.arguments.contains("--smoke-test")
    lazy var pasteboard: NSPasteboard = testing ? .withUniqueName() : .general
    lazy var qr = QRTool(board: pasteboard) { [weak self] in self?.start(.scanQR) }
    lazy var reader = TextCapture(pasteboard)
    private let board: () -> ShotBoard
    private let defaults: UserDefaults
    lazy var colors = ColorShelf(defaults: defaults, board: pasteboard)
    var sampler: ColorSampler? { overlay?.contentView as? ColorSampler }
    init(defaults: UserDefaults, board: @escaping () -> ShotBoard) {
        self.defaults = defaults
        self.board = board
    }

    var allowed: (Peg) -> Bool = { _ in true }

    func start(_ action: ShotAction) {
        if let peg = Peg.owner(action.rawValue), !allowed(peg) { return }
        if action == .liveInk && palette != nil { cancel(); return }
        if action == .screenshot, palette != nil { canvas?.complete(.copy); return }
        if action == .screenshot, let scrolling { scrolling.finish(); return }
        guard !testing, !active, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main,
              let id = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return }
        if action == .liveInk { showLive(on: screen); return }
        if action.isOCR { reader.cancel() }
        captureScreen(action, screen: screen, displayID: id.uint32Value)
    }

    // WindowServer returns front-to-back Quartz coordinates, including on secondary displays.
    private static func windowTargets(_ display: CGRect) -> [CGRect] {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]] else { return [] }
        let ids = JSONWindow.captureIDs
        return windows.compactMap { info in
            let document = (info[kCGWindowNumber as String] as? CGWindowID).map(ids.contains) == true
            guard document || (info[kCGWindowLayer as String] as? Int == 0 && info[kCGWindowOwnerPID as String] as? Int32 != getpid()),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Self.localWindow(rect, display: display)
        }
    }

    static func localWindow(_ rect: CGRect, display: CGRect) -> CGRect? {
        let part = rect.intersection(display)
        guard part.width >= 32, part.height >= 24 else { return nil }
        return CGRect(x: part.minX - display.minX, y: display.maxY - part.maxY,
                      width: part.width, height: part.height)
    }

    private func captureScreen(_ action: ShotAction, screen: NSScreen, displayID: CGDirectDisplayID) {
        guard !testing, capture == nil else { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            error("需要屏幕录制权限", "请在系统设置的“隐私与安全性”中允许 Peggy 录制屏幕，再重新截图。若系统提示重新启动 Peggy，请按提示操作。", settings: true)
            return
        }
        capture = Task { [weak self] in
            guard let self else { return }
            defer { capture = nil; if overlay == nil && !Task.isCancelled { didFinish() } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw CocoaError(.fileReadUnknown) }
                let filter = peggyCaptureFilter(content, display: display)
                if #available(macOS 14.2, *) { filter.includeMenuBar = true }
                let config = SCStreamConfiguration()
                if action.isColor { config.colorSpaceName = CGColorSpace.sRGB }
                config.showsCursor = false
                config.width = Int((screen.frame.width * CGFloat(filter.pointPixelScale)).rounded())
                config.height = Int((screen.frame.height * CGFloat(filter.pointPixelScale)).rounded())
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                guard !Task.isCancelled else { return }
                if palette != nil {
                    copyLive(over: image)
                    return
                }
                currentDisplay = displayID
                var initial = CGRect.zero
                if action == .shotAgain, let previous, previous.display == displayID, previous.frame == screen.frame,
                   previous.pixels == CGSize(width: image.width, height: image.height) { initial = previous.selection }
                let snap = initial.isEmpty && [.screenshot, .shotAgain, .shotPin, .shotCopy].contains(action)
                let targets = snap ? Self.windowTargets(display.frame) : []
                present(image, screen: screen, action: action, initial: initial)
                canvas?.installWindows(targets, pointer: CGPoint(x: NSEvent.mouseLocation.x - screen.frame.minX, y: NSEvent.mouseLocation.y - screen.frame.minY))
            } catch {
                if !Task.isCancelled { self.error("无法获取当前屏幕", error.localizedDescription, settings: !CGPreflightScreenCaptureAccess()) }
            }
        }
    }

    private func error(_ title: String, _ reason: String, settings: Bool = false) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = reason
        alert.addButton(withTitle: settings ? "打开系统设置" : "好")
        if settings { alert.addButton(withTitle: "取消") }
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn && settings,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func annotate(_ image: CGImage) {
        guard allowed(.screenshot) else { error("截图已停用", "可在设置的挂件管理中启用。"); return }
        guard !active, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let fit = screen.visibleFrame.insetBy(dx: 32, dy: 80)
        let factor = min(fit.width / CGFloat(image.width), fit.height / CGFloat(image.height), 1)
        let width = CGFloat(image.width) * factor, height = CGFloat(image.height) * factor
        let frame = CGRect(x: fit.midX - screen.frame.minX - width / 2, y: fit.midY - screen.frame.minY - height / 2,
                           width: width, height: height)
        currentDisplay = nil
        present(image, screen: screen, initial: frame, imageFrame: frame)
    }

    func present(_ image: CGImage, screen: NSScreen, action: ShotAction = .screenshot,
                 initial: CGRect = .zero, imageFrame: CGRect? = nil) {
        let frame = screen.frame
        let local = CGRect(origin: .zero, size: frame.size)
        let visible = screen.visibleFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let window = ShotPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless],
                               backing: .buffered, defer: false, screen: screen)
        window.level = testing ? .floating : .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.hidesOnDeactivate = false
        window.hasShadow = false
        window.animationBehavior = .none
        window.setFrame(frame, display: false)
        overlay = window
        if action.isColor {
            let picker = ColorSampler(frame: local, image: image, shelf: colors, continuous: action == .pickSeries)
            picker.finish = { [weak self] in self?.cancel() }
            window.contentView = picker
            picker.move(to: window.convertPoint(fromScreen: NSEvent.mouseLocation))
        } else {
            let source = ShotFrame(image: image, bounds: imageFrame ?? local)
            let canvas = ShotCanvas(frame: local, visible: visible, source: source, defaults: defaults, initial: initial,
                                    quick: action == .shotCopy ? .copy : action == .shotPin ? .pin : action == .ocr ? .ocr : action == .ocrReview ? .ocrReview : action == .scanQR ? .qr : nil,
                                    canScroll: imageFrame == nil && (action == .screenshot || action == .shotAgain))
            window.contentView = canvas
            canvas.output = { [weak self] in self?.finish($0) }
        }
        if !testing { window.makeKeyAndOrderFront(nil) }
        window.makeFirstResponder(window.contentView)
    }

    func beginScroll(_ strip: ScrollStrip, screen: NSScreen) -> ScrollCapture {
        let session = ScrollCapture(strip: strip, pasteboard: pasteboard)
        scrolling = session
        session.done = { [weak self, weak session] result in
            guard let self, let session, self.scrolling === session else { return }
            self.scrolling = nil
            if let result { self.presentLong(result, screen: screen) }
            else { self.didFinish() }
        }
        return session
    }

    func presentLong(_ image: CGImage, screen: NSScreen) {
        let area = screen.visibleFrame.insetBy(dx: 30, dy: 30)
        let width = min(area.width, max(665, min(area.width * 0.68, CGFloat(image.width) / screen.backingScaleFactor)))
        let imageWidth = min(width, CGFloat(image.width))
        let size = CGRect(x: 0, y: 0, width: imageWidth, height: imageWidth * CGFloat(image.height) / CGFloat(image.width))
        let view = ShotCanvas(frame: size, visible: size, source: ShotFrame(image: image, bounds: size),
                              defaults: defaults, initial: size, preview: true)
        let bar = view.liveBar
        bar.removeFromSuperview()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = view
        let height = min(area.height * 0.88, max(160, size.height + 54))
        let frame = CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        let window = ShotPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        window.onClose = { [weak self] in self?.cancel() }
        window.title = "长截图"
        window.peggyLabel = "长截图"
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.contentMinSize = CGSize(width: 660, height: 140)
        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        window.contentView = root
        for child in [scroll, bar] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
        }
        NSLayoutConstraint.activate([
            bar.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            bar.topAnchor.constraint(equalTo: root.topAnchor, constant: 5),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 7),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        root.layoutSubtreeIfNeeded()
        view.scrollToVisible(CGRect(x: 0, y: size.maxY - 1, width: 1, height: 1))
        window.prepareTool(.longShot)
        overlay = window
        previewCanvas = view
        view.output = { [weak self] in self?.finish($0) }
        if !testing { window.recallPeggyWindow() }
        window.makeFirstResponder(view)
    }

    func screenChanged() {
        if previewCanvas != nil { return }
        if let scrolling, scrolling.displayUnchanged { return }
        // Showing the Dock or menu bar can change visibleFrame during selection.
        // Abort only if the display backing the frozen frame actually changed.
        if let overlay, let currentDisplay, NSScreen.screens.contains(where: {
            ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value == currentDisplay &&
            $0.frame == overlay.frame && $0.backingScaleFactor == overlay.backingScaleFactor
        }) { return }
        cancel()
    }

    func cancel() {
        canvas?.ink.close()
        palette?.orderOut(nil)
        palette = nil
        if let scrolling { scrolling.stop(); self.scrolling = nil; didFinish() }
        capture?.cancel()
        guard let overlay else { return }
        previewCanvas = nil
        overlay.orderOut(nil)
        overlay.contentView = nil
        self.overlay = nil
        currentDisplay = nil
        NSCursor.arrow.set()
        didFinish()
    }

    private func finish(_ action: ShotOutput) {
        guard action != .cancel else { cancel(); return }
        guard let canvas, let overlay else { return }
        let destination: Peg? = switch action {
        case .qr: .qr
        case .board: .canvas
        case .shelf: .shelf
        case .ocr, .ocrReview, .translate: .ocr
        default: nil
        }
        if let destination, !allowed(destination) {
            canvas.failure(destination.title + "已停用，请在挂件管理中启用")
            return
        }
        if action == .translate && !allowed(.translation) {
            canvas.failure("翻译已停用，请在挂件管理中启用")
            return
        }
        let rect = canvas.selection
        guard let image = canvas.source.render(rect, marks: canvas.marks) else {
            canvas.failure("生成图片失败，请调整范围"); return
        }
        switch action {
        case .copy:
            guard Self.copy(image, to: pasteboard) else { canvas.failure("复制失败，请重试"); return }
        case .pin:
            var target = overlay.convertToScreen(rect)
            if canvas.preview {
                let scale = min(1, overlay.frame.height / rect.height)
                target.size = CGSize(width: rect.width * scale, height: rect.height * scale)
            }
            pin(image, at: target)
        case .longShot:
            guard let id = currentDisplay, let screen = overlay.screen, image.height >= 120, image.width >= 80 else {
                canvas.failure("请框选更大的滚动区域"); return
            }
            guard image.height * image.width <= 20_000_000 else {
                canvas.failure("选区过大，请缩小后重试"); return
            }
            let frame = overlay.convertToScreen(rect)
            let pixels = canvas.source.geometry.crop(rect)
            cancel()
            let session = beginScroll(ScrollStrip(image), screen: screen)
            session.start(display: id, screen: screen, frame: frame, pixels: pixels, first: image)
            return
        case .qr:
            cancel()
            qr.read(image)
            return
        case .ocr, .ocrReview, .translate:
            cancel()
            reader.read(image, quick: action == .ocr, forTranslation: action == .translate)
            return
        case .save:
            let dialog = NSSavePanel()
            dialog.allowedContentTypes = [.png]
            dialog.nameFieldStringValue = "Peggy-\(Int(Date().timeIntervalSince1970)).png"
            dialog.level = .screenSaver
            NSApp.activate()
            guard dialog.runModal() == .OK, let url = dialog.url else { overlay.makeKey(); return }
            do { try Self.save(image, at: url) }
            catch { canvas.failure("保存失败，请重新选择位置"); return }
        case .shelf:
            let item = NSPasteboardItem()
            guard let png = image.shotPNG, item.setData(png, forType: .png) else { canvas.failure("无法生成截图"); return }
            cancel()
            shelve([item])
            return
        case .board:
            do { try board().add(image) }
            catch { canvas.failure("加入画板失败，请检查可用空间"); return }
        case .cancel: return
        }
        if let currentDisplay {
            previous = (currentDisplay, overlay.frame, canvas.source.geometry.pixels, rect)
        }
        cancel()
    }

    nonisolated static func save(_ image: CGImage, at url: URL) throws {
        guard let data = image.shotPNG else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url, options: .atomic)
    }

    static func copy(_ image: CGImage, to board: NSPasteboard) -> Bool {
        guard let data = image.shotPNG else { return false }
        let item = NSPasteboardItem()
        guard item.setData(data, forType: .png) else { return false }
        board.clearContents()
        return board.writeObjects([item])
    }

    func pinImported(_ image: CGImage) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let scale = min(1, area.width * 0.55 / CGFloat(image.width), area.height * 0.65 / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        pin(image, at: CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                              width: size.width, height: size.height))
    }

    private func pin(_ image: CGImage, at rect: CGRect) {
        let panel = ShotPanel(contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.peggyLabel = "钉屏截图"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = PinnedShot(image: image, size: rect.size)
        view.dismiss = { [weak panel, weak self] in
            panel?.orderOut(nil)
            self?.pins.removeAll { $0 === panel }
        }
        panel.onClose = view.dismiss
        view.copyImage = { [weak self] in
            if let self { _ = Self.copy(image, to: self.pasteboard) }
        }
        view.extract = { [weak self] in if self?.allowed(.ocr) == true { self?.reader.read(image) } }
        view.sendToBoard = { [weak self] in
            guard self?.allowed(.canvas) == true else { return }
            do { try self?.board().add(image) } catch { NSSound.beep() }
        }
        panel.contentView = view
        panel.setFrame(rect, display: true)
        pins.append(panel)
        if !testing { panel.orderFrontRegardless() }
    }
}

final class PinnedShot: NSView, NSDraggingSource {
    let image: CGImage
    private let original: CGSize
    private var hovering = false
    var dismiss: () -> Void = {}
    var copyImage: () -> Void = {}
    var extract: () -> Void = {}
    var sendToBoard: () -> Void = {}
    init(image: CGImage, size: CGSize) {
        self.image = image
        original = size
        super.init(frame: CGRect(origin: .zero, size: size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self))
        toolTip = "拖动移动 · 滚轮透明度 · ⌘滚轮缩放 · ⌥ 拖出图片 · 右键操作 · 双击关闭"
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.draw(image, in: bounds)
        if hovering {
            let text = " \(image.width) × \(image.height) px · \(Int((bounds.width / original.width * 100).rounded()))% "
            (text as NSString).draw(at: CGPoint(x: 4, y: 4), withAttributes: [.foregroundColor: NSColor.white,
                .backgroundColor: NSColor.black.withAlphaComponent(0.75), .font: NSFont.systemFont(ofSize: 12)])
        }
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { dismiss(); return }
        if event.modifierFlags.contains(.option), let png = image.shotPNG {
            let writer = NSPasteboardItem()
            writer.setData(png, forType: .png)
            let item = NSDraggingItem(pasteboardWriter: writer)
            item.setDraggingFrame(bounds, contents: NSImage(cgImage: image, size: bounds.size))
            beginDraggingSession(with: [item], event: event, source: self)
            return
        }
        window?.makeKey()
        window?.makeFirstResponder(self)
        window?.performDrag(with: event)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { dismiss() }
        else if event.keyCode == 8 && event.modifierFlags.contains(.command) { copyImage() }
        else { super.keyDown(with: event) }
    }
    override func scrollWheel(with event: NSEvent) {
        guard let window else { return }
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.005 : 0.05)
        if event.modifierFlags.contains(.command) { zoom(bounds.width / original.width + delta) }
        else { window.alphaValue = min(1, max(0.18, window.alphaValue + delta)) }
    }
    private func zoom(_ factor: CGFloat) {
        guard let window else { return }
        let size = min(4, max(0.15, factor))
        let w = original.width * size, h = original.height * size
        window.setFrame(CGRect(x: window.frame.midX - w/2, y: window.frame.midY - h/2, width: w, height: h), display: true)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        for (i, name) in ["复制", "加入画板", "重置缩放与透明度", "取字…", "关闭钉屏"].enumerated() {
            let item = menu.addItem(withTitle: name, action: #selector(performItem(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
        }
        return menu
    }
    @objc private func performItem(_ item: NSMenuItem) {
        switch item.tag {
        case 0: copyImage()
        case 1: sendToBoard()
        case 2: zoom(1); window?.alphaValue = 1
        case 3: extract()
        default: dismiss()
        }
    }
}

extension Screenshot {
    func copyLive(over image: CGImage) {
        guard let canvas, canvas.live else { return }
        let frame = ShotFrame(image: image, bounds: canvas.bounds)
        guard let result = frame.render(canvas.bounds, marks: canvas.marks), Self.copy(result, to: pasteboard) else {
            error("无法复制标注截图", "标注已保留，请重试。")
            return
        }
        cancel()
    }

    func showLive(on screen: NSScreen) {
        guard !active, let pixel = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage() else { return }
        let frame = screen.frame
        let bounds = CGRect(origin: .zero, size: frame.size)
        let window = ShotPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.setFrame(frame, display: false)
        currentDisplay = (screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value
        let canvas = ShotCanvas(frame: bounds, visible: bounds, source: ShotFrame(image: pixel, bounds: bounds),
                                defaults: defaults, initial: bounds, live: true)
        canvas.output = { [weak self] action in
            guard let self else { return }
            if action == .copy, let id = self.currentDisplay {
                self.captureScreen(.screenshot, screen: screen, displayID: id)
            } else { self.cancel() }
        }
        window.contentView = canvas
        window.acceptsMouseMovedEvents = true
        let bar = canvas.liveBar
        bar.removeFromSuperview()
        let size = bar.fittingSize
        let tools = NSPanel(contentRect: CGRect(x: screen.visibleFrame.midX - size.width / 2,
            y: screen.visibleFrame.minY + 28, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        tools.contentView = bar
        tools.isMovableByWindowBackground = true
        for panel in [window, tools] {
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hidesOnDeactivate = false
            panel.hasShadow = panel === tools
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        }
        tools.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        overlay = window
        palette = tools
        if !testing { window.makeKeyAndOrderFront(nil); tools.orderFrontRegardless() }
        window.makeFirstResponder(canvas)
    }
}
