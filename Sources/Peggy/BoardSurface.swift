import SwiftUI
import PeggyCore
import ImageIO

struct BoardSurface: NSViewRepresentable {
    let board: ShotBoard
    let files: [URL]
    func makeNSView(context: Context) -> BoardScroll {
        let scroll = BoardScroll()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false
        scroll.minMagnification = 0.01
        scroll.maxMagnification = 4
        scroll.magnification = board.viewScale
        scroll.documentView = BoardDocument(board)
        scroll.contentView.postsBoundsChangedNotifications = true
        if let doc = scroll.documentView as? BoardDocument {
            NotificationCenter.default.addObserver(doc, selector: #selector(BoardDocument.refresh),
                name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        }
        return scroll
    }
    func updateNSView(_ view: BoardScroll, context: Context) { view.needsLayout = true }
}

final class BoardScroll: NSScrollView {
    // A centered overview can have margins outside the document.
    override func magnify(with event: NSEvent) { documentView?.magnify(with: event) }
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { documentView?.scrollWheel(with: event) }
        else { super.scrollWheel(with: event) }
    }
    override func layout() {
        super.layout()
        (documentView as? BoardDocument)?.sync()
    }
}

private let thumbnails: OperationQueue = {
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    queue.qualityOfService = .userInitiated
    return queue
}()

private struct BoardPreview {
    let image: CGImage
    let limit: Int
    var size: CGSize { CGSize(width: image.width, height: image.height) }
    func matches(_ target: Int) -> Bool {
        limit == target || (limit < target && max(image.width, image.height) < limit)
    }
}

@MainActor
final class BoardDocument: NSView {
    private let board: ShotBoard
    private(set) var cards: [BoardCard]
    private var urls = [String: URL]()
    private var originalOrder = [String]()
    private var initialized = false
    private var previews = [String: BoardPreview]()
    private var pending = [String: BlockOperation]()
    func resume() {
        closed = false
        sync()
        refresh()
        window?.makeFirstResponder(self)
    }
    private var closed = false
    func releaseImages() {
        cancelInk()
        closed = true
        marquee = nil
        selected = nil
        drag = nil
        focused = nil
        stopPanning()
        history.removeAll()
        future.removeAll()
        previews.removeAll()
        for job in pending.values { job.cancel() }
        pending.removeAll()
    }
    private var failed = Set<String>()
    private(set) var selection = Set<String>() {
        didSet {
            guard oldValue != selection else { return }
            needsDisplay = true
            if oldValue.count != selection.count { board.selectedCount = selection.count }
        }
    }
    private var selected: String? {
        get { selection.count == 1 ? selection.first : nil }
        set { selection = newValue.map { [$0] } ?? [] }
    }
    private var marquee: (start: CGPoint, rect: CGRect, base: Set<String>)?
    private var busy: Bool { drag != nil || marquee != nil || inkStart != nil || panStart != nil }

    func selectCards() {
        guard !busy else { return }
        choose(.select)
        selection = Set(cards.map(\.name))
    }

    func applyBatch(_ action: CardBatch) {
        guard !busy, !selection.isEmpty else { return }
        let old = cards
        let next = action.apply(to: old, selected: selection)
        if action == .equalWidth || action == .equalHeight {
            guard next.allSatisfy({ max($0.frame.width, $0.frame.height) <= 4096.001 }) else {
                board.notice = "统一尺寸后会超出卡片上限，请先缩小较大的图片"
                return
            }
        }
        cards = next
        focused = nil
        remember(old)
        commit()
        needsDisplay = true
        window?.makeFirstResponder(self)
    }

    @objc private func performBatch(_ sender: NSMenuItem) {
        if let action = sender.representedObject as? CardBatch { applyBatch(action) }
    }
    @objc private func copyBatch() { board.exportAll(save: false, selectedOnly: true) }
    @objc private func saveBatch() { board.exportAll(save: true, selectedOnly: true) }

