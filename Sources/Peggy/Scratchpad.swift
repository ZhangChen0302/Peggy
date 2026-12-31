import SwiftUI
import PeggyCore
import UniformTypeIdentifiers

private final class DraftPanel: TranslationWindow {
    weak var pad: Scratchpad?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if attachedSheet == nil, let pad {
            if flags == .command && event.keyCode == 45 { pad.create(); return true }
            if flags == .command && event.keyCode == 1 { pad.save(); return true }
            if flags == [.command, .shift], [30,33].contains(event.keyCode) {
                pad.step(event.keyCode == 30 ? 1 : -1)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if attachedSheet == nil && event.type == .keyDown && event.keyCode == 53 && (firstResponder as? NSTextView)?.hasMarkedText() != true {
            close()
            return
        }
        super.sendEvent(event)
    }
}

private final class PageEditor: NSTextView {
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
}

@MainActor
final class DraftPage: Identifiable {
    let id = UUID()
    let number: Int
    let editor: NSTextView = PageEditor()
    let scroll = NSScrollView()
    var name = ""
    var count = 0
    var modified = Date()
    var title: String { name.isEmpty ? "草稿 \(number)" : name }
    var preview: String {
        let start = editor.string.prefix(100).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return start.isEmpty ? "空白草稿" : start
    }
    var color: Color { [Color.peggyAccent, .teal, .indigo, .pink, .blue][(number - 1) % 5] }

    init(_ number: Int) {
        self.number = number
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        editor.textContainerInset = NSSize(width: 17, height: 12)
        editor.autoresizingMask = [.width]
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.textContainer?.widthTracksTextView = true
        editor.drawsBackground = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = editor
    }
}

@MainActor
final class Scratchpad: NSObject, ObservableObject, NSTextViewDelegate {
    weak var recovery: SessionRecovery?
    var draftChanged: () -> Void = {}
    var json: (String) -> Void = { _ in }
    func sendToJSON() { json((editor.string as NSString).substring(with: range)) }
    var compare: (String) -> Void = { _ in }
    func sendToDiff() { compare((editor.string as NSString).substring(with: range)) }
    private(set) var panel: NSPanel?
    @Published var sidebar = true
    @Published private(set) var pages: [DraftPage]
    @Published private(set) var current: DraftPage
    @Published private(set) var message = ""
    @Published private(set) var removed: DraftPage?
    private var serial = 1
    var editor: NSTextView { current.editor }
    var count: Int { current.count }
    var selected: Bool { editor.selectedRange().length > 0 }

    override init() {
        let page = DraftPage(1)
        pages = [page]
        current = page
        super.init()
        editor.delegate = self
    }

    func loadDrafts(_ drafts: [EditingSession.Draft], selected: Int) {
        pages = drafts.map { draft in
            let page = DraftPage(draft.number)
            page.name = draft.name
            page.editor.string = draft.text
            page.count = draft.text.count
            return page
        }
        serial = pages.map(\.number).max() ?? 1
        select(pages[selected])
    }

    func create(copying original: DraftPage? = nil, text: String = "") {
        serial += 1
        let page = DraftPage(serial)
        if let original {
            page.name = original.title + " 副本"
            page.editor.string = original.editor.string
            page.count = original.count
        } else if !text.isEmpty {
            page.editor.string = text
            page.count = text.count
        }
        pages.insert(page, at: 0)
        select(page)
    }

    func select(_ page: DraftPage) {
        guard pages.contains(where: { $0 === page }) else { return }
        editor.breakUndoCoalescing()
        current = page
        editor.delegate = self
        message = ""
        focus()
    }

    func step(_ delta: Int) {
        guard let i = pages.firstIndex(where: { $0 === current }) else { return }
        select(pages[(i + pages.count + delta) % pages.count])
    }

    func remove(_ page: DraftPage) {
        guard let index = pages.firstIndex(where: { $0 === page }) else { return }
        removed = page
        pages.remove(at: index)
        if pages.isEmpty { create() }
        else if page === current { select(pages[min(index, pages.count - 1)]) }
    }

    func restore() {
        guard let removed else { return }
        pages.insert(removed, at: 0)
        self.removed = nil
        select(removed)
    }

