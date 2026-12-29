import SwiftUI
import PeggyCore

private final class CodeText: NSTextView {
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
    @Published var mapDepth = 0
    @Published var picture: CGImage?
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
        editor.textContainerInset = NSSize(width: 12, height: 14)
        editor.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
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

    func textDidChange(_ notification: Notification) {
        guard !editor.hasMarkedText() else { return }
        refresh()
    }

    func stop() {
        work?.cancel()
        searchWork?.cancel()
        busy = false
        picture = nil
    }

    func refresh(_ operation: JSONOperation? = nil) {
        stop()
        notice = ""
        failure = ""
        searchError = ""
        matches = []
        tree = nil
        located = nil
        collapsed = []
        let input = source, indent = indent, quotes = quotes
        guard !input.isEmpty else { return }
        busy = true
        work = Task { [weak self] in
            do {
                if operation == nil { try await Task.sleep(for: .milliseconds(140)) }
                try Task.checkCancellation()
                let task = Task.detached(priority: .userInitiated) { () -> (String?, JSONTree?) in
                    if let operation { return (try operation.apply(input, indent: indent, quotes: quotes), nil) }
                    return (nil, try JSONTree(input))
                }
                let (output, tree) = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                guard let self, !Task.isCancelled, !editor.hasMarkedText(), source == input else { return }
                busy = false
                if let output {
                    treeMode = false
                    if output == input { refresh() } else { replace(output) }

                } else {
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

    func render() {
        guard let tree else { return }
        let levels = mapDepth == 0 ? [0, 3, 2, 1] : Array((1...mapDepth).reversed())
        for level in levels {
            if let image = JSONMindMap.image(tree, dark: dark, depth: level) {
                picture = image
                notice = level == mapDepth ? "长文本以省略号显示" : "脑图过大，已折叠到第 \(level) 层"
                mapDepth = level
                return
            }
        }
        picture = nil
        notice = "脑图过大，请提取部分 JSON 后重试"
    }

    func copy(_ value: String, to board: NSPasteboard = .general) {
        board.clearContents()
        notice = board.setString(value, forType: .string) ? "已复制" : "复制失败"
    }

    func copyImage(to board: NSPasteboard = .general) {
        guard let picture else { return }
        if Screenshot.copy(picture, to: board) { self.picture = nil; notice = "图片已复制" }
        else { notice = "复制失败" }
    }
    func save() {
        guard let picture else { return }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.png]
        dialog.nameFieldStringValue = "JSON 脑图.png"
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do {
            guard let png = picture.shotPNG else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: url, options: .atomic)
            self.picture = nil
            notice = "已保存 PNG"
        } catch { notice = "保存失败，请检查目录权限" }
    }
}
