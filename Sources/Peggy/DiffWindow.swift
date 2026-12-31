import SwiftUI
import PeggyCore

@MainActor
final class DiffWindow: NSObject, ObservableObject, NSWindowDelegate {
    @Published var left = ""
    @Published var right = ""
    @Published var trim = false { didSet { refresh() } }
    @Published var json = false { didSet { refresh() } }
    @Published var ignoreCase = false { didSet { refresh() } }
    @Published var onlyChanges = false

    private func refresh() {
        if busy || result != nil { compare() }
    }
    @Published var result: TextDiff?
    @Published var message = "" {
        didSet {
            dismissal?.cancel()
            guard !message.isEmpty else { return }
            dismissal = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { self?.message = "" }
            }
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
        }
        panel?.recallPeggyWindow()
        guard let text, !text.isEmpty else { return }
        if left.isEmpty || right.isEmpty {
            receive(text, original: left.isEmpty)
        } else { pending = text }
    }

    func receive(_ text: String, original: Bool) {
        edit()
        if original { left = text } else { right = text }
        if !left.isEmpty && !right.isEmpty { compare() }
    }

    func edit() {
        job?.cancel()
        job = nil
        result = nil
        message = ""
        busy = false
        current = 0
    }

    func compare() {
        edit()
        busy = true
        let a = left, b = right, trim = trim, json = json, ignoreCase = ignoreCase
        job = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { try TextDiff(a, b, trim: trim, ignoreCase: ignoreCase, json: json) }
            let output = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
            guard let self, !Task.isCancelled else { return }
            self.busy = false
            switch output {
            case .success(let diff): self.result = diff
            case .failure(TextDiff.Failure.duplicateKey(let original)):
                self.message = (original ? "原文" : "新版") + "含有重复字段名，请先消除重复或切换到文本对比"
            case .failure(TextDiff.Failure.invalidJSON(let original)):
                self.message = (original ? "原文" : "新版") + "不是有效的 JSON，请检查后重试"
            case .failure: self.message = "文本或差异范围过大，请分段对比"
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        pending = nil
        edit()
        panel?.contentView = nil
        panel = nil
    }
}

private struct DiffView: View {
    @ObservedObject var model: DiffWindow
    @State private var clear = false
    @FocusState private var focus: Bool?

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
                Toggle("仅显示差异", isOn: $model.onlyChanges)
                Spacer(minLength: 0)
                Button {
                    let compare = model.result != nil
                    model.edit()
                    let old = model.left
                    model.left = model.right
                    model.right = old
                    if compare { model.compare() }
                } label: { Image(systemName: "arrow.left.arrow.right").frame(width: 28, height: 28) }
                    .buttonStyle(PeggyButtonStyle()).actionHint("交换原文和新版").accessibilityLabel("交换原文和新版")
                EditorAction(symbol: "eraser", title: "清空两侧", iconOnly: true) { clear = true }.disabled(model.left.isEmpty && model.right.isEmpty)
                if model.busy { ProgressView().controlSize(.small) }
                if model.result != nil || model.busy {
                    EditorAction(symbol: "pencil", title: "返回编辑", primary: true) { model.edit() }.keyboardShortcut(.escape, modifiers: [])
                } else {
                    EditorAction(symbol: "rectangle.split.2x1", title: "开始对比", primary: true) { model.compare() }.keyboardShortcut(.return, modifiers: .command)
                        .disabled(model.left.isEmpty && model.right.isEmpty)
                }
            }.editorToolbar()
            Divider()
            HStack(spacing: 0) {
                heading(true)
                Divider()
                heading(false)
            }.frame(height: 40).background(Color(nsColor: .textBackgroundColor))
            Divider()
            if let diff = model.result {
                DiffRows(diff: diff, current: $model.current, notice: model.message, filtered: model.onlyChanges, json: model.json)
            } else {
                HStack(spacing: 0) {
                    editor(true)
                    Divider()
                    editor(false)
                }.disabled(model.busy)
                Divider()
                Text(model.message.isEmpty ? (model.json ? "⌘↩ 对比字段路径   ·   忽略对象键顺序，数组按下标比较" : "⌘↩ 开始对比    ·    ⌘G 下一处差异") : model.message)
                    .editorFooter()
            }
        }.background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
        .alert("清空两边的文本？", isPresented: $clear) {
            Button("清空", role: .destructive) { model.edit(); model.left = ""; model.right = "" }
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
                    model.message = "剪贴板没有可用文本"
                    return
                }
                model.receive(value, original: original)
            }.disabled(model.busy)
            EditorAction(symbol: "doc.on.doc", title: "复制") {
                let board = NSPasteboard.general
                board.clearContents()
                model.message = board.setString(text, forType: .string) ? "已复制" : "复制失败"
            }.disabled(text.isEmpty)
        }.buttonStyle(.borderless).padding(.horizontal, 14).frame(maxWidth: .infinity)
    }

    private func editor(_ original: Bool) -> some View {
        TextEditor(text: original ? $model.left : $model.right)
            .font(.system(size: 14, design: .monospaced))
            .autocorrectionDisabled().focused($focus, equals: original)
            .padding(10).background(Color(nsColor: .textBackgroundColor))
            .overlay(alignment: .topLeading) {
                if (original ? model.left : model.right).isEmpty {
                    Text(original ? "输入或粘贴原文" : "输入或粘贴新版")
                        .foregroundStyle(.secondary).padding(15).allowsHitTesting(false)
                }
            }
            .onAppear { focus = model.left.isEmpty }
    }
}

