import SwiftUI
import PeggyCore

enum ShotOutput { case copy, pin, save, board, shelf, ocr, ocrReview, translate, qr, longShot, cancel }

private final class MarkText: NSTextView {
    var finish: ((Bool) -> Void)?
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            if event.keyCode == 53 { finish?(false); return }
            if event.keyCode == 36 && event.modifierFlags.contains(.command) { finish?(true); return }
        }
        super.keyDown(with: event)
    }
}

final class ShotCanvas: NSView {
    let preview: Bool
    let live: Bool
    let canScroll: Bool
    var liveBar: NSView { bar }
    let source: ShotFrame
    let visible: CGRect
    var output: ((ShotOutput) -> Void)?
    var quick: ShotOutput?
    private(set) var selection = CGRect.zero
    private(set) var marks: [ShotMark] = []
    private(set) var tool = ShotTool.select
    private let bar = NSStackView()
    private var buttons: [ShotTool: NSButton] = [:]
    private weak var copyButton: NSButton?
    private var undoButton: NSButton!
    private var colorButton: NSButton!
    private var widthButton: NSButton!
    let ink: InkPalette
    private var widths: [InkSize: CGFloat] = [:]
    private var stroke: CGFloat { widths[InkSize(tool)] ?? 3 }
    private var pointer: CGPoint?
    private var windows: [CGRect] = []
    private var clickTarget: CGRect?
    private var bypass = false
    var hoveredWindow: CGRect? {
        guard selection.isEmpty, drag == nil, !bypass, let pointer else { return nil }
        return windows.first { $0.contains(pointer) }
    }

    func installWindows(_ targets: [CGRect], pointer: CGPoint) {
        guard !targets.isEmpty else { return }
        windows = targets
        self.pointer = pointer
        bypass = NSEvent.modifierFlags.contains(.option)
        needsDisplay = true
    }

    override func flagsChanged(with event: NSEvent) {
        bypass = event.modifierFlags.contains(.option)
        if selection.isEmpty { needsDisplay = true }
        super.flagsChanged(with: event)
    }

    private var draft: ShotMark?
    private var textInput: MarkText?
    private var editingIndex: Int?
    private var badge = CGRect.zero
    private var showPoints = false
    private var undoStack = [[ShotMark]]()
    private var redoStack = [[ShotMark]]()
    private var redoButton: NSButton!
    private var picked: Int?
    private var activeTool: ShotTool { picked.map { marks[$0].tool } ?? tool }

