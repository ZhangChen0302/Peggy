import SwiftUI
import PeggyCore

/// Each pane owns a real, unmodified text buffer. Alignment and differences
/// are drawn by TextKit and never become characters or undo operations.
@MainActor
final class DiffTextView: NSTextView, @preconcurrency NSLayoutManagerDelegate {
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
    weak var model: DiffWindow?
    let original: Bool
    private let lineHeight: CGFloat = 22
    private var starts = [0]
    private let folds = FoldLayout()
    private var foldedChanges = Set<Int>()
    private var gaps: [Int: CGFloat] = [:]
    private var marks = Set<Int>()
    private var targets: [Int] = []
    private var color: NSColor { original ? .systemRed : .systemGreen }
    private var shownRevision = -1
    private var syncing = false
    private let style = NSMutableParagraphStyle()

    init(model: DiffWindow, original: Bool) {
        self.model = model
        self.original = original
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 180), textContainer: container)
        isRichText = false
        allowsUndo = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isHorizontallyResizable = true
        isVerticallyResizable = true
        maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainer?.widthTracksTextView = false
        textContainer?.containerSize = maxSize
        textContainerInset = NSSize(width: 52, height: 10)
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        defaultParagraphStyle = style
        font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textColor = .textColor
        layoutManager?.delegate = self
        setAccessibilityLabel(original ? "原文" : "新版")
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    func observeScroll(_ clip: NSClipView) {
        clip.postsBoundsChangedNotifications = true
        if let scroll = enclosingScrollView {
            scroll.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
    }

    private var lastWidth: CGFloat = 0
    @objc private func resized() {
        if let width = enclosingScrollView?.frame.width, width != lastWidth {
            lastWidth = width
            model?.scheduleAlignment()
        }
    }

    @objc private func scrolled() {
        guard !syncing, let model, !model.json || model.aligned, let scroll = enclosingScrollView,
              let other = original ? model.rightView : model.leftView,
              let peer = other.enclosingScrollView else { return }
        let y = scroll.contentView.bounds.minY
        guard abs(peer.contentView.bounds.minY - y) > 0.5 else { return }
        other.syncing = true
        peer.contentView.scroll(to: CGPoint(x: peer.contentView.bounds.minX, y: y))
        peer.reflectScrolledClipView(peer.contentView)
        other.syncing = false
    }

    func update(_ model: DiffWindow) {
        guard !hasMarkedText() else { return }
        if isHorizontallyResizable == model.json, let scroll = enclosingScrollView {
            isHorizontallyResizable = !model.json
            scroll.hasHorizontalScroller = !model.json
            autoresizingMask = model.json ? [.width] : []
            textContainer?.widthTracksTextView = model.json
            if model.json {
                setFrameSize(NSSize(width: scroll.contentSize.width, height: frame.height))
            } else {
                textContainer?.containerSize = maxSize
            }
        }
        let input = original ? model.left : model.right
        if !string.utf8.elementsEqual(input.utf8) {
            resetFolds()
            string = input
            history.removeAllActions()
            setSelectedRange(NSRange(location: 0, length: 0))
            scrollToBeginningOfDocument(nil)
            shownRevision = -1
        }
        guard shownRevision != model.revision else { return }
        shownRevision = model.revision
        decorate(model.busy ? nil : model.result)
        model.scheduleAlignment()
    }

    func applyFormat(_ text: String) {
        guard !string.utf8.elementsEqual(text.utf8) else { return }
        breakUndoCoalescing()
        insertText(text, replacementRange: NSRange(location: 0, length: string.utf16.count))
        breakUndoCoalescing()
        setSelectedRange(NSRange(location: 0, length: 0))
        scrollToBeginningOfDocument(nil)
    }

    private func setGaps(_ spacing: [Int: CGFloat]) {
        guard spacing != gaps, let layout = layoutManager, let container = textContainer else { return }
        gaps = spacing
        layout.invalidateLayout(forCharacterRange: NSRange(location: 0, length: textStorage?.length ?? 0),
                                actualCharacterRange: nil)
        layout.ensureLayout(for: container)
        sizeToFit()
        needsDisplay = true
    }

    // Measure wrapped lines before adding paragraph spacing. Never insert
    // alignment whitespace into the source or into the undo history.
    func align(with peer: DiffTextView, anchors: [(left: Int, right: Int)], revision: Int) -> Bool {
        guard shownRevision == revision, peer.shownRevision == revision,
              !hasMarkedText(), !peer.hasMarkedText(),
              let lhs = layoutManager, let rhs = peer.layoutManager else { return false }
        syncing = true
        peer.syncing = true
        defer { syncing = false; peer.syncing = false }
        let y = visibleRect.minY
        setGaps([:])
        peer.setGaps([:])
        var l = 0, r = 0, lastL = -1, lastR = -1
        var a: [Int: CGFloat] = [:], b: [Int: CGFloat] = [:]
        var delta: CGFloat = 0
        func baseline(_ layout: NSLayoutManager, _ position: Int) -> CGFloat {
            let glyph = layout.glyphIndexForCharacter(at: position)
            return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + layout.location(forGlyphAt: glyph).y
        }
        for (x, z) in anchors {
            guard z >= lastR, x < (textStorage?.length ?? 0), z < (peer.textStorage?.length ?? 0) else { return false }
            if folds.visibleStart(x) != x || peer.folds.visibleStart(z) != z { continue }
            while l + 1 < starts.count && starts[l + 1] <= x { l += 1 }
            while r + 1 < peer.starts.count && peer.starts[r + 1] <= z { r += 1 }
            if starts[l] > lastL && peer.starts[r] > lastR {
                let ly = baseline(lhs, starts[l])
                let ry = baseline(rhs, peer.starts[r])
                let gap = ly - ry + delta
                if gap > 0 { b[peer.starts[r]] = gap }
                if gap < 0 { a[starts[l]] = -gap }
                delta -= gap
            }
            lastL = x
            lastR = z
        }
        setGaps(a)
        peer.setGaps(b)
        for editor in [self, peer] {
            editor.enclosingScrollView?.contentView.scroll(to: CGPoint(x: 0, y: y))
        }
        return true
    }

    override func didChangeText() {
        resetFolds()
        super.didChangeText()
        guard let model, !hasMarkedText() else { return }
        if original { model.left = string } else { model.right = string }
    }

    private func decorate(_ diff: TextDiff?) {
        guard let layout = layoutManager else { return }
        resetFolds()
        let hadGaps = !gaps.isEmpty
        gaps.removeAll(keepingCapacity: true)
        marks.removeAll(keepingCapacity: true)
        targets.removeAll(keepingCapacity: true)
        let ns = string as NSString
        let all = NSRange(location: 0, length: ns.length)
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
        starts = [0]
        while let last = starts.last, last < ns.length && starts.count <= 10000 {
            let next = NSMaxRange(ns.lineRange(for: NSRange(location: last, length: 0)))
            guard next > last else { break }
            starts.append(next)
        }
        if let diff, model?.json == true {
            folds.index = JSONFolds(string)
            window?.invalidateCursorRects(for: self)
            for change in diff.jsonChanges {
                guard let range = original ? change.left : change.right, NSMaxRange(range) <= ns.length else { continue }
                layout.addTemporaryAttribute(.backgroundColor, value: color.withAlphaComponent(0.30),
                                             forCharacterRange: range)
                var low = 0, high = starts.count
                while low < high {
                    let mid = (low + high) / 2
                    if starts[mid] <= range.location { low = mid + 1 } else { high = mid }
                }
                if low > 0 { marks.insert(starts[low - 1]) }
            }
        } else if let diff {
            let lines = original ? diff.original : diff.revised
            var missing = 0
            var nextLine = 0
            var group = 0
            for row in diff.rows {
                let index = original ? row.left : row.right
                if group < diff.groups.count && row.id == diff.groups[group] {
                    targets.append(nextLine)
                    group += 1
                }
                guard let index else { missing += 1; continue }
                nextLine = index + 1
                guard starts.indices.contains(index) else { continue }
                let start = starts[index]
                if missing > 0 { gaps[start] = CGFloat(missing) * lineHeight; missing = 0 }
                guard row.changed else { continue }
                let offsets = original ? row.removed : row.inserted
                marks.insert(start)
                guard !offsets.isEmpty else { continue }
                var pos = start, begin: Int?
                func flush() {
                    if let from = begin, from < pos, pos <= ns.length {
                        layout.addTemporaryAttribute(.backgroundColor, value: color.withAlphaComponent(0.28),
                                                     forCharacterRange: NSRange(location: from, length: pos - from))
                    }
                    begin = nil
                }
                for (offset, ch) in lines[index].enumerated() {
                    if offsets.contains(offset) { if begin == nil { begin = pos } }
                    else if begin != nil { flush() }
                    pos += ch.utf16.count
                }
                flush()
            }
        }
        if hadGaps || !gaps.isEmpty {
            layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        }
        if let container = textContainer {
            layout.ensureLayout(for: container)
            sizeToFit()
        }
        needsDisplay = true
    }

    func layoutManager(_ layoutManager: NSLayoutManager, paragraphSpacingBeforeGlyphAt glyphIndex: Int,
                       withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        gaps[folds.visibleStart(layoutManager.characterIndexForGlyph(at: glyphIndex))] ?? 0
    }

    func layoutManager(_ manager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange) -> Int {
        folds.layoutManager(manager, shouldGenerateGlyphs: glyphs, properties: properties,
                            characterIndexes: characterIndexes, font: font, forGlyphRange: range)
    }

    private func resetFolds() {
        guard !folds.index.rows.isEmpty else { return }
        if !folds.collapsed.isEmpty, let layoutManager { folds.update(layoutManager, reset: true) }
        folds.index = JSONFolds("")
        foldedChanges.removeAll()
        window?.invalidateCursorRects(for: self)
    }

    private func applyFold(_ row: Int, closed: Bool, changed: Bool) {
        guard let layout = layoutManager, let container = textContainer, let range = folds.index.rows[row] else { return }
        if closed {
            folds.collapsed.insert(row)
            if changed { foldedChanges.insert(row) }
            if range.contains(selectedRange().location) {
                setSelectedRange(NSRange(location: row, length: 0))
            }
        } else {
            folds.collapsed.remove(row)
            foldedChanges.remove(row)
        }
        folds.update(layout)
        layout.ensureLayout(for: container)
        sizeToFit()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func toggleFold(_ row: Int) {
        guard let model, !model.busy, let diff = model.result, !hasMarkedText(),
              let opening = folds.index.openings[row], let range = folds.index.rows[row] else { return }
        let peer = original ? model.rightView : model.leftView
        guard peer?.hasMarkedText() != true else { return }
        let pair = diff.jsonContainers.first { (original ? $0.left : $0.right) == opening }
        let other = pair.flatMap { pair in
            peer?.folds.index.openings.first { $0.value == (original ? pair.right : pair.left) }?.key
        }
        let closed = !folds.collapsed.contains(row)
        var changed = marks.contains(where: range.contains)
        if let peer, let other, let otherRange = peer.folds.index.rows[other] {
            changed = changed || peer.marks.contains(where: otherRange.contains)
            peer.applyFold(other, closed: closed, changed: changed)
        }
        applyFold(row, closed: closed, changed: changed)
        model.scheduleAlignment()
    }

    func revealFoldedChange(_ position: Int) {
        for row in folds.collapsed where folds.index.rows[row]?.contains(position) == true {
            toggleFold(row)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard !folds.index.rows.isEmpty, let layout = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let visible = layout.glyphRange(forBoundingRect: visibleRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        layout.enumerateLineFragments(forGlyphRange: visible) { rect, _, _, range, _ in
            let row = self.folds.visibleStart(layout.characterIndexForGlyph(at: range.location))
            if self.folds.index.rows[row] != nil {
                self.addCursorRect(NSRect(x: 0, y: rect.minY + origin.y, width: 52, height: rect.height), cursor: .pointingHand)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !folds.index.rows.isEmpty, let layout = layoutManager, let container = textContainer {
            let y = point.y - textContainerOrigin.y
            let glyph = layout.glyphIndex(for: CGPoint(x: 0, y: y), in: container)
            if glyph < layout.numberOfGlyphs {
                let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let row = folds.visibleStart(layout.characterIndexForGlyph(at: glyph))
                if y >= rect.minY, y < rect.maxY, folds.index.rows[row] != nil {
                    let end = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).maxX
                    if point.x < 52 || (folds.collapsed.contains(row) && (7...130).contains(point.x - textContainerOrigin.x - end)) {
                        toggleFold(row)
                        return
                    }
                }
            }
        }
        super.mouseDown(with: event)
    }

    func jump(_ group: Int) {
        if let model, model.json {
            guard !model.busy, let changes = model.result?.jsonChanges, changes.indices.contains(group),
                  let range = original ? changes[group].left : changes[group].right,
                  NSMaxRange(range) <= (textStorage?.length ?? 0) else { return }
            scrollRangeToVisible(NSRange(location: range.location, length: 1))
            showFindIndicator(for: range)
            return
        }
        guard targets.indices.contains(group), let layout = layoutManager, let scroll = enclosingScrollView else { return }
        let index = min(targets[group], starts.count - 1)
        let position = starts[index]
        let top = position < (textStorage?.length ?? 0)
            ? layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: position), effectiveRange: nil).minY
            : bounds.height
        scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX, y: max(0, top - 2 * lineHeight)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layout = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let glyphs = layout.glyphRange(forBoundingRect: visibleRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        guard glyphs.length > 0 else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        var n = 0
        layout.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, range, _ in
            let pos = self.folds.visibleStart(layout.characterIndexForGlyph(at: range.location))
            while n < self.starts.count && self.starts[n] < pos { n += 1 }
            guard n < self.starts.count, self.starts[n] == pos else { return }
            // TextKit includes paragraph spacing in the fragment on some layouts.
            let padding = min(self.gaps[pos] ?? 0, max(0, fragment.height - 16))
            let line = NSRect(x: 0, y: origin.y + fragment.minY + padding, width: self.bounds.width, height: fragment.height - padding)
            let closed = self.folds.collapsed.contains(pos)
            let changed = self.marks.contains(pos) || self.foldedChanges.contains(pos)
            if changed && self.model?.json != true {
                self.color.withAlphaComponent(0.11).setFill()
                line.fill()
            }
            let foldable = self.folds.index.rows[pos] != nil
            if foldable { FoldLayout.drawChevron(closed: closed, x: 44, y: line.midY) }
            let symbol = changed && !foldable ? (self.original ? "−" : "+") : " "
            let label = "\(n + 1)  " + symbol
            if closed, let count = self.folds.index.counts[pos] {
                let used = layout.lineFragmentUsedRect(forGlyphAt: range.location, effectiveRange: nil)
                let hint = "…  \(count) 行" + (self.foldedChanges.contains(pos) ? " · 有差异" : "")
                hint.draw(at: CGPoint(x: origin.x + used.maxX + 8, y: line.midY - 7),
                          withAttributes: [.font: font, .foregroundColor: changed ? self.color : NSColor.controlAccentColor])
            }
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: changed ? self.color : NSColor.secondaryLabelColor]
            let size = label.size(withAttributes: attrs)
            label.draw(at: CGPoint(x: 48 - size.width, y: line.midY - size.height / 2), withAttributes: attrs)
        }
    }
}

struct LiveDiffEditor: NSViewRepresentable {
    @ObservedObject var model: DiffWindow
    let original: Bool

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 300, height: proposal.height ?? 180)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        let editor = DiffTextView(model: model, original: original)
        scroll.documentView = editor
        editor.observeScroll(scroll.contentView)
        if original { model.leftView = editor } else { model.rightView = editor }
        if model.left.isEmpty == original {
            DispatchQueue.main.async { [weak editor] in editor?.window?.makeFirstResponder(editor) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? DiffTextView)?.update(model)
    }
}