    func rename(_ page: DraftPage) {
        guard let panel else { return }
        let alert = NSAlert()
        alert.messageText = "重命名草稿"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 270, height: 24))
        field.stringValue = page.title
        alert.accessoryView = field
        alert.addButton(withTitle: "完成")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self else { return }
            if response == .alertFirstButtonReturn {
                self.objectWillChange.send()
                self.draftChanged()
                page.name = String(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            }
            self.focus()
        }
    }

    func open() {
        if panel == nil {
            let win = DraftPanel(contentRect: CGRect(x: 0, y: 0, width: 790, height: 490),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            win.pad = self
            win.title = "草稿纸"
            win.peggyLabel = "草稿纸"
            win.isReleasedWhenClosed = false
            win.isRestorable = false
            win.hidesOnDeactivate = false
            win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            win.contentView = NSHostingView(rootView: DraftView(pad: self))
            win.prepareTool(.scratch)
            panel = win
        }
        panel?.recallPeggyWindow()
        focus()
    }

    private func focus() {
        panel?.initialFirstResponder = editor
        if editor.window != nil { panel?.makeFirstResponder(editor) }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel?.isVisible == true else { return }
            self.panel?.makeFirstResponder(self.editor)
        }
    }

    func textDidChange(_ notification: Notification) {
        guard notification.object as? NSTextView === editor else { return }
        current.count = editor.string.count
        draftChanged()
        current.modified = Date()
        message = ""
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        objectWillChange.send()
    }
    private var range: NSRange {
        let selection = editor.selectedRange()
        return selection.length == 0 ? NSRange(location: 0, length: editor.textStorage?.length ?? 0) : selection
    }

    func transform(_ action: (String) -> String?, error: String) {
        let target = range
        guard let result = action((editor.string as NSString).substring(with: target)) else {
            message = error
            return
        }
        replace(target, result)
    }
    private func replace(_ target: NSRange, _ result: String) {
        panel?.makeFirstResponder(editor)
        editor.breakUndoCoalescing()
        editor.insertText(result, replacementRange: target)
        editor.breakUndoCoalescing()
        editor.setSelectedRange(NSRange(location: target.location, length: result.utf16.count))
    }
    func clear() {
        replace(NSRange(location: 0, length: editor.textStorage?.length ?? 0), "")
        message = "已清空 · ⌘Z 撤销"
    }
    func copy(to board: NSPasteboard = .general) {
        let text = (editor.string as NSString).substring(with: range)
        guard !text.isEmpty else { return }
        board.clearContents()
        message = board.setString(text, forType: .string) ? "已复制" : "复制失败"
    }
    func save() {
        guard let panel else { return }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.plainText]
        let page = current
        dialog.nameFieldStringValue = page.title.replacingOccurrences(of: "/", with: "-") + ".txt"
        dialog.beginSheetModal(for: panel) { [weak self] result in
            guard let self, result == .OK, let url = dialog.url else { return }
            do {
                try page.editor.string.write(to: url, atomically: true, encoding: .utf8)
                self.message = "已另存为 TXT"
            } catch { self.message = "保存失败，请检查目录权限" }
        }
    }
}

private struct DraftEditor: NSViewRepresentable {
    let page: DraftPage
    func makeNSView(context: Context) -> NSScrollView { page.scroll }
    func updateNSView(_ view: NSScrollView, context: Context) {}
}

private struct DraftStatus: View {
    @ObservedObject var model: SessionRecovery
    let empty: Bool
    var body: some View {
        if !model.error.isEmpty {
            Label("恢复异常", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).help(model.error)
        } else if !model.enabled {
            Label("仅在内存中", systemImage: "memorychip")
        } else if empty {
            Text("⌘N 新建草稿")
        } else if model.saving {
            Text("正在暂存…")
        } else {
            Label(model.keep ? "已暂存 · 退出后保留" : "已暂存 · 正常退出清空", systemImage: "checkmark.circle")
        }
    }
}