    private func record() {
        undoStack.append(marks)
        if undoStack.count > 40 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func focusMark(_ index: Int?) {
        picked = index
        if let index { ink.reflect(.from(marks[index].color)) }
        colorButton.isHidden = !live && (activeTool == .select || activeTool == .mosaic)
        widthButton.isHidden = !live && activeTool == .select
        refreshColor()
        refreshWidth()
        positionBar()
        needsDisplay = true
    }

    private func updatePicked(color: NSColor? = nil, width: CGFloat? = nil) {
        guard let i = picked, drag == nil else { return }
        record()
        if let color { marks[i].color = color }
        if let width {
            marks[i].width = width
            if marks[i].tool == .mosaic {
                marks[i].mosaic = source.pixelate(marks[i].frame, block: InkSize.mosaic.points(width))
            }
        }
        focusMark(i)
    }
    private var status = ""
    private enum Drag {
        case box(CGPoint)
        case move(CGPoint, CGRect)
        case edge(Int, CGRect)
        case mark
        case edit(Int, CGPoint, Int?)
    }
    private var drag: Drag?
    private var area: CGRect { source.geometry.bounds }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { !live }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(frame: CGRect, visible: CGRect, source: ShotFrame, defaults: UserDefaults, initial: CGRect = .zero, quick: ShotOutput? = nil, live: Bool = false, canScroll: Bool = false, preview: Bool = false) {
        ink = InkPalette(defaults)
        self.preview = preview
        self.live = live
        self.canScroll = canScroll
        self.source = source
        self.visible = visible
        self.quick = quick
        super.init(frame: frame)
        ink.changed = { [weak self] color in
            guard let self else { return }
            self.updatePicked(color: color.color)
            self.refreshColor()
            if let input = self.textInput {
                self.draft?.color = color.color
                input.textColor = color.color
                self.window?.makeFirstResponder(input)
            }
            if self.live && self.tool == .passthrough { self.select(.pen) }
            self.window?.makeKey()
        }
        buildBar()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshBar), name: Appearance.changed, object: nil)
        setSelection(initial)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func button(_ symbol: String, _ label: String, _ action: Selector, title: String = "") -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(named: NSImage.actionTemplateName)!
        let button = HintButton(image: image, target: self, action: action)
        button.isBordered = false
        button.hint = label
        button.contentTintColor = .labelColor
        button.wantsLayer = true
        button.layer?.cornerRadius = 7
        if !title.isEmpty {
            button.title = title
            button.imagePosition = .imageLeading
            button.font = .systemFont(ofSize: 12, weight: .medium)
        }
        button.widthAnchor.constraint(equalToConstant: title.isEmpty ? 30 : 72).isActive = true
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        bar.addArrangedSubview(button)
        return button
    }

    private func divider() {
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 21).isActive = true
        bar.addArrangedSubview(line)
    }

    private func buildBar() {
        bar.orientation = .horizontal
        bar.spacing = 3
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 12
        bar.layer?.shadowColor = NSColor.black.cgColor
        bar.layer?.shadowOpacity = 0.25
        bar.layer?.shadowRadius = 6
        bar.layer?.shadowOffset = CGSize(width: 0, height: -2)
        addSubview(bar)
        for t in ShotTool.allCases where (live ? t != .mosaic : t != .passthrough) { buttons[t] = button(t.symbol, t.rawValue, #selector(pick(_:))) }
        divider()
        colorButton = button("circle.fill", "选择标注颜色", #selector(showColors))
        widthButton = button("lineweight", "切换粗细、字号或马赛克颗粒", #selector(showWidths))
        undoButton = button("arrow.uturn.backward", "撤销 ⌘Z", #selector(undoMark))
        redoButton = button("arrow.uturn.forward", "重做 ⇧⌘Z", #selector(redoMark))
        divider()
        if live {
            _ = button("camera", "复制带标注的屏幕 · ⌘C 或回车", #selector(copyResult), title: "截图")
            _ = button("eraser", "清空标注 · 可撤销", #selector(clearLive))
            _ = button("xmark", "退出标注 · Esc", #selector(cancel))
            select(.pen)
            return
        }
        if canScroll { _ = button("arrow.up.and.down.square", "滚动长截图", #selector(scrollShot), title: "长截图") }
        _ = button("text.viewfinder", "取字并校对", #selector(extract))
        _ = button("ellipsis.circle", "取字并翻译、识别二维码、文件中转", #selector(moreActions(_:)))
        _ = button("pin", "钉在屏幕上", #selector(pin))
        _ = button("rectangle.on.rectangle", "加入画板", #selector(addToBoard))
        _ = button("square.and.arrow.down", "另存为 PNG ⌘S", #selector(save))
        divider()
        _ = button("xmark", "取消 Esc", #selector(cancel))
        let copy = button("checkmark.circle.fill", "复制到剪贴板 ↩", #selector(copyResult))
        copyButton = copy
        select(.select)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshBar()
    }

    @objc private func refreshBar() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = NSColor(Color.peggyAccent)
            bar.layer?.backgroundColor = NSColor(Color.paper).cgColor
            copyButton?.contentTintColor = accent
            for (key, item) in buttons {
                item.contentTintColor = key == tool ? accent : .labelColor
                item.layer?.backgroundColor = key == tool ? accent.withAlphaComponent(0.16).cgColor : nil
            }
        }
        needsDisplay = true
    }

    @objc func clearLive() {
        finishText(true)
        guard live, drag == nil, !marks.isEmpty else { return }
        record()
        picked = nil
        marks.removeAll()
        focusMark(nil)
    }

    func select(_ next: ShotTool) {
        guard drag == nil, (live ? next != .mosaic : next != .passthrough) else { return }
        if live {
            window?.ignoresMouseEvents = next == .passthrough
            if next != .passthrough, window?.isVisible == true { window?.makeKey() }
        }
        finishText(true)
        tool = next
        refreshBar()
        focusMark(nil)
        window?.makeFirstResponder(self)
        positionBar()
        needsDisplay = true
    }

    @objc private func pick(_ button: NSButton) {
        if let item = buttons.first(where: { $0.value === button }) { select(tool == item.key ? .select : item.key) }
    }
    @objc func showColors() { ink.toggle(from: colorButton, restore: self) }

    private func refreshColor() {
        let color = ink.current
        colorButton.image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            let circle = NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 12, height: 12))
            color.color.setFill()
            circle.fill()
            NSColor.black.withAlphaComponent(0.24).setStroke()
            circle.stroke()
            return true
        }
        (colorButton as? HintButton)?.hint = "选择标注颜色 · " + color.value(.hex)
    }

    private var displayedWidth: CGFloat { picked.map { marks[$0].width } ?? draft?.width ?? stroke }

    private func refreshWidth() {
        let kind = InkSize(activeTool)
        (widthButton as? HintButton)?.hint = kind.rawValue + " · " + kind.label(displayedWidth)
    }

    @objc func showWidths() {
        ink.widths(from: widthButton, restore: self, kind: InkSize(activeTool), current: displayedWidth) { [weak self] in
            self?.chooseWidth($0)
        }
    }

    func chooseWidth(_ value: CGFloat) {
        if picked != nil { updatePicked(width: value); window?.makeKey(); return }
        widths[InkSize(tool)] = value
        if let input = textInput {
            draft?.width = value
            input.font = draft?.font
            window?.makeFirstResponder(input)
        }
        if live && tool == .passthrough { select(.pen) }
        refreshWidth()
        window?.makeKey()
    }

    @objc private func undoMark() { restore(redo: false) }
    @objc private func redoMark() { restore(redo: true) }
    private func restore(redo: Bool) {
        guard drag == nil else { return }
        finishText(false)
        guard let state = redo ? redoStack.popLast() : undoStack.popLast() else { return }
        if redo { undoStack.append(marks) } else { redoStack.append(marks) }
        picked = nil
        marks = state
        focusMark(nil)
    }
    @objc private func scrollShot() {
        finishText(true)
        guard marks.isEmpty else { failure("请先撤销标注，拼接完成后再标注"); return }
        complete(.longShot)
    }
    @objc private func extract() { complete(.ocrReview) }
    @objc private func moreActions(_ button: NSButton) {
        let menu = NSMenu()
        for (title, action) in [("取字并翻译…", #selector(translateImage)), ("识别二维码", #selector(scanCode)),
                                ("放入文件中转", #selector(shelve))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.maxY), in: button)
    }
    @objc private func translateImage() { complete(.translate) }
    @objc private func scanCode() { complete(.qr) }
    @objc private func shelve() { complete(.shelf) }
    @objc private func pin() { complete(.pin) }
    @objc private func addToBoard() { complete(.board) }
    @objc private func save() { complete(.save) }
    @objc private func cancel() { complete(.cancel) }
    @objc private func copyResult() {
        if let quick, quick == .ocr || quick == .ocrReview || quick == .qr { complete(quick) }
        else { complete(.copy) }
    }

    func complete(_ action: ShotOutput) {
        guard !live || action == .cancel || action == .copy else { return }
        finishText(action != .cancel)
        if action == .cancel || !selection.isEmpty { output?(action) }
    }

    func failure(_ message: String) { status = message; needsDisplay = true }

    private func positionBar() {
        bar.isHidden = selection.isEmpty || drag != nil
        guard !bar.isHidden else { return }
        redoButton.isEnabled = !redoStack.isEmpty
        undoButton.isEnabled = !undoStack.isEmpty || textInput != nil
        bar.layoutSubtreeIfNeeded()
        let size = bar.fittingSize
        if preview { return }
        if live { bar.setFrameSize(size); return }
        bar.frame = source.geometry.toolbar(for: selection, size: size, visible: visible)
    }

    func setSelection(_ rect: CGRect) {
        selection = source.geometry.rect(for: source.geometry.crop(rect))
        positionBar()
        needsDisplay = true
    }

    private var handles: [CGPoint] {
        let r = selection
        return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY),
                CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    private func handle(_ p: CGPoint) -> Int? {
        guard !live && !preview && !selection.isEmpty && selection.insetBy(dx: -5, dy: -5).contains(p) else { return nil }
        if let i = handles.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= 6 }) { return i }
        if abs(p.x - selection.minX) < 4 { return 3 }
        if abs(p.x - selection.maxX) < 4 { return 4 }
        if abs(p.y - selection.minY) < 4 { return 1 }
        if abs(p.y - selection.maxY) < 4 { return 6 }
        return nil
    }

    private func resize(_ r: CGRect, _ index: Int, _ p: CGPoint) -> CGRect {
        let x1 = [0, 3, 5].contains(index) ? p.x : r.minX
        let x2 = [2, 4, 7].contains(index) ? p.x : r.maxX
        let y1 = [0, 1, 2].contains(index) ? p.y : r.minY
        let y2 = [5, 6, 7].contains(index) ? p.y : r.maxY
        return CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1).standardized
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseMoved(with event: NSEvent) {
        bypass = event.modifierFlags.contains(.option)
        pointer = point(event)
        if selection.isEmpty { needsDisplay = true }
        guard let pointer else { return }
        if bar.superview === self && !bar.isHidden && bar.frame.contains(pointer) { return }
        if badge.contains(pointer) { NSCursor.pointingHand.set() }
        else if let handle = handle(pointer) {
            if [1, 6].contains(handle) { NSCursor.resizeUpDown.set() }
            else if [3, 4].contains(handle) { NSCursor.resizeLeftRight.set() }
            else { NSCursor.crosshair.set() }
        } else if selection.contains(pointer) && tool == .select { NSCursor.openHand.set() }
        else { NSCursor.crosshair.set() }
    }

    override func mouseDown(with event: NSEvent) {
        status = ""
        finishText(true)
        window?.makeFirstResponder(self)
        let p = point(event)
        guard !selection.isEmpty else {
            pointer = p
            bypass = event.modifierFlags.contains(.option)
            clickTarget = hoveredWindow
            if area.contains(p) { drag = .box(p) }
            return
        }
        if badge.contains(p) {
            if event.modifierFlags.contains(.option) { showPoints.toggle(); needsDisplay = true }
            else { editSize() }
            return
        }
        if tool == .select && selection.insetBy(dx: -4, dy: -4).contains(p) {
            if let i = picked, let grip = marks[i].grips.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= 8 }) {
                drag = .edit(i, p, grip)
                return
            }
            if let i = marks.lastIndex(where: { $0.hit(p) }) {
                if event.clickCount == 2 && marks[i].tool == .text {
                    focusMark(nil)
                    beginText(marks[i], index: i)
                } else {
                    focusMark(i)
                    drag = .edit(i, p, nil)
                }
                return
            }
        }
        if picked != nil { focusMark(nil) }
        if !live, let index = handle(p) { drag = .edge(index, selection) }
        else if selection.contains(p) {
            if event.clickCount == 2 {
                if let i = marks.lastIndex(where: { $0.tool == .text && $0.textFrame.contains(p) }) {
                    beginText(marks[i], index: i)
                } else if !live && tool != .text { copyResult() }
                return
            }
            if tool == .select {
                guard !preview && !live else { return }
                drag = .move(p, selection)
            } else {
                var mark = ShotMark(tool: tool, start: p, end: p, color: ink.current.color, width: stroke)
                if tool == .number {
                    mark.text = String((marks.filter { $0.tool == .number }.compactMap { Int($0.text) }.max() ?? 0) + 1)
                    record()
                    marks.append(mark)
                    positionBar()
                    needsDisplay = true
                    return
                }
                if tool == .text { beginText(mark); return }
                draft = mark
                drag = .mark
            }
        } else if area.contains(p) { drag = .box(p) }
        if !live && !preview && drag != nil { bar.isHidden = true }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = source.geometry.clamp(point(event))
        pointer = p
        switch drag {
        case .box(let first):
            if clickTarget != nil {
                if hypot(first.x - p.x, first.y - p.y) < 3 { return }
                clickTarget = nil
            }
            setSelection(CGRect(x: first.x, y: first.y, width: p.x - first.x, height: p.y - first.y))
        case .move(let first, let initial):
            setSelection(source.geometry.moved(initial, dx: p.x - first.x, dy: p.y - first.y))
        case .edge(let index, let initial): setSelection(resize(initial, index, p))
        case .edit(let i, let origin, let grip):
            var m = marks[i]
            if p == origin { draft = nil; editingIndex = nil; needsDisplay = true; return }
            if let grip {
                let opposite = m.grips[m.grips.count - grip - 1]
                let dest = event.modifierFlags.contains(.shift) ? MarkEditing.constrain(p, from: opposite, square: m.tool != .arrow) : p
                if m.tool == .arrow && grip == 0 { m.start = dest }
                else { m.start = opposite; m.end = dest }
            } else {
                func translate(_ q: CGPoint) -> CGPoint { CGPoint(x: q.x + (p.x - origin.x), y: q.y + (p.y - origin.y)) }
                m.start = translate(m.start)
                m.end = translate(m.end)
                m.path = m.path.map(translate)
            }
            if m.tool == .mosaic { m.mosaic = nil }
            editingIndex = i
            draft = m
            needsDisplay = true
        case .mark:
            if let start = draft?.start, event.modifierFlags.contains(.shift), tool == .rectangle || tool == .arrow {
                draft?.end = MarkEditing.constrain(p, from: start, square: tool == .rectangle)
            } else { draft?.end = p }
            if tool == .pen { draft?.path.append(p) }
            needsDisplay = true
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let gesture = drag else { return }
        mouseDragged(with: event)
        drag = nil
        if let clickTarget, !event.modifierFlags.contains(.option) { setSelection(clickTarget) }
        clickTarget = nil
        if var mark = draft {
            if mark.tool == .mosaic {
                let frame = source.geometry.rect(for: source.geometry.crop(mark.frame))
                mark.start = frame.origin
                mark.end = CGPoint(x: frame.maxX, y: frame.maxY)
                mark.mosaic = source.pixelate(frame, block: InkSize.mosaic.points(mark.width))
            }
            if case .edit(let i, _, _) = gesture {
                if (mark.tool != .rectangle && mark.tool != .mosaic || !mark.frame.isEmpty)
                    && (mark.tool != .arrow || hypot(mark.start.x - mark.end.x, mark.start.y - mark.end.y) > 2)
                    && mark.outline.insetBy(dx: -0.5, dy: -0.5).intersects(selection) {
                    record()
                    marks[i] = mark
                }
                editingIndex = nil
            } else if mark.path.count > 1 || hypot(mark.start.x - mark.end.x, mark.start.y - mark.end.y) > 2 {
                record()
                marks.append(mark)
            }
            draft = nil
        }
        if case .box = gesture, !selection.isEmpty, let quick { complete(quick); return }
        positionBar()
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if picked != nil { drag = nil; draft = nil; editingIndex = nil; focusMark(nil) }
            else { cancel() }
            return
        }
        if drag == nil, let picked, [51, 117].contains(event.keyCode) {
            record()
            marks.remove(at: picked)
            focusMark(nil)
            return
        }
        if drag != nil { return }
        if event.modifierFlags.contains(.command) {
            switch event.keyCode {
            case 6: restore(redo: event.modifierFlags.contains(.shift))
            case 1: save()
            case 8: copyResult()
            case 0: setSelection(area); if let quick, quick == .ocr || quick == .ocrReview || quick == .qr { complete(quick) }
            default: super.keyDown(with: event)
            }
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 { copyResult(); return }
        let tools: [UInt16: ShotTool] = [9: live ? .passthrough : .select, 14: .select, 45: .number, 15: .rectangle, 0: .arrow, 35: .pen, 17: .text, 46: .mosaic]
        if let choice = tools[event.keyCode] { select(choice) }
    }

    private func beginText(_ mark: ShotMark, index: Int? = nil) {
        let field = MarkText(frame: CGRect(x: mark.start.x, y: mark.start.y - 41,
                                         width: max(60, selection.maxX - mark.start.x), height: 41))
        field.isRichText = false
        field.isAutomaticTextCompletionEnabled = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isHorizontallyResizable = false
        field.isVerticallyResizable = true
        field.textContainer?.lineFragmentPadding = 0
        field.backgroundColor = .black.withAlphaComponent(0.38)
        field.string = mark.text
        field.font = mark.font
        field.textColor = mark.color
        field.insertionPointColor = .white
        field.finish = { [weak self] in self?.finishText($0) }
        field.toolTip = "⌘回车 完成文字 · Esc 取消"
        editingIndex = index
        draft = mark
        textInput = field
        refreshWidth()
        addSubview(field)
        window?.makeFirstResponder(field)
        positionBar()
        needsDisplay = true
    }

    private func finishText(_ commit: Bool) {
        guard let field = textInput, var mark = draft else { return }
        if commit {
            mark.text = field.string
            if let i = editingIndex, mark.text != marks[i].text || mark.color != marks[i].color || mark.width != marks[i].width {
                record()
                if mark.text.isEmpty { marks.remove(at: i) } else { marks[i] = mark }
            } else if editingIndex == nil && !mark.text.isEmpty {
                record()
                marks.append(mark)
            }
        }
        field.removeFromSuperview()
        textInput = nil
        refreshWidth()
        draft = nil
        editingIndex = nil
        window?.makeFirstResponder(self)
        positionBar()
        needsDisplay = true
    }

    private func editSize() {
        let pixels = source.geometry.crop(selection)
        let alert = NSAlert()
        alert.messageText = "选区尺寸（px）"
        alert.informativeText = "固定左上角，输入宽度和高度。按住 ⌥ 点击角标可切换 pt 显示。"
        let width = NSTextField(string: String(Int(pixels.width)))
        let height = NSTextField(string: String(Int(pixels.height)))
        let stack = NSStackView(views: [width, NSTextField(labelWithString: "×"), height])
        stack.frame = CGRect(x: 0, y: 0, width: 230, height: 26)
        stack.distribution = .fillEqually
        alert.accessoryView = stack
        alert.addButton(withTitle: "应用")
        alert.addButton(withTitle: "取消")
        alert.window.level = .screenSaver
        alert.window.initialFirstResponder = width
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let next = source.geometry.resized(selection, width: width.integerValue, height: height.integerValue) {
            setSelection(next)
        } else { failure("尺寸无效或超出画面") }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if live {
            ctx.clear(dirtyRect)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.005).cgColor)
            ctx.fill(dirtyRect)
            for (i, mark) in marks.enumerated() where i != editingIndex { mark.draw(in: ctx) }
            if let draft, textInput == nil { draft.draw(in: ctx) }
            if let picked {
                let m = draft ?? marks[picked]
                MarkEditing.selection(m.outline, handles: m.grips)
            }
            return
        }
        NSColor.black.setFill()
        bounds.fill()
        ctx.draw(source.image, in: area)
        ctx.saveGState()
        ctx.addRect(bounds)
        let hover = hoveredWindow
        if !selection.isEmpty { ctx.addRect(selection) }
        else if let hover { ctx.addRect(hover) }
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.46).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
        if !selection.isEmpty {
            ctx.saveGState()
            ctx.clip(to: selection)
            for (i, mark) in marks.enumerated() where i != editingIndex { mark.draw(in: ctx) }
            if let draft, textInput == nil { draft.draw(in: ctx) }
            if let picked {
                let m = draft ?? marks[picked]
                MarkEditing.selection(m.outline, handles: m.grips)
            }
            ctx.restoreGState()
            if preview {
                if !status.isEmpty { _ = tag(status, at: CGPoint(x: visibleRect.midX - 90, y: visibleRect.midY)) }
                return
            }
            NSColor(Color.peggyAccent).set()
            NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5)).stroke()
            for p in handles {
                let circle = NSBezierPath(ovalIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7))
                circle.fill()
                NSColor.white.setStroke()
                circle.stroke()
            }
            let size = source.geometry.crop(selection)
            var label = "\(Int(size.width)) × \(Int(size.height)) px"
            if showPoints { label += " · \(Int(selection.width)) × \(Int(selection.height)) pt" }
            badge = tag(label, at: CGPoint(x: selection.minX, y: selection.maxY + 8 > visible.maxY - 26 ? selection.maxY - 32 : selection.maxY + 8))
        } else {
            badge = .zero
            if let hover {
                NSColor(Color.peggyAccent).setStroke()
                let box = NSBezierPath(rect: hover.insetBy(dx: 1, dy: 1))
                box.lineWidth = 2
                box.stroke()
            }
            let prompt = hover != nil ? "单击选窗 · 拖动框选 · ⌥ 忽略窗口" : quick == .qr ? "框选识别二维码" : quick == .ocr ? "框选复制文字" : quick == .ocrReview ? "框选取字并校对" : "拖动框选"
            _ = tag(prompt + "  ·  ⌘A 全选  ·  Esc 取消", at: CGPoint(x: visible.midX - 110, y: visible.maxY - 58))
        }
        if !status.isEmpty { _ = tag(status, at: CGPoint(x: visible.midX - 90, y: visible.midY)) }
        if let pointer, area.contains(pointer) {
            switch drag {
            case .box, .edge: magnify(at: pointer, context: ctx)
            case nil where selection.isEmpty && hover == nil: magnify(at: pointer, context: ctx)
            default: break
            }
        }
    }

    private func tag(_ text: String, at point: CGPoint) -> CGRect {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white]
        let label = NSAttributedString(string: text, attributes: attrs)
        let size = label.size()
        let r = CGRect(x: max(visible.minX + 4, min(point.x, visible.maxX - size.width - 20)),
                       y: max(visible.minY + 4, min(point.y, visible.maxY - 30)), width: ceil(size.width) + 16, height: 25)
        NSColor.black.withAlphaComponent(0.8).setFill()
        NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
        label.draw(at: CGPoint(x: r.minX + 8, y: r.minY + 5))
        return r
    }

    private func magnify(at p: CGPoint, context ctx: CGContext) {
        let r = CGRect(x: p.x + 122 > visible.maxX ? p.x - 122 : p.x + 20,
                       y: p.y - 122 < visible.minY ? p.y + 20 : p.y - 122, width: 102, height: 102)
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.interpolationQuality = .none
        let px = floor((p.x - area.minX) * source.geometry.scaleX)
        let py = floor((area.maxY - p.y) * source.geometry.scaleY)
        let sample = CGRect(x: px - 8, y: py - 8, width: 17, height: 17)
        let clipped = sample.intersection(CGRect(origin: .zero, size: source.geometry.pixels))
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(r)
        if let detail = source.image.cropping(to: clipped) {
            let dest = CGRect(x: r.minX + (clipped.minX - sample.minX) * 6,
                              y: r.minY + (sample.maxY - clipped.maxY) * 6,
                              width: clipped.width * 6, height: clipped.height * 6)
            ctx.draw(detail, in: dest)
        }
        ctx.setStrokeColor(NSColor(Color.peggyAccent).cgColor)
        ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
        ctx.strokeLineSegments(between: [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.midX, y: r.maxY),
                                         CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY)])
        ctx.restoreGState()
    }
}
