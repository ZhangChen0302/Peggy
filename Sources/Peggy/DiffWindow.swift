import SwiftUI
import PeggyCore

@MainActor
final class DiffWindow: NSObject, ObservableObject, NSWindowDelegate {
    @Published var left = "" { didSet { refresh() } }
    @Published var right = "" { didSet { refresh() } }
    @Published var trim = false { didSet { refresh() } }
    @Published var json = false { didSet { resetComparison(); refresh() } }
    @Published var ignoreCase = false { didSet { refresh() } }
    @Published var onlyChanges = false

    weak var leftView: DiffTextView?
    weak var rightView: DiffTextView?
    private(set) var revision = 0
    private var formatting: Task<Void, Never>?
    private var alignment: Task<Void, Never>?
    var aligned = false

    func scheduleAlignment() {
        guard json, !busy, result != nil else { return }
        alignment?.cancel()
        alignment = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
            guard let self, json, !busy, let leftView, let rightView, let result else { return }
            aligned = leftView.align(with: rightView, anchors: result.jsonAnchors, revision: revision)
        }
    }

    func formatJSON() {
        guard json, let leftView, let rightView, !leftView.hasMarkedText(), !rightView.hasMarkedText() else { return }
        formatting?.cancel()
        let a = left, b = right
        formatting = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { try JSONTree.formatPair(a, b) }
            let output = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled, json, !leftView.hasMarkedText(), !rightView.hasMarkedText(),
                  leftView.string.utf8.elementsEqual(a.utf8), rightView.string.utf8.elementsEqual(b.utf8) else { return }
            formatting = nil
            switch output {
            case .success(let pair):
                leftView.applyFormat(pair.0)
                rightView.applyFormat(pair.1)
                notify("已格式化")
            case .failure(TextDiff.Failure.duplicateKey(let original)):
                notify((original ? "原文" : "新版") + "含有重复字段名，未格式化")
            case .failure(TextDiff.Failure.invalidJSON(let original)):
                notify((original ? "原文" : "新版") + "不是有效的 JSON，未格式化")
            case .failure: notify("内容过大，未格式化")
            }
        }
    }

    private func refresh() {
        formatting?.cancel()
        alignment?.cancel()
        aligned = false
        guard panel != nil else { return }
        scheduleComparison()
    }
    @Published var result: TextDiff?
    @Published private var notice = ""
    @Published private var errorMessage = ""
    var message: String { notice.isEmpty ? errorMessage : notice }

    func notify(_ text: String) {
        dismissal?.cancel()
        notice = text
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.notice = ""
        }
    }

    private var dismissal: Task<Void, Never>?
    @Published var current = 0
    @Published var busy = false
    @Published var pending: String?
    private var job: Task<Void, Never>?
    private(set) var panel: NSPanel?

    func open(_ text: String? = nil) {
        if panel == nil {
            let win = TranslationWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 580),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            win.title = "文本对比"
            win.peggyLabel = win.title
            win.isReleasedWhenClosed = false
            win.isRestorable = false
            win.hidesOnDeactivate = false
            win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: DiffView(model: self))
            host.sizingOptions = []
            win.contentView = host
            win.contentMinSize = NSSize(width: 740, height: 340)
            win.prepareTool(.diff)
            win.delegate = self
            panel = win
            refresh()
        }
        panel?.recallPeggyWindow()
        guard let text, !text.isEmpty else { return }
        if left.isEmpty || right.isEmpty {
            receive(text, original: left.isEmpty)
        } else { pending = text }
    }

    func receive(_ text: String, original: Bool) {
        if original { left = text } else { right = text }
    }

    private func resetComparison() {
        job?.cancel()
        job = nil
        revision &+= 1
        result = nil
        errorMessage = ""
        notice = ""
        busy = false
        current = 0
    }

    private func scheduleComparison() {
        guard !left.isEmpty || !right.isEmpty, !json || (!left.isEmpty && !right.isEmpty) else {
            resetComparison()
            return
        }
        // Retain the previous alignment while the user is typing.
        job?.cancel()
        errorMessage = ""
        notice = ""
        busy = true
        let a = left, b = right, trim = trim, json = json, ignoreCase = ignoreCase
        job = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(105)) } catch { return }
            let work = Task.detached(priority: .userInitiated) { try TextDiff(a, b, trim: trim, ignoreCase: ignoreCase, json: json) }
            let output = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled else { return }
            self.revision &+= 1
            self.busy = false
            self.current = 0
            if case .failure = output { self.result = nil }
            switch output {
            case .success(let diff): self.result = diff
            case .failure(TextDiff.Failure.duplicateKey(let original)):
                self.errorMessage = (original ? "原文" : "新版") + "含有重复字段名，请先消除重复或切换到文本对比"
            case .failure(TextDiff.Failure.invalidJSON(let original)):
                self.errorMessage = (original ? "原文" : "新版") + "不是有效的 JSON，请检查后重试"
            case .failure: self.errorMessage = "文本或差异范围过大，请分段对比"
            }
        }
    }

    func locate(_ index: Int) {
        guard !busy, result?.groups.indices.contains(index) == true else { return }
        current = index
        if json, let change = result?.jsonChanges[index] {
            if let range = change.left { leftView?.revealFoldedChange(range.location) }
            if let range = change.right { rightView?.revealFoldedChange(range.location) }
        }
        leftView?.jump(index)
        rightView?.jump(index)
    }

    func windowWillClose(_ notification: Notification) {
        pending = nil
        formatting?.cancel()
        alignment?.cancel()
        resetComparison()
        panel?.contentView = nil
        panel = nil
    }
}