private struct DraftView: View {
    @ObservedObject var pad: Scratchpad
    @State private var targeted = false
    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("全部草稿").font(.headline)
                Text("\(pad.pages.count)").foregroundStyle(.secondary).font(.caption.monospacedDigit())
                Spacer()
                Button { pad.create() } label: {
                    Image(systemName: "plus").font(.body.bold()).foregroundStyle(.white)
                        .frame(width: 25, height: 25).background(Color.peggyFill.gradient, in: RoundedRectangle(cornerRadius: 8))
                }.actionHint("新建草稿 · ⌘N")
            }.padding(.horizontal, 16).frame(height: 46)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(pad.pages) { page in
                            row(page).id(page.id)
                        }
                    }.padding(.horizontal, 9)
                }.onChange(of: pad.current.id, initial: true) { _, id in proxy.scrollTo(id) }
            }
            if pad.removed != nil {
                Button("恢复上一张已删除草稿", action: pad.restore).font(.caption).padding(10)
            }
        }.frame(width: 191).background(Color.peggyAccent.opacity(targeted ? 0.16 : 0.045))
        .dropDestination(for: String.self) { parts, _ in
            let text = parts.joined(separator: "\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            pad.create(text: text)
            return true
        } isTargeted: { targeted = $0 }
    }

    private func row(_ page: DraftPage) -> some View {
        let active = pad.current === page
        return Button { pad.select(page) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: "doc.text.fill").foregroundStyle(page.color)
                    Text(page.title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    Color.clear.frame(width: 18, height: 14)
                }
                Text(page.preview).foregroundStyle(.secondary).font(.callout)
                HStack {
                    Text(page.modified, style: .time)
                    Spacer()
                    Text("\(page.count) 字")
                }.font(.caption2).foregroundStyle(.secondary)
            }.lineLimit(1).padding(11)
                .background(active ? Color.peggyAccent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                .contentShape(Rectangle())
        }
        .buttonStyle(PeggyButtonStyle(kind: .shortcut))
        .overlay(alignment: .leading) {
            if active { Capsule().fill(Color.peggyAccent).frame(width: 3, height: 34).allowsHitTesting(false) }
        }
        .overlay(alignment: .topTrailing) {
            Menu { actions(page) } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().actionHint("更多操作")
                .padding(10)
        }
        .contextMenu { actions(page) }
    }

    @ViewBuilder private func actions(_ page: DraftPage) -> some View {
        Button("重命名…") { pad.rename(page) }
        Button("制作副本") { pad.create(copying: page) }
        Divider()
        Button("删除草稿", role: .destructive) { pad.remove(page) }
    }

    var body: some View {
        HStack(spacing: 0) {
            if pad.sidebar { sidebar; Divider() }
            paper
        }.buttonStyle(.plain).frame(minWidth: 620, minHeight: 320)
            .background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
    }

    private var paper: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                EditorAction(symbol: "sidebar.left", title: pad.sidebar ? "专注编辑 · 隐藏列表" : "显示草稿列表", iconOnly: true) {
                    pad.sidebar.toggle()
                }
                if !pad.sidebar {
                    EditorAction(symbol: "plus", title: "新建草稿 · ⌘N", iconOnly: true) { pad.create() }
                }
                Menu {
                    Button(pad.selected ? "对比选中文字…" : "对比全文…") { pad.sendToDiff() }
                    Divider()
                    Button("送到 JSON 工具…") { pad.sendToJSON() }
                    Button("格式化 JSON") { pad.transform({ ScratchText.json($0, pretty: true) }, error: "请提供 JSON 对象或数组") }
                    Button("压缩 JSON") { pad.transform({ ScratchText.json($0, pretty: false) }, error: "请提供 JSON 对象或数组") }
                    Divider()
                    Button("时间戳转本地时间") { pad.transform({ ScratchText.date($0) }, error: "请选择 10 或 13 位时间戳") }
                } label: { Label("文本工具", systemImage: "wand.and.stars") }
                .menuStyle(.borderlessButton).fixedSize().disabled(pad.count == 0)
                .actionHint("有选区时只处理选区，否则处理全文")
                Spacer()
                EditorAction(symbol: "square.and.arrow.down", title: "另存为 TXT", iconOnly: true) { pad.save() }.disabled(pad.count == 0)
                EditorAction(symbol: "eraser", title: "清空全文，可用 ⌘Z 撤销", iconOnly: true) { pad.clear() }.disabled(pad.count == 0)
                Divider().frame(height: 18).padding(.horizontal, 4)
                EditorAction(symbol: "doc.on.doc", title: pad.selected ? "复制选中" : "复制全部", primary: true) {
                    pad.copy()
                }.disabled(pad.count == 0)
            }.editorToolbar()
            Divider()
            HStack {
                Button { pad.rename(pad.current) } label: {
                    HStack(spacing: 8) {
                        Text(pad.current.title).font(.system(size: 21, weight: .bold)).lineLimit(1)
                        Image(systemName: "pencil").foregroundStyle(.tertiary)
                    }
                }.actionHint("重命名")
                Spacer()
            }.padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 6)
            DraftEditor(page: pad.current).id(pad.current.id)
                .overlay(alignment: .topLeading) {
                    if pad.count == 0 {
                        Text("随手写点什么，或粘贴日志、代码…").font(.system(size: 14)).foregroundStyle(.tertiary)
                            .padding(.leading, 22).padding(.top, 12).allowsHitTesting(false)
                    }
                }
            Divider()
            HStack {
                if !pad.message.isEmpty { Text(pad.message) }
                else if let recovery = pad.recovery { DraftStatus(model: recovery, empty: pad.count == 0) }
                Spacer()
                Text("\(pad.count) 字").monospacedDigit()
            }.editorFooter()
        }.background(Color(nsColor: .textBackgroundColor))
    }
}