    func confirmClear() {
        guard let window, !busy, !board.importing else { return }
        finishText()
        guard !board.files.isEmpty || !marks.isEmpty else { return }
        let page = board.catalog.current
        let files = board.files
        let original = marks
        let alert = NSAlert()
        alert.messageText = "清空「\(board.pageTitle)」？"
        alert.informativeText = "将移除当前画板的 \(files.count) 张图片和 \(marks.count) 个标注。可按 ⌘Z 撤销。"
        if !files.isEmpty && board.removedCount > 0 {
            alert.informativeText += "上次移除的图片副本将被永久删除。"
        }
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清屏").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .alertSecondButtonReturn, board.catalog.current == page,
                  board.files == files, marks == original, !board.importing else { return }
            if files.isEmpty { board.clearInkOnly() }
            else { board.removeFiles(files, includingAllMarks: true) }
            self.window?.makeFirstResponder(self)
        }
    }

    @objc func confirmRemoval() {
        guard let window, !busy, !selection.isEmpty, !board.importing else { return }
        let items = selection.compactMap { urls[$0] }
        guard !items.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "从画板移除这 \(items.count) 张图片？"
        alert.informativeText = "每块画板仅保留最近一次移除的图片和关联标注，可从画板菜单恢复。上次移除的副本将被清除。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "移除").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] result in
            if result == .alertSecondButtonReturn { self?.board.removeFiles(items) }
        }
    }

    private var focused: String?
    private var space = false
    private var panStart: (location: CGPoint, origin: CGPoint)?

    func stopPanning() {
        guard space || panStart != nil else { return }
        space = false
        panStart = nil
        NSCursor.arrow.set()
    }

    // Leave room around small boards while keeping part of the document reachable.
    private func limitedOrigin(_ point: CGPoint, in clip: NSClipView) -> CGPoint {
        let margin = 48 / scale
        return CGPoint(x: min(bounds.maxX - margin, max(margin - clip.bounds.width, point.x)),
                       y: min(bounds.maxY - margin, max(margin - clip.bounds.height, point.y)))
    }

    // When zoomed out or panned, the clip view can expose margins outside the document.
    func handleMarquee(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            guard style.tool == .select, !busy, !bounds.contains(point(event)),
                  let clip = enclosingScrollView?.contentView,
                  clip.bounds.contains(clip.convert(event.locationInWindow, from: nil)) else { return false }
            mouseDown(with: event)
        case .leftMouseDragged where marquee != nil: mouseDragged(with: event)
        case .leftMouseUp where marquee != nil: mouseUp(with: event)
        default: return false
        }
        return true
    }

    // Use window points so scrolling the clip view never feeds back into the drag.
    func handlePan(_ event: NSEvent) -> Bool {
        guard space || panStart != nil, let scroll = enclosingScrollView else { return false }
        let clip = scroll.contentView
        switch event.type {
        case .leftMouseDown:
            let point = clip.convert(event.locationInWindow, from: nil)
            guard clip.bounds.contains(point), drag == nil, inkStart == nil else { return false }
            panStart = (event.locationInWindow, clip.bounds.origin)
            NSCursor.closedHand.set()
        case .leftMouseDragged:
            guard let start = panStart else { return false }
            let p = event.locationInWindow
            let x = start.origin.x - (p.x - start.location.x) / scale
            let y = start.origin.y + (p.y - start.location.y) / scale
            clip.scroll(to: limitedOrigin(CGPoint(x: x, y: y), in: clip))
            scroll.reflectScrolledClipView(clip)
            NSCursor.closedHand.set()
        case .leftMouseUp:
            guard panStart != nil else { return false }
            panStart = nil
            (space ? NSCursor.openHand : NSCursor.arrow).set()
        default: return false
        }
        return true
    }
    private enum Change {
        case layout([BoardCard])
        case ink([BoardInk])
    }
    private var history = [Change]()
    private var future = [Change]()
    private func push(_ change: Change) {
        future.removeAll()
        history.append(change)
        if history.count > 40 { history.removeFirst() }
    }
    private var inkExtent = CGSize.zero
    private(set) var marks = [BoardInk]() {
        didSet {
            var extent = CGSize.zero
            for mark in marks where mark.layer == nil {
                if mark.tool == .arrow {
                    for (index, point) in mark.points.enumerated() where (index == 0 ? mark.space : mark.target) == nil {
                        extent.width = max(extent.width, point.x + 8)
                        extent.height = max(extent.height, point.y + 8)
                    }
                } else if let box = mark.project(cards)?.path.bounds {
                    extent.width = max(extent.width, box.maxX + 8)
                    extent.height = max(extent.height, box.maxY + 8)
                }
            }
            inkExtent = extent
        }
    }
    private var grip: Int?
    private var chosen: UUID? {
        didSet { if oldValue != chosen { style.editing = marks.first { $0.id == chosen } } }
    }
    private var draft: BoardInk?
    private var inkStart: CGPoint?
    private var moving: BoardInk?
    private var field: NSTextField?
    private var style: InkStyle { board.inkStyle }
    private var gestureTime: TimeInterval = -.infinity
    private enum Mode { case move, pan, resize(Int) }
    private(set) var guides: [CardAlignment.Line] = []
    private var drag: (start: CGPoint, card: BoardCard, mode: Mode, before: [BoardCard])? {
        didSet {
            if drag == nil && !guides.isEmpty { guides = []; needsDisplay = true }
        }
    }

    init(_ board: ShotBoard) {
        self.board = board
        cards = board.layout
        marks = board.marks
        super.init(frame: .zero)
        board.document = self
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged), name: Appearance.changed, object: nil)
    }
    @objc private func themeChanged() { needsDisplay = true }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func reloadPage() {
        releaseImages()
        initialized = false
        originalOrder = []
        failed.removeAll()
        cards = board.layout
        marks = board.marks
        enclosingScrollView?.magnification = board.viewScale
        resume()
    }

    func sync() {
        guard !closed, window?.isVisible == true, let scroll = enclosingScrollView, scroll.contentSize.width > 100 else { return }
        let names = board.files.map(\.lastPathComponent)
        guard !initialized || names != originalOrder else { fit(); return }
        initialized = true
        let first = originalOrder.isEmpty
        originalOrder = names
        urls = Dictionary(uniqueKeysWithValues: board.files.map { ($0.lastPathComponent, $0) })
        finishText()
        cancelInk()
        let valid = Set(names)
        marquee = nil
        selection.formIntersection(valid)
        marks = board.marks.filter { $0.survives(valid) }
        history.removeAll()
        future.removeAll()
        drag = nil
        cards.removeAll { urls[$0.name] == nil }
        let known = Set(cards.map(\.name))
        let added = names.filter { !known.contains($0) }
        for name in added {
            cards.append(.place(name, among: cards, width: scroll.contentSize.width))
        }
        fit()
        if first { window?.makeFirstResponder(self) }
        if !first, !added.isEmpty, let card = cards.last {
            selected = card.name
            scrollToVisible(card.frame.insetBy(dx: -10, dy: -10))
        } else if first {
            scroll.contentView.scroll(to: board.origin)
        }
        commit()
    }

    private var scale: CGFloat { enclosingScrollView?.magnification ?? 1 }
    private var contentBounds: CGRect { boundsFor(cards, marks) }
    private func boundsFor(_ cards: [BoardCard], _ marks: [BoardInk]) -> CGRect {
        var rect = cards.reduce(CGRect.null) { $0.union($1.frame) }
        for mark in marks where mark.layer == nil {
            if let shape = mark.project(cards) {
                let pad = shape.path.lineWidth / 2 + 6
                rect = rect.union(shape.path.bounds.insetBy(dx: -pad, dy: -pad))
            }
        }
        return rect
    }

    func fitBoard() {
        guard let scroll = enclosingScrollView else { return }
        let rect = contentBounds
        guard !rect.isNull else { scaleBoard(to: 1); return }
        let size = scroll.contentView.frame.size
        let ratio = min((size.width - 40) / rect.width, (size.height - 40) / rect.height)
        scaleBoard(to: ratio, center: CGPoint(x: rect.midX, y: rect.midY))
    }

    func scaleBoard(to value: CGFloat, anchor: CGPoint? = nil, center: CGPoint? = nil) {
        guard let scroll = enclosingScrollView, !busy, value.isFinite else { return }
        let before = visibleRect
        let target = center ?? anchor ?? CGPoint(x: before.midX, y: before.midY)
        let clip = scroll.contentView
        let offset = center == nil ? CGPoint(x: (target.x - before.minX) * scale, y: (target.y - before.minY) * scale)
            : CGPoint(x: clip.frame.width / 2, y: clip.frame.height / 2)
        scroll.magnification = min(scroll.maxMagnification, max(scroll.minMagnification, value))
        fit()
        let origin = CGPoint(x: target.x - offset.x / scale, y: target.y - offset.y / scale)
        clip.scroll(to: limitedOrigin(origin, in: clip))
        scroll.reflectScrolledClipView(clip)
        if board.viewScale != scale { board.viewScale = scale }
        refresh()
    }

    private func fit() {
        guard let scroll = enclosingScrollView else { return }
        let size = CGSize(width: max(scroll.contentView.frame.width / scale, inkExtent.width, (cards.map { $0.frame.maxX }.max() ?? 0) + 20),
                          height: max(scroll.contentView.frame.height / scale, inkExtent.height, (cards.map { $0.frame.maxY }.max() ?? 0) + 20))
        if frame.size != size { setFrameSize(size) }
    }

    private func commit() {
        board.saveLayout(cards)
        fit()
        refresh()
    }
    private func remember(_ old: [BoardCard]) {
        if old != cards {
            push(.layout(old))
        }
    }
    func undoLayout(redo: Bool = false) {
        finishText()
        if !busy && !redo && history.isEmpty && board.canRestore {
            board.restoreRemoval()
            return
        }
        guard !busy, let last = redo ? future.popLast() : history.popLast() else { return }
        let inverse: Change
        switch last {
        case .layout: inverse = .layout(cards)
        case .ink: inverse = .ink(marks)
        }
        if redo { history.append(inverse) } else { future.append(inverse) }
        cancelInk()
        switch last {
        case .layout(let layout): cards = layout
        case .ink(let saved): marks = saved; board.saveMarks(marks)
        }
        gestureTime = -.infinity
        commit()
    }
    func arrange(stacked: Bool) {
        guard let scroll = enclosingScrollView else { return }
        let old = cards
        var arranged = [BoardCard]()
        for name in originalOrder {
            guard let item = old.first(where: { $0.name == name }) else { continue }
            var new = BoardCard.place(name, among: arranged, width: scroll.contentSize.width, stacked: stacked)
            new.title = item.title
            arranged.append(new)
        }
        cards = arranged
        remember(old)
        commit()
        scroll.contentView.scroll(to: .zero)
    }

    // Keep the two quality tiers, but size each to the display rather than
    // decoding 1600/3200 pixels for every small card. Round up to avoid churn.
    nonisolated private static func decode(_ url: URL, limit: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        // Board files are flattened PNGs. Decode small images directly to
        // avoid resampling and caching an additional same-sized bitmap.
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int,
           max(width, height) <= limit {
            return CGImageSourceCreateImageAtIndex(source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true] as CFDictionary)
    }

    private func previewLimit(_ card: BoardCard) -> Int {
        let box = card.viewport
        let extent = max(box.width, box.height) * scale * (window?.backingScaleFactor ?? 2)
        let pixels = Int(ceil(extent * max(1, card.zoom) / 128)) * 128
        return min(card.zoom * scale > 1.2 || card.frame.width > 850 ? 3200 : 1600, max(256, pixels))
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refresh()
    }

    @objc func refresh() {
        guard !closed else { return }
        let visible = visibleRect
        let live = cards.filter { $0.frame.intersects(visible) }
        let names = Set(live.map(\.name))
        previews = previews.filter { names.contains($0.key) }
        for (name, job) in pending where !names.contains(name) {
            job.cancel()
            pending[name] = nil
        }
        for card in live {
            let name = card.name
            guard let url = urls[name], pending[name] == nil, !failed.contains(name) else { continue }
            let limit = previewLimit(card)
            if previews[name]?.matches(limit) == true { continue }
            let job = BlockOperation()
            pending[name] = job
            job.addExecutionBlock { [weak job, weak self] in
                guard let job, !job.isCancelled else { return }
                let result = autoreleasepool { Self.decode(url, limit: limit) }
                guard !job.isCancelled else { return }
                Task { @MainActor [weak self] in
                    guard let self, !self.closed, self.pending[name] === job else { return }
                    self.pending[name] = nil
                    guard let result else { self.failed.insert(name); self.needsDisplay = true; return }
                    guard let card = self.cards.first(where: { $0.name == name }), card.frame.intersects(self.visibleRect) else { return }
                    self.previews[name] = BoardPreview(image: result, limit: limit)
                    if self.previewLimit(card) != limit {
                        self.refresh()
                    }
                    self.setNeedsDisplay(card.frame)
                }
            }
            thumbnails.addOperation(job)
        }
        needsDisplay = true
    }
    var previewCount: Int { previews.count }
    private func badge(_ c: BoardCard) -> CGRect {
        CGRect(x: c.frame.maxX - 108, y: c.frame.minY + 7, width: 64, height: 24)
    }
    private func more(_ c: BoardCard) -> CGRect { CGRect(x: c.frame.maxX - 42, y: c.frame.minY + 7, width: 34, height: 24) }
    private func title(_ c: BoardCard) -> String {
        c.title.isEmpty ? "图片 " + String((originalOrder.firstIndex(of: c.name) ?? 0) + 1) : c.title
    }
    private func label(_ string: String, _ box: CGRect, color: NSColor, center: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.alignment = center ? .center : .left
        style.lineBreakMode = .byTruncatingTail
        let line = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: color, .paragraphStyle: style])
        line.draw(in: CGRect(x: box.minX, y: box.midY - 8, width: box.width, height: 18))
    }
    func copyVisible(to pasteboard: NSPasteboard) -> Bool {
        finishText()
        return autoreleasepool {
            guard let image = composite(full: false) else { return false }
            return Screenshot.copy(image, to: pasteboard)
        }
    }

    func composite(full: Bool, selectedOnly: Bool = false, options: BoardExport = BoardExport()) -> CGImage? {
        finishText()
        if selectedOnly && (!full || selection.isEmpty) { return nil }
        var subset = selectedOnly ? cards.filter { selection.contains($0.name) } : cards
        let rearrange = full && options.layout != .original
        let names = Set(subset.map(\.name))
        if rearrange {
            let batch: CardBatch = options.layout == .row ? .row : .column
            subset = batch.apply(to: subset, selected: names, gap: options.gap)
        }
        let ink = selectedOnly || rearrange ? marks.filter {
            $0.survives(names) && ($0.layer != nil || ($0.space != nil && $0.target != nil))
        } : marks
        var rect = visibleRect
        if full {
            rect = boundsFor(subset, ink)
            guard !rect.isNull else { return nil }
            rect = rect.insetBy(dx: -options.padding, dy: -options.padding).integral
        } else if cards.contains(where: { $0.frame.intersects(rect) && previews[$0.name] == nil }) { return nil }
        guard !rect.isEmpty else { return nil }
        let scale = min(full ? 2 : self.scale * (window?.backingScaleFactor ?? 1),
                        sqrt((full ? 20_000_000 : 12_000_000) / (rect.width * rect.height)),
                        30000 / max(rect.width, rect.height))
        // Fractional magnification can turn 2740 pixels into 2740.0000000000005.
        func pixels(_ length: CGFloat) -> Int {
            let value = length * scale
            return Int(full ? ceil(value) : value.rounded())
        }
        guard let context = CGContext(data: nil, width: pixels(rect.width), height: pixels(rect.height),
              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -rect.minX, y: -rect.maxY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        var success = false
        // Exports use a stable paper background independent of the editor theme.
        (NSAppearance(named: .aqua) ?? effectiveAppearance).performAsCurrentDrawingAppearance {
            success = render(rect, exporting: true, fullScale: full ? scale : nil, cards: subset, marks: ink, background: options.background)
        }
        NSGraphicsContext.restoreGraphicsState()
        return success ? context.makeImage() : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        render(dirtyRect, exporting: false, cards: cards, marks: marks)
        if let marquee {
            let tint = NSColor(Color.peggyAccent)
            tint.withAlphaComponent(0.12).setFill()
            marquee.rect.fill()
            let line = NSBezierPath(rect: marquee.rect)
            tint.setStroke()
            line.lineWidth = 1 / scale
            line.stroke()
        }
        guard !guides.isEmpty else { return }
        let path = NSBezierPath()
        for line in guides {
            path.move(to: line.start)
            path.line(to: line.end)
        }
        path.lineWidth = 3 / scale
        NSColor.white.withAlphaComponent(0.68).setStroke()
        path.stroke()
        path.lineWidth = 1.25 / scale
        NSColor.systemPink.setStroke()
        path.stroke()
    }

    @discardableResult private func render(_ dirtyRect: CGRect, exporting: Bool, fullScale: CGFloat? = nil, cards: [BoardCard], marks: [BoardInk],
                                            background: BoardExport.Background = .paper) -> Bool {
        if background != .clear {
            (background == .white ? NSColor.white : NSColor.windowBackgroundColor).setFill()
            dirtyRect.fill()
        }
        if background == .paper {
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            let dots = NSBezierPath()
            let pitch = max(20, ceil(2 / (fullScale ?? scale)) * 10)
            for x in stride(from: floor(dirtyRect.minX / pitch) * pitch, through: dirtyRect.maxX, by: pitch) {
                for y in stride(from: floor(dirtyRect.minY / pitch) * pitch, through: dirtyRect.maxY, by: pitch) {
                    dots.appendOval(in: CGRect(x: x, y: y, width: 2, height: 2))
                }
            }
            dots.fill()
        }
        if !exporting && cards.isEmpty && marks.isEmpty && draft == nil {
            label("拖入图片或按 ⌘V 粘贴，也可以直接在空白处标注", visibleRect, color: .secondaryLabelColor, center: true)
        }
        for c in cards where c.frame.insetBy(dx: -8, dy: -8).intersects(dirtyRect) {
            let active = !exporting && selection.contains(c.name)
            let path = NSBezierPath(roundedRect: c.frame, xRadius: 13, yRadius: 13)
            NSColor.controlBackgroundColor.setFill()
            path.fill()
            (active ? NSColor(Color.peggyAccent) : .separatorColor).setStroke()
            path.lineWidth = active ? 2 / scale : 1
            path.stroke()
            label((!exporting && focused == c.name ? "平移 · " : "") + title(c),
                  CGRect(x: c.frame.minX + 14, y: c.frame.minY, width: c.frame.width - (exporting ? 28 : 128), height: 38), color: .labelColor)
            if !exporting {
                let zoomed = c.zoom > 1
                (zoomed ? NSColor(Color.peggyAccent).withAlphaComponent(0.18) : NSColor.quaternaryLabelColor).setFill()
                NSBezierPath(roundedRect: badge(c), xRadius: 8, yRadius: 8).fill()
                label("\(Int((c.zoom * 100).rounded()))%", badge(c), color: zoomed ? NSColor(Color.peggyAccent) : .secondaryLabelColor, center: true)
                label("•••", more(c), color: .secondaryLabelColor, center: true)
            }
            // Decode one card at a time, including cards outside the scrolling viewport.
            var preview = previews[c.name]
            if let fullScale {
                let limit = min(4096, max(128, Int(ceil(max(c.viewport.width, c.viewport.height) * c.zoom * fullScale))))
                guard let url = urls[c.name], let image = autoreleasepool(invoking: { Self.decode(url, limit: limit) }) else { return false }
                preview = BoardPreview(image: image, limit: limit)
            }
            NSGraphicsContext.saveGraphicsState()
            let mask = NSBezierPath(roundedRect: c.viewport, xRadius: 8, yRadius: 8)
            mask.addClip()
            NSColor.windowBackgroundColor.withAlphaComponent(0.55).setFill()
            mask.fill()
            if let preview, let context = NSGraphicsContext.current?.cgContext {
                let destination = c.imageRect(preview.size)
                context.translateBy(x: destination.minX, y: destination.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(preview.image, in: CGRect(origin: .zero, size: destination.size))
            } else { label(failed.contains(c.name) ? "图片无法载入" : "载入中…", c.viewport, color: .secondaryLabelColor, center: true) }
            NSGraphicsContext.restoreGraphicsState()
            drawInk(layer: c.name, exporting: exporting, cards: cards, marks: marks)
            if active && selection.count == 1 {
                for point in c.corners {
                    let knob = NSBezierPath(ovalIn: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
                    NSColor.white.setFill(); knob.fill()
                    NSColor(Color.peggyAccent).setStroke(); knob.lineWidth = 2; knob.stroke()
                }
            }
        }
        drawInk(layer: nil, exporting: exporting, cards: cards, marks: marks)
        return true
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    private func hit(_ p: CGPoint) -> Int? {
        cards.lastIndex { $0.frame.insetBy(dx: -6, dy: -6).contains(p) }
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = point(event)
        let add = !event.modifierFlags.intersection([.command, .shift]).isEmpty
        if beginGrip(p) { selected = nil; return }
        let index = hit(p)
        if style.tool == .select, add, let i = index {
            cancelInk()
            focused = nil
            selection.formSymmetricDifference([cards[i].name])
            return
        }
        if style.tool == .select, let i = index, selection.count > 1, selection.contains(cards[i].name) {
            if more(cards[i]).contains(p) { showMenu(event); return }
            if event.clickCount == 1 {
                drag = (p, cards[i], .move, cards)
                return
            }
        }
        if let i = index, p.y < cards[i].viewport.minY, badge(cards[i]).contains(p) || more(cards[i]).contains(p) {
            chosen = nil
        } else if beginInk(p, clicks: event.clickCount) { selected = nil; return }
        guard let i = index else {
            focused = nil
            if !add { selected = nil }
            marquee = (p, .zero, selection)
            needsDisplay = true
            return
        }
        gestureTime = -.infinity
        let before = cards
        let card = cards.remove(at: i)
        cards.append(card)
        selected = card.name
        if focused != selected { focused = nil }
        needsDisplay = true
        let mode: Mode
        if let corner = card.corners.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= 11 }) {
            mode = .resize(corner)
        } else if badge(card).contains(p) {
            cards[cards.count - 1].reset()
            focused = nil
            remember(before)
            commit()
            return
        } else if more(card).contains(p) {
            commit()
            showMenu(event)
            return
        } else if event.clickCount == 2 {
            if p.y < card.viewport.minY { rename() }
            else { focused = focused == card.name ? nil : card.name }
            commit()
            return
        } else if focused == card.name && card.viewport.contains(p) {
            mode = .pan
        } else { mode = .move }
        drag = (p, card, mode, before)
    }
    override func mouseDragged(with event: NSEvent) {
        if var box = marquee {
            let p = point(event)
            box.rect = CGRect(x: box.start.x, y: box.start.y, width: p.x - box.start.x, height: p.y - box.start.y).standardized
            marquee = box
            selection = box.base.union(cards.filter { $0.frame.intersects(box.rect) }.map(\.name))
            needsDisplay = true
            autoscroll(with: event)
            return
        }
        if inkStart != nil { dragInk(point(event), shift: event.modifierFlags.contains(.shift)); return }
        guard let drag, let index = cards.firstIndex(where: { $0.name == drag.card.name }) else { return }
        let p = point(event)
        let delta = CGPoint(x: p.x - drag.start.x, y: p.y - drag.start.y)
        if case .move = drag.mode {
            let rect = drag.before.filter { selection.contains($0.name) }.reduce(CGRect.null) { $0.union($1.frame) }
            var d = CGPoint(x: max(10 - rect.minX, delta.x), y: max(10 - rect.minY, delta.y))
            let hadGuides = !guides.isEmpty
            guides = []
            if !event.modifierFlags.contains(.option), delta != .zero {
                let targets = cards.reversed().filter { !selection.contains($0.name) && visibleRect.intersects($0.frame) }
                let alignment = CardAlignment(rect.offsetBy(dx: d.x, dy: d.y), others: targets.map(\.frame), scale: scale)
                d.x += alignment.delta.x
                d.y += alignment.delta.y
                guides = alignment.lines
            }
            if selection.count > 1 {
                cards = drag.before
                for i in cards.indices where selection.contains(cards[i].name) { cards[i].move(d) }
                needsDisplay = true
            } else {
                let old = cards[index].frame
                cards[index] = drag.card
                cards[index].move(d)
                setNeedsDisplay(old.union(cards[index].frame).insetBy(dx: -8, dy: -8))
                if hadGuides || !guides.isEmpty || marks.contains(where: { $0.tool == .arrow && $0.layer == nil }) {
                    needsDisplay = true
                }
            }
            fit()
            autoscroll(with: event)
            return
        }
        var c = drag.card
        let size = previews[c.name]?.size ?? c.viewport.size
        switch drag.mode {
        case .move: return
        case .resize(let corner): c.resize(corner, delta: delta, source: size)
        case .pan: c.pan(delta, source: size)
        }
        let old = cards[index].frame
        cards[index] = c
        setNeedsDisplay(old.union(c.frame).insetBy(dx: -8, dy: -8))
        if marks.contains(where: { $0.tool == .arrow && $0.layer == nil }) { needsDisplay = true }
        fit()
        autoscroll(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        if marquee != nil { marquee = nil; needsDisplay = true; return }
        if let start = inkStart { endInk(start, point(event), shift: event.modifierFlags.contains(.shift)); return }
        guard let drag else { return }
        if selection.count > 1 && point(event) == drag.start && cards == drag.before {
            selected = drag.card.name
        }
        if selection.count > 1 || cards.last != drag.card { remember(drag.before) }
        self.drag = nil
        commit()
    }
    override func keyDown(with event: NSEvent) {
        if busy && event.keyCode != 53 { return }
        if event.keyCode == 14 && event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            choose(.select)
            return
        }
        if event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           let tool = InkTool(rawValue: event.charactersIgnoringModifiers?.lowercased() ?? "") {
            choose(tool)
            return
        }
        switch event.keyCode {
        case 51, 117:
            if let chosen { changeMarks(marks.filter { $0.id != chosen }); self.chosen = nil }
            else if !event.isARepeat { confirmRemoval() }
        case 49:
            guard !event.isARepeat, drag == nil, inkStart == nil,
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return }
            space = true
            NSCursor.openHand.set()
        case 53:
            stopPanning()
            marquee = nil
            cancelInk()
            style.tool = .select
            if let drag { cards = drag.before; self.drag = nil }
            focused = nil
            selected = nil
            commit()
        default: super.keyDown(with: event)
        }
    }
    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            space = false
            if panStart == nil { NSCursor.arrow.set() }
        }
        else { super.keyUp(with: event) }
    }
    override func resignFirstResponder() -> Bool { stopPanning(); return true }
    // Lock the gesture to the original target even if a card crosses the pointer.
    private var scalingBoard: Bool?
    private func handleZoom(_ event: NSEvent, factor: CGFloat) {
        let p = point(event)
        if event.phase == .began || event.phase.isEmpty || scalingBoard == nil {
            scalingBoard = event.modifierFlags.contains(.option) || hit(p) == nil
        }
        if scalingBoard == true { scaleBoard(to: scale * factor, anchor: p) }
        else { zoom(at: p, factor: factor) }
        if event.phase.isEmpty || event.phase == .ended || event.phase == .cancelled { scalingBoard = nil }
    }
    override func magnify(with event: NSEvent) { handleZoom(event, factor: 1 + event.magnification) }
    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command) else { super.scrollWheel(with: event); return }
        let rate = event.hasPreciseScrollingDeltas ? 0.009 : 0.12
        handleZoom(event, factor: exp(event.scrollingDeltaY * rate))
    }
    func zoom(at p: CGPoint, factor: CGFloat) {
        guard !busy, draft == nil, let i = hit(p), let image = previews[cards[i].name] else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - gestureTime > 0.35 || selected != cards[i].name {
            push(.layout(cards))
        }
        gestureTime = now
        selected = cards[i].name
        if selected != focused { focused = nil }
        cards[i].magnify(factor, at: p, source: image.size)
        commit()
    }
    override func rightMouseDown(with event: NSEvent) {
        guard let i = hit(point(event)) else { return }
        cancelInk()
        if !selection.contains(cards[i].name) { selected = cards[i].name }
        needsDisplay = true
        showMenu(event)
    }
    func sendCollage(_ action: ImageAction) {
        guard let image = composite(full: true, selectedOnly: true) else {
            board.notice = "无法生成所选拼图，请检查原图"; return
        }
        board.sendImage(image, action)
    }

    @objc private func sendSelected(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? ImageAction else { return }
        if selection.count > 1 { sendCollage(action) }
        else if let file { board.load([file], action: action) }
    }

    private func showMenu(_ event: NSEvent) {
        let menu = NSMenu()
        func add(_ action: ImageAction, _ label: String) {
            let item = menu.addItem(withTitle: label, action: #selector(sendSelected(_:)), keyEquivalent: "")
            item.representedObject = action
            item.target = self
        }
        if selection.count > 1 {
            for action in CardBatch.allCases {
                if [.top, .row, .front].contains(action) { menu.addItem(.separator()) }
                let item = menu.addItem(withTitle: action.rawValue, action: #selector(performBatch(_:)), keyEquivalent: "")
                item.representedObject = action
                item.target = self
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "复制所选拼图", action: #selector(copyBatch), keyEquivalent: "").target = self
            menu.addItem(withTitle: "保存所选拼图…", action: #selector(saveBatch), keyEquivalent: "").target = self
            add(.pin, "钉住所选拼图")
            add(.shelf, "所选拼图放入文件中转")
            menu.addItem(withTitle: "移除所选图片…", action: #selector(confirmRemoval), keyEquivalent: "").target = self
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        let source = NSMenu()
        let parent = menu.addItem(withTitle: "使用原图", action: nil, keyEquivalent: "")
        parent.submenu = source
        for action in [ImageAction.extract, .translate, .scan, .pin, .shelf] {
            let item = source.addItem(withTitle: action.rawValue, action: #selector(sendSelected(_:)), keyEquivalent: "")
            item.representedObject = action
            item.target = self
        }
        menu.addItem(.separator())
        for (title, action) in [("修改标题…", #selector(rename)), ("重置视野", #selector(resetView)),
                                ("标注原图", #selector(editImage)), ("查看原图", #selector(viewImage)),
                                ("复制原图", #selector(copyImage)), ("移到最底层", #selector(sendBack)),
                                ("移除…", #selector(confirmRemoval))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    private var file: URL? { selected.flatMap { urls[$0] } }
    @objc private func editImage() { if let file { board.load([file], action: .annotate) } }
    @objc private func viewImage() { if let file { NSWorkspace.shared.open(file) } }
    @objc private func copyImage() {
        guard let file, let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
    }
    @objc private func resetView() {
        guard let i = cards.firstIndex(where: { $0.name == selected }) else { return }
        let old = cards
        cards[i].reset()
        focused = nil
        remember(old)
        commit()
    }
    @objc private func sendBack() {
        guard let i = cards.firstIndex(where: { $0.name == selected }) else { return }
        let old = cards
        cards.insert(cards.remove(at: i), at: 0)
        remember(old)
        commit()
    }
    @objc private func rename() {
        guard let card = cards.first(where: { $0.name == selected }) else { return }
        let alert = NSAlert()
        alert.messageText = "修改图片标题"
        let text = NSTextField(frame: CGRect(x: 0, y: 0, width: 260, height: 24))
        text.stringValue = card.title
        text.placeholderString = "例如「修改前」"
        alert.accessoryView = text
        alert.addButton(withTitle: "完成")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = text
        guard alert.runModal() == .alertFirstButtonReturn,
              let i = cards.firstIndex(where: { $0.name == card.name }) else { return }
        let old = cards
        cards[i].title = String(text.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        remember(old)
        commit()
    }
}

extension BoardDocument: NSTextFieldDelegate {
    func choose(_ tool: InkTool) {
        finishText()
        cancelInk()
        focused = nil
        if tool != .select { selected = nil }
        style.tool = tool
        if tool == .pen { style.highlight = false }
        window?.makeFirstResponder(self)
    }

    private func cancelInk() {
        draft = nil
        grip = nil
        moving = nil
        chosen = nil
        inkStart = nil
        needsDisplay = true
    }

    private func changeMarks(_ next: [BoardInk]) {
        guard next != marks else { return }
        push(.ink(marks))
        gestureTime = -.infinity
        marks = next
        if let chosen { style.editing = marks.first { $0.id == chosen } }
        board.saveMarks(marks)
        fit()
        needsDisplay = true
    }

    func eraseInk() {
        finishText()
        cancelInk()
        changeMarks([])
        window?.makeFirstResponder(self)
    }

    private func drawInk(layer: String?, exporting: Bool, cards: [BoardCard], marks: [BoardInk]) {
        for mark in marks where mark.layer == layer && mark.id != draft?.id {
            mark.project(cards)?.draw(selected: !exporting && mark.id == chosen, scale: scale)
        }
        if !exporting, let draft, field == nil, draft.layer == layer { draft.project(cards)?.draw(selected: draft.id == chosen, scale: scale) }
    }

    private func binding(at p: CGPoint) -> InkSpace? {
        guard let i = hit(p), cards[i].viewport.contains(p),
              let size = previews[cards[i].name]?.size,
              cards[i].imageRect(size).contains(p) else { return nil }
        return InkSpace(file: cards[i].name, size: size)
    }
    private func local(_ p: CGPoint, _ binding: InkSpace?) -> CGPoint {
        guard let binding, let card = cards.first(where: { $0.name == binding.file }) else { return p }
        return binding.local(p, in: card)
    }

    private func beginGrip(_ p: CGPoint) -> Bool {
        grip = nil
        if style.tool == .select, let chosen, let mark = marks.first(where: { $0.id == chosen }),
           let shape = mark.project(cards), shape.clip?.contains(p) != false,
           let index = shape.handles.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= 8 / scale }) {
            grip = index
            draft = mark
            moving = mark
            inkStart = p
            return true
        }
        return false
    }

    private func beginInk(_ p: CGPoint, clicks: Int) -> Bool {
        chosen = nil
        if style.tool == .select {
            let name = hit(p).map { cards[$0].name }
            let mark = marks.last { $0.layer == nil && $0.project(cards)?.contains(p) == true }
                ?? marks.last { $0.layer == name && $0.project(cards)?.contains(p) == true }
            guard let mark else { return false }
            chosen = mark.id
            draft = mark
            if clicks == 2 && mark.tool == .text, let shape = mark.project(cards) {
                self.chosen = nil
                editText(at: shape.path.bounds.origin)
            } else {
                moving = mark
                inkStart = p
            }
        } else {
            let ref = binding(at: p)
            let start = local(p, ref)
            draft = BoardInk(tool: style.tool, color: style.color, width: style.width,
                highlight: style.tool == .pen && style.highlight, space: ref, target: ref,
                points: style.tool == .text ? [start] : [start, start])
            if style.tool == .number, var badge = draft {
                badge.text = String((marks.filter { $0.tool == .number }.compactMap { Int($0.text) }.max() ?? 0) + 1)
                draft = nil
                changeMarks(marks + [badge])
            } else if style.tool == .text {
                draft?.textSize = InkSize.text.points(style.width)
                editText(at: p)
            }
            else { inkStart = p }
        }
        needsDisplay = true
        return true
    }

    private func dragInk(_ point: CGPoint, shift: Bool) {
        var p = point
        guard let origin = inkStart else { return }
        if moving == nil && draft?.tool == .pen {
            let sample = local(p, draft?.space)
            draft?.points.append(sample)
            needsDisplay = true
            return
        }
        guard var mark = draft else { return }
        if let moving, let grip, let handles = moving.project(cards)?.handles, handles.indices.contains(grip) {
            guard p != origin else { draft = moving; needsDisplay = true; return }
            let opposite = handles[handles.count - grip - 1]
            if shift { p = MarkEditing.constrain(p, from: opposite, square: mark.tool == .rectangle) }
            if mark.tool == .arrow {
                let anchor = binding(at: p)
                if grip == 0 { mark.space = anchor } else { mark.target = anchor }
                mark.points[grip] = local(p, anchor)
            } else {
                mark.points = [local(opposite, mark.space), local(p, mark.space)]
            }
        } else if let moving {
            mark.points = moving.points.enumerated().map { index, point in
                let ref = moving.tool == .arrow && index == 1 ? moving.target : moving.space
                let from = local(origin, ref), to = local(p, ref)
                return CGPoint(x: point.x + (to.x - from.x), y: point.y + (to.y - from.y))
            }
        } else {
            if shift && (mark.tool == .rectangle || mark.tool == .arrow) {
                p = MarkEditing.constrain(p, from: origin, square: mark.tool == .rectangle)
            }
            if mark.tool == .arrow { mark.target = binding(at: p) }
            mark.points[1] = local(p, mark.tool == .arrow ? mark.target : mark.space)
        }
        draft = mark
        needsDisplay = true
    }
    private func endInk(_ start: CGPoint, _ p: CGPoint, shift: Bool) {
        dragInk(p, shift: shift)
        defer { grip = nil; inkStart = nil; moving = nil; draft = nil; needsDisplay = true }
        guard let mark = draft else { return }
        if mark.tool == .arrow, let anchors = mark.project(cards)?.handles, anchors.first == anchors.last { return }
        if mark.tool == .rectangle && (mark.points.first?.x == mark.points.last?.x || mark.points.first?.y == mark.points.last?.y) { return }
        if moving != nil {
            changeMarks(marks.map { $0.id == mark.id ? mark : $0 })
        } else if hypot(start.x - p.x, start.y - p.y) >= 3 || (mark.tool == .pen && mark.points.count > 4) {
            changeMarks(marks + [mark])
        }
    }

    func updateSelected(color: InkColor? = nil, width: CGFloat? = nil) {
        guard !busy, let chosen, var mark = marks.first(where: { $0.id == chosen }) else { return }
        if let color { mark.color = color }
        if let width {
            mark.width = width
            if mark.tool == .text { mark.textSize = InkSize.text.points(width) }
        }
        changeMarks(marks.map { $0.id == chosen ? mark : $0 })
    }

    func updateTextStyle(color: InkColor? = nil, size: CGFloat? = nil) {
        if field == nil, let color { updateSelected(color: color); return }
        guard let field else { return }
        if let color {
            draft?.color = color
            field.textColor = color.color
        }
        if let size {
            draft?.textSize = size
            field.font = .systemFont(ofSize: size, weight: .semibold)
            field.setFrameSize(CGSize(width: field.frame.width, height: max(32, size + 12)))
        }
    }

    private func editText(at p: CGPoint) {
        guard let draft else { return }
        let input = NSTextField(string: draft.text)
        input.font = .systemFont(ofSize: draft.fontSize, weight: .semibold)
        input.textColor = draft.color.color
        input.placeholderString = "输入说明"
        let height = max(32, draft.fontSize + 12)
        input.frame = CGRect(x: min(p.x, visibleRect.maxX - 200), y: min(p.y, visibleRect.maxY - height),
                             width: min(320, max(200, visibleRect.maxX - p.x)), height: height)
        input.delegate = self
        field = input
        addSubview(input)
        window?.makeFirstResponder(input)
    }
    func finishText(cancel: Bool = false) {
        guard let input = field, var mark = draft else { return }
        field = nil
        input.delegate = nil
        mark.text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        input.removeFromSuperview()
        cancelInk()
        if !cancel && !mark.text.isEmpty {
            if marks.contains(where: { $0.id == mark.id }) {
                changeMarks(marks.map { $0.id == mark.id ? mark : $0 })
            } else { changeMarks(marks + [mark]) }
        }
    }
    func controlTextDidEndEditing(_ obj: Notification) {
        let movement = obj.userInfo?["NSTextMovement"] as? Int
        finishText(cancel: movement == NSTextMovement.cancel.rawValue)
        window?.makeFirstResponder(self)
    }
}