private struct DiffView: View {
    @ObservedObject var model: DiffWindow
    @State private var clear = false
    @State private var showPaths = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("对比方式", selection: $model.json) {
                    Text("文本").tag(false)
                    Text("JSON").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 116)
                if !model.json {
                    Toggle("忽略首尾空白", isOn: $model.trim)
                }
                Toggle("忽略大小写", isOn: $model.ignoreCase)
                    .actionHint(model.json ? "仅忽略字符串值的大小写，键名保持精确匹配" : "忽略文本大小写")
                if model.json {
                    Button { model.formatJSON() } label: {
                        Label("格式化", systemImage: "text.alignleft")
                    }.actionHint("格式化两侧，按原文字段顺序对齐，保留数组顺序")
                        .disabled(model.left.isEmpty && model.right.isEmpty)
                    Button { showPaths.toggle() } label: {
                        Label("差异列表", systemImage: "list.bullet")
                    }
                    .disabled(model.busy || model.result?.jsonChanges.isEmpty != false)
                    .popover(isPresented: $showPaths) {
                        if let changes = model.result?.jsonChanges {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 4) {
                                    ForEach(changes.indices, id: \.self) { index in
                                        let change = changes[index]
                                        Button {
                                            showPaths = false
                                            model.locate(index)
                                        } label: {
                                            HStack {
                                                if change.left == nil { Text("新增").foregroundStyle(.green) }
                                                else if change.right == nil { Text("删除").foregroundStyle(.red) }
                                                else { Text("修改").foregroundStyle(Color.peggyAccent) }
                                                Text(change.path).font(.system(.body, design: .monospaced))
                                                    .lineLimit(2).truncationMode(.middle)
                                                Spacer()
                                            }.padding(6).contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                    }
                                }.padding(8)
                            }.frame(width: 350, height: min(300, CGFloat(changes.count) * 36 + 24))
                        }
                    }
                } else {
                    Toggle("仅显示差异", isOn: $model.onlyChanges)
                }
                Spacer(minLength: 0)
                Button {
                    let old = model.left
                    model.left = model.right
                    model.right = old
                } label: { Image(systemName: "arrow.left.arrow.right").frame(width: 28, height: 28) }
                    .buttonStyle(PeggyButtonStyle()).actionHint("交换原文和新版").accessibilityLabel("交换原文和新版")
                EditorAction(symbol: "eraser", title: "清空两侧", iconOnly: true) { clear = true }.disabled(model.left.isEmpty && model.right.isEmpty)
            }.editorToolbar()
            Divider()
            HStack(spacing: 0) {
                heading(true)
                Divider()
                heading(false)
            }.frame(height: 40).background(Color(nsColor: .textBackgroundColor))
            Divider()
            VSplitView {
                HStack(spacing: 0) {
                    editor(true)
                    Divider()
                    editor(false)
                }.frame(minHeight: 92)
                if !model.json && model.onlyChanges {
                    if let diff = model.result {
                        DiffRows(diff: diff, current: $model.current, notice: model.message)
                            .frame(minHeight: 86)
                    } else {
                        Text(model.busy ? "正在对比…" : model.message.isEmpty ? "在两侧输入内容后自动对比" : model.message)
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 86)
                    }
                }
            }
            if model.json || !model.onlyChanges {
                Divider()
                DiffFooter(model: model)
            }
        }.background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
        .alert("清空两边的文本？", isPresented: $clear) {
            Button("清空", role: .destructive) { model.left = ""; model.right = "" }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("两边已有内容，替换哪一侧？", isPresented: Binding(
            get: { model.pending != nil }, set: { if !$0 { model.pending = nil } }), titleVisibility: .visible) {
            if let text = model.pending {
                Button("替换原文") { model.receive(text, original: true) }
                Button("替换新版") { model.receive(text, original: false) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func heading(_ original: Bool) -> some View {
        let text = original ? model.left : model.right
        return HStack {
            Image(systemName: original ? "minus.circle.fill" : "plus.circle.fill")
                .foregroundStyle(original ? Color.red : Color.green)
            Text(original ? "原文" : "新版").bold()
            Text("\(text.count) 字符").font(.caption).foregroundStyle(.secondary)
            Spacer()
            EditorAction(symbol: "doc.on.clipboard", title: "粘贴") {
                guard let value = NSPasteboard.general.string(forType: .string), !value.isEmpty else {
                    model.notify("剪贴板没有可用文本")
                    return
                }
                model.receive(value, original: original)
            }
            EditorAction(symbol: "doc.on.doc", title: "复制") {
                let board = NSPasteboard.general
                board.clearContents()
                model.notify(board.setString(text, forType: .string) ? "已复制" : "复制失败")
            }.disabled(text.isEmpty)
        }.buttonStyle(.borderless).padding(.horizontal, 14).frame(maxWidth: .infinity)
    }

    private func editor(_ original: Bool) -> some View {
        LiveDiffEditor(model: model, original: original)
            .overlay(alignment: .topLeading) {
                if (original ? model.left : model.right).isEmpty {
                    Text(original ? "输入或粘贴原文" : "输入或粘贴新版")
                        .foregroundStyle(.secondary).padding(.leading, 57).padding(.top, 13).allowsHitTesting(false)
                }
            }
    }
}

private struct DiffFooter: View {
    @ObservedObject var model: DiffWindow
    private func jump(_ offset: Int) {
        guard let diff = model.result, !diff.groups.isEmpty else { return }
        model.locate((model.current + offset + diff.groups.count) % diff.groups.count)
    }
    var body: some View {
        HStack(spacing: 12) {
            if !model.message.isEmpty { Text(model.message) }
            if let diff = model.result {
                if diff.groups.isEmpty { Label("内容一致", systemImage: "checkmark.circle") }
                else {
                    DiffCounts(diff: diff)
                    if diff.jsonChanges.indices.contains(model.current) {
                        let path = diff.jsonChanges[model.current].path
                        Button(path) { model.locate(model.current) }
                            .font(.system(.caption, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            .actionHint("定位 " + path)
                    }
                    Spacer()
                    Text("第 \(model.current+1) / \(diff.groups.count) 处").monospacedDigit()
                    Button { jump(-1) } label: { Image(systemName: "chevron.up").frame(width: 26, height: 26) }
                        .keyboardShortcut("g", modifiers: [.command,.shift]).actionHint("上一处差异 ⇧⌘G")
                    Button { jump(1) } label: { Image(systemName: "chevron.down").frame(width: 26, height: 26) }
                        .keyboardShortcut("g").actionHint("下一处差异 ⌘G")
                }
            } else if model.message.isEmpty { Text(model.busy ? "正在对比…" : "输入或粘贴文本，自动对比") }
        }.buttonStyle(PeggyButtonStyle()).editorFooter()
    }
}

private struct DiffRows: View {
    let diff: TextDiff
    @Binding var current: Int
    let notice: String

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if diff.groups.isEmpty {
                            Label("没有符合条件的差异", systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary).padding(.top, 64)
                        }
                        ForEach(diff.differences) { row in
                            HStack(alignment: .top, spacing: 0) {
                                cell(row, true)
                                cell(row, false)
                            }.background {
                                HStack(spacing: 0) {
                                    Color.red.opacity(row.changed && row.left != nil ? 0.10 : 0)
                                    Color.green.opacity(row.changed && row.right != nil ? 0.10 : 0)
                                }
                            }.overlay { Color.secondary.opacity(0.2).frame(width: 1) }
                            .overlay(alignment: .leading) {
                                if diff.groups.indices.contains(current), row.id == diff.groups[current] {
                                    Color.peggyAccent.frame(width: 3)
                                    Rectangle().strokeBorder(Color.peggyAccent.opacity(0.48), lineWidth: 1).allowsHitTesting(false)
                                }
                            }.id(row.id)
                        }
                    }
                }.background(Color(nsColor: .textBackgroundColor))
                Divider()
                HStack(spacing: 12) {
                    if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.secondary) }
                    if diff.groups.isEmpty { Text("未发现差异") }
                    else {
                        DiffCounts(diff: diff)
                        Spacer()
                        Text("第 \(current+1) / \(diff.groups.count) 处").monospacedDigit()
                        Button { jump(-1, proxy) } label: { Image(systemName: "chevron.up").frame(width: 26, height: 26) }
                            .keyboardShortcut("g", modifiers: [.command,.shift]).actionHint("上一处差异 ⇧⌘G")
                        Button { jump(1, proxy) } label: { Image(systemName: "chevron.down").frame(width: 26, height: 26) }
                            .keyboardShortcut("g").actionHint("下一处差异 ⌘G")
                    }
                }.buttonStyle(PeggyButtonStyle()).editorFooter()
            }
        }
    }

    private func jump(_ offset: Int, _ proxy: ScrollViewProxy) {
        guard !diff.groups.isEmpty else { return }
        current = (current + offset + diff.groups.count) % diff.groups.count
        proxy.scrollTo(diff.groups[current], anchor: .top)
    }

    private func cell(_ row: TextDiff.Row, _ original: Bool) -> some View {
        let index = original ? row.left : row.right
        return HStack(alignment: .top, spacing: 6) {
            Text(index.map { String($0+1) } ?? "").foregroundStyle(.secondary)
                    .font(.system(size: 11, design: .monospaced)).frame(width: 42, alignment: .trailing)
            Text(row.changed && index != nil ? (original ? "−" : "+") : " ")
                .foregroundStyle(original ? Color.red : Color.green)
            if let index {
                Text(highlight(original ? diff.original[index] : diff.revised[index],
                               original ? row.removed : row.inserted, original ? .red : .green))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.system(size: 13, design: .monospaced)).padding(.vertical, 4).padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func highlight(_ text: String, _ offsets: Set<Int>, _ color: Color) -> AttributedString {
        guard !offsets.isEmpty else { return AttributedString(text) }
        var output = AttributedString()
        var run = ""
        var marked = false
        func flush() {
            var part = AttributedString(run)
            if marked { part.backgroundColor = color.opacity(0.30) }
            output += part
            run = ""
        }
        for (i,ch) in text.enumerated() {
            if offsets.contains(i) != marked { flush(); marked.toggle() }
            run.append(ch)
        }
        flush()
        return output
    }
}

private struct DiffCounts: View {
    let diff: TextDiff
    private func count(_ label: String, _ value: Int, _ color: Color) -> some View {
        Text("\(label) \(value)").font(.system(size: 12, weight: .medium)).monospacedDigit()
            .foregroundStyle(color).padding(.horizontal, 8).frame(height: 22)
            .background(color.opacity(0.09), in: Capsule())
    }

    var body: some View {
        count("新增", diff.added, .paired(0x16704C, 0x6DE0A4))
        count("删除", diff.deleted, .paired(0xB33236, 0xFF9196))
        count("修改", diff.modified, .peggyAccent)
    }
}