private struct DiffRows: View {
    let diff: TextDiff
    @Binding var current: Int
    let notice: String
    let filtered, json: Bool

    private func count(_ label: String, _ value: Int, _ color: Color) -> some View {
        Text("\(label) \(value)").font(.system(size: 12, weight: .medium)).monospacedDigit()
            .foregroundStyle(color).padding(.horizontal, 8).frame(height: 22)
            .background(color.opacity(0.09), in: Capsule())
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if filtered && diff.groups.isEmpty {
                            Label("没有符合条件的差异", systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary).padding(.top, 64)
                        }
                        ForEach(filtered ? diff.differences : diff.rows) { row in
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
                        count("新增", diff.added, .paired(0x16704C, 0x6DE0A4))
                        count("删除", diff.deleted, .paired(0xB33236, 0xFF9196))
                        count("修改", diff.modified, .peggyAccent)
                        Spacer()
                        Text("第 \(current+1) / \(diff.groups.count) 处").monospacedDigit()
                        Button { jump(-1, proxy) } label: { Image(systemName: "chevron.up").frame(width: 26, height: 26) }
                            .keyboardShortcut("g", modifiers: [.command,.shift]).actionHint("上一处差异 ⇧⌘G")
                        Button { jump(1, proxy) } label: { Image(systemName: "chevron.down").frame(width: 26, height: 26) }
                            .keyboardShortcut("g").actionHint("下一处差异 ⌘G")
                    }
                }.buttonStyle(PeggyButtonStyle()).editorFooter()
            }.onAppear { if !filtered && (diff.groups.first ?? 0) > 4 { jump(0, proxy) } }
                .onChange(of: filtered) { jump(0, proxy) }
        }
    }

    private func jump(_ offset: Int, _ proxy: ScrollViewProxy) {
        guard !diff.groups.isEmpty else { return }
        current = (current + offset + diff.groups.count) % diff.groups.count
        proxy.scrollTo(filtered ? diff.groups[current] : max(0, diff.groups[current] - 2), anchor: .top)
    }

    private func cell(_ row: TextDiff.Row, _ original: Bool) -> some View {
        let index = original ? row.left : row.right
        return HStack(alignment: .top, spacing: 6) {
            if !json {
                Text(index.map { String($0+1) } ?? "").foregroundStyle(.secondary)
                    .font(.system(size: 11, design: .monospaced)).frame(width: 42, alignment: .trailing)
            } else { Color.clear.frame(width: 6, height: 1) }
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
