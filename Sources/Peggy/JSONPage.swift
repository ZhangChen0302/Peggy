import SwiftUI
import PeggyCore

private final class CodeText: NSTextView {
    private var starts = [0]
    let folds = FoldLayout()

    func install(_ index: JSONFolds) {
        folds.index = index
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard !folds.index.rows.isEmpty, let layout = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let visible = layout.glyphRange(forBoundingRect: visibleRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        layout.enumerateLineFragments(forGlyphRange: visible) { rect, _, _, range, _ in
            if self.folds.index.rows[self.folds.visibleStart(layout.characterIndexForGlyph(at: range.location))] != nil {
                self.addCursorRect(NSRect(x: 0, y: rect.minY + origin.y, width: 57, height: rect.height), cursor: .pointingHand)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if (p.x < 57 || !folds.collapsed.isEmpty), !hasMarkedText(), let layout = layoutManager, let container = textContainer {
            let y = p.y - textContainerOrigin.y
            let glyph = layout.glyphIndex(for: NSPoint(x: 0, y: y), in: container)
            if glyph < layout.numberOfGlyphs {
                let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                let line = folds.visibleStart(layout.characterIndexForGlyph(at: glyph))
                if y >= fragment.minY && y < fragment.maxY, let range = folds.index.rows[line] {
                    if p.x >= 57 {
                        let used = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
                        guard folds.collapsed.contains(line),
                              (7...125).contains(p.x - textContainerOrigin.x - used.maxX) else {
                            super.mouseDown(with: event)
                            return
                        }
                    }
                    if !folds.collapsed.insert(line).inserted { folds.collapsed.remove(line) }
                    else if range.contains(selectedRange().location) {
                        setSelectedRange(NSRange(location: line, length: 0))
                    }
                    folds.update(layout)
                    layout.ensureLayout(for: container)
                    sizeToFit()
                    window?.invalidateCursorRects(for: self)
                    needsDisplay = true
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }

    override func didChangeText() {
        starts = [0]
        if !folds.collapsed.isEmpty, let layout = layoutManager { folds.update(layout, reset: true) }
        folds.index = JSONFolds("")
        super.didChangeText()
        needsDisplay = true
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layout = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let text = string as NSString
        let caret = selectedRange().location
        let area = visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: area, in: container)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        func number(_ index: Int?, at fragment: CGRect, active: Bool) {
            let row = fragment.offsetBy(dx: 0, dy: origin.y)
            if active && window?.firstResponder === self {
                NSColor.controlAccentColor.withAlphaComponent(0.065).setFill()
                NSRect(x: 0, y: row.minY, width: bounds.width, height: row.height).fill()
            }
            guard let index else { return }
            let key = starts[index - 1]
            if folds.index.rows[key] != nil {
                let closed = folds.collapsed.contains(key)
                if closed, let count = folds.index.counts[key] {
                    let glyph = layout.glyphIndexForCharacter(at: key)
                    let used = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
                    let label = "···  已折叠 \(count) 行" as NSString
                    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.controlAccentColor]
                    let size = label.size(withAttributes: attrs)
                    let box = NSRect(x: used.maxX + origin.x + 7, y: used.midY + origin.y - 8,
                                     width: size.width + 12, height: 16)
                    NSColor.controlAccentColor.withAlphaComponent(0.11).setFill()
                    NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
                    label.draw(at: CGPoint(x: box.minX + 6, y: box.midY - size.height / 2), withAttributes: attrs)
                }
                let path = NSBezierPath()
                let x: CGFloat = 48, y = row.midY
                path.move(to: CGPoint(x: x - (closed ? 2 : 3.5), y: y - (closed ? 3.5 : 2)))
                path.line(to: CGPoint(x: x + (closed ? 2 : 0), y: y + (closed ? 0 : 2)))
                path.line(to: CGPoint(x: x + (closed ? -2 : 3.5), y: y + (closed ? 3.5 : -2)))
                path.lineWidth = 1.6
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                (closed ? NSColor.controlAccentColor : NSColor.secondaryLabelColor).setStroke()
                path.stroke()
            }
            let label = String(index) as NSString
            let style: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: active ? NSColor.labelColor : NSColor.secondaryLabelColor]
            let size = label.size(withAttributes: style)
            label.draw(at: CGPoint(x: 36 - size.width, y: row.midY - size.height / 2), withAttributes: style)
        }
        // Cache logical line boundaries lazily. Wrapped fragments share one line number.
        if glyphs.length > 0 {
            let last = layout.characterIndexForGlyph(at: NSMaxRange(glyphs) - 1)
            while let start = starts.last, start <= last && start < text.length {
                let end = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
                guard end > start else { break }
                starts.append(end)
            }
            var low = 0, high = starts.count
            let first = layout.characterIndexForGlyph(at: glyphs.location)
            while low < high {
                let mid = (low + high) / 2
                if starts[mid] < first { low = mid + 1 } else { high = mid }
            }
            layout.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, range, _ in
                let start = self.folds.visibleStart(layout.characterIndexForGlyph(at: range.location))
                let end = NSMaxRange(layout.characterRange(forGlyphRange: range, actualGlyphRange: nil))
                let active = caret >= start && (caret < end || (caret == end && end == text.length && layout.extraLineFragmentRect.isEmpty))
                while low < self.starts.count && self.starts[low] < start { low += 1 }
                guard low < self.starts.count, start == self.starts[low] else {
                    if active { number(nil, at: fragment, active: true) }
                    return
                }
                number(low + 1, at: fragment, active: active)
                low += 1
            }
        }
        if !layout.extraLineFragmentRect.isEmpty, starts.last == text.length {
            number(starts.count, at: layout.extraLineFragmentRect, active: caret == text.length)
        }
    }

    override func paste(_ sender: Any?) {
        let full = selectedRange().length == (string as NSString).length
        super.paste(sender)
        if full, !string.isEmpty, let page = delegate as? JSONPage { page.refresh(.format) }
    }
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
}

@MainActor
final class JSONPage: NSObject, ObservableObject, Identifiable, NSTextViewDelegate {
    let id = UUID()
    let title: String
    let scroll = NSScrollView()
    let editor: NSTextView = CodeText()
    var darkEditor = false
    var source: String { editor.string }
    @Published var treeMode = false
    @Published var query = "" { didSet { search() } }
    @Published var tree: JSONTree?
    @Published var matches: [Int] = []
    @Published var located: Int?
    @Published var collapsed: Set<Int> = []
    @Published var failure = ""
    @Published var notice = ""
    @Published var searchError = ""
    @Published var indent = 2
    @Published var quotes = true
    @Published var busy = false
    @Published var dark = false
    @Published var map: JSONMapSession?
    private var updatingMap = false
    private var savedMap: JSONMapSession.Snapshot?
    private var work: Task<Void,Never>?
    private var searchWork: Task<Void,Never>?

    init(_ title: String) {
        self.title = title
        super.init()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.allowsUndo = true
        editor.undoManager?.levelsOfUndo = 50
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainerInset = NSSize(width: 54, height: 14)
        editor.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        editor.layoutManager?.delegate = (editor as? CodeText)?.folds
        editor.delegate = self
        scroll.documentView = editor
    }

    func highlight() {
        guard !editor.hasMarkedText(), let layout = editor.layoutManager else { return }
        guard source.utf8.count <= 120_000 else { return }
        let styled = JSONCode.styled(source, dark: darkEditor)
        styled.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: styled.length)) { color, range, _ in
            if let color { layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range) }
        }
    }

    func replace(_ text: String) {
        guard text != source else { return }
        editor.breakUndoCoalescing()
        // The editor owns its undo manager. Do not let two programmatic replacements
        // share AppKit's implicit event group when the run loop is busy.
        let undo = editor.undoManager
        if undo?.groupsByEvent == true, undo?.groupingLevel == 1 { undo?.endUndoGrouping() }
        let isolate = undo?.groupingLevel == 0 && undo?.groupsByEvent == true
        if isolate {
            undo?.groupsByEvent = false
            undo?.beginUndoGrouping()
        }
        defer {
            if isolate {
                undo?.endUndoGrouping()
                undo?.groupsByEvent = true
            }
        }
        let range = NSRange(location: 0, length: (source as NSString).length)
        guard editor.shouldChangeText(in: range, replacementString: text) else { return }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        let content = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: NSColor.textColor, .paragraphStyle: style
        ])
        editor.textStorage?.replaceCharacters(in: range, with: content)
        editor.didChangeText()
        editor.breakUndoCoalescing()
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.scrollToBeginningOfDocument(nil)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        editor.setNeedsDisplay(editor.visibleRect)
    }

    func textDidChange(_ notification: Notification) {
        guard !updatingMap, !editor.hasMarkedText() else { return }
        refresh()
    }

    func stop() {
        work?.cancel()
        searchWork?.cancel()
        busy = false
        map = nil
    }

    func refresh(_ operation: JSONOperation? = nil) {
        savedMap?.history.removeAll { if case .edit = $0 { return true }; return false }
        stop()
        notice = ""
        failure = ""
        searchError = ""
        matches = []
        tree = nil
        located = nil
        collapsed = []
        let input = source, indent = indent, quotes = quotes
        guard !input.isEmpty else { savedMap = nil; return }
        busy = true
        work = Task { [weak self] in
            do {
                if operation == nil { try await Task.sleep(for: .milliseconds(140)) }
                try Task.checkCancellation()
                let task = Task.detached(priority: .userInitiated) { () -> (String?, JSONTree?, JSONFolds) in
                    if let operation { return (try operation.apply(input, indent: indent, quotes: quotes), nil, JSONFolds("")) }
                    return (nil, try JSONTree(input), JSONFolds(input))
                }
                let (output, tree, folds) = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                guard let self, !Task.isCancelled, !editor.hasMarkedText(), source == input else { return }
                busy = false
                if let output {
                    treeMode = false
                    if output == input { refresh() } else { replace(output) }

                } else {
                    (editor as? CodeText)?.install(folds)
                    self.tree = tree
                    highlight()
                    search()
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                busy = false
                highlight()
                switch error {
                case JSONToolError.notEscaped: failure = "请检查引号和反斜杠"
                case JSONToolError.tooLarge: failure = "内容或层级过大，请分段处理"
                case JSONToolError.trailingComma: failure = "请删除末尾多余的逗号"
                case JSONToolError.invalid(let offset):
                    failure = "JSON 格式有误" + (offset.map { "（位置 \($0) 附近）" } ?? "")
                default: failure = "无法解析 JSON"
                }
            }
        }
    }

    private func search() {
        searchWork?.cancel()
        matches = []
        searchError = ""
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let tree else { return }
        located = nil
        searchWork = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(100))
                let ids = try await Task.detached { q.first == "$" ? try tree.query(q) : tree.fields(q) }.value
                guard !Task.isCancelled else { return }
                self?.matches = ids
                if ids.isEmpty { self?.searchError = "没有匹配的字段" }
            } catch JSONTree.QueryError.complexity {
                if !Task.isCancelled { self?.searchError = "查询过于复杂，请缩小范围" }
            } catch {
                if !Task.isCancelled { self?.searchError = "请检查 JSONPath，例如 $.items[*].name 或 $..id" }
            }
        }
    }

    var filtering: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func applyNode(_ draft: JSONTree.Edit) throws {
        guard let map else { throw JSONTree.EditError.stale }
        let output = try map.tree.applying(draft, to: source)
        guard output != source else { return }
        let updated = try JSONTree(output)
        updatingMap = true
        defer { updatingMap = false }
        replace(output)
        guard source == output else { throw JSONTree.EditError.stale }
        syncNode(updated, undoing: false)
    }

    func undoNode() -> Bool {
        guard let undo = editor.undoManager, undo.canUndo else { return false }
        updatingMap = true
        defer { updatingMap = false }
        undo.undo()
        guard let updated = try? JSONTree(source) else {
            undo.redo()
            return false
        }
        syncNode(updated, undoing: true)
        return true
    }

    private func syncNode(_ updated: JSONTree, undoing: Bool) {
        (editor as? CodeText)?.install(JSONFolds(source))
        tree = updated
        map?.update(updated, undoing: undoing)
        notice = undoing ? "已撤销编辑" : "已更新"
        highlight()
        search()
    }

    func leaveMap() {
        guard let map else { return }
        savedMap = map.snapshot()
        self.map = nil
        notice = ""
    }

    func render() {
        guard let tree else { return }
        map = JSONMapSession(tree, dark: dark, restoring: savedMap)
        if map != nil { savedMap = nil }
        notice = map == nil ? "脑图过大，请提取部分 JSON 后重试" : ""
    }

    func copy(_ value: String, to board: NSPasteboard = .general) {
        board.clearContents()
        notice = board.setString(value, forType: .string) ? "已复制" : "复制失败"
    }

    func copyImage(to board: NSPasteboard = .general) {
        guard let picture = map?.layout.image() else { notice = "图片过大，请先折叠部分分支"; return }
        if Screenshot.copy(picture, to: board) { notice = "图片已复制" }
        else { notice = "复制失败" }
    }
    func save() {
        guard let picture = map?.layout.image() else { notice = "图片过大，请先折叠部分分支"; return }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.png]
        dialog.nameFieldStringValue = "JSON 脑图.png"
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do {
            guard let png = picture.shotPNG else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: url, options: .atomic)
            notice = "已保存 PNG"
        } catch { notice = "保存失败，请检查目录权限" }
    }
}
