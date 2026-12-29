import SwiftUI
import PeggyCore
import UniformTypeIdentifiers

@MainActor
final class JSONWindow: NSObject, ObservableObject, NSWindowDelegate, NSTextViewDelegate {
    @Published private(set) var source = ""
    @Published private(set) var output: String?
    @Published var operation: JSONOperation = .format { didSet { refresh() } }
    @Published var indent = 2 { didSet { refresh() } }
    @Published var quotes = true { didSet { refresh() } }
    @Published var failure = ""
    @Published var notice = ""
    @Published var dark = true
    @Published var picture: CGImage?
    private(set) var panel: NSPanel?
    weak var editor: NSTextView?
    private var task: Task<Void, Never>?
    private var previous: String?

    func open(_ input: String? = nil) {
        if panel == nil {
            let win = TranslationWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 560),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            win.title = "JSON 工具"
            win.peggyLabel = win.title
            win.isReleasedWhenClosed = false
            win.isRestorable = false
            win.hidesOnDeactivate = false
            win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: JSONToolView(model: self))
            host.sizingOptions = []
            win.contentView = host
            win.contentMinSize = NSSize(width: 720, height: 360)
            win.prepareTool(.json)
            win.delegate = self
            panel = win
            refresh()
        }
        panel?.recallPeggyWindow()
        if let input {
            picture = nil
            operation = .format
            replace(input)
        }
        if let editor { panel?.makeFirstResponder(editor) }
    }

    func windowWillClose(_ notification: Notification) {
        task?.cancel()
        picture = nil
        previous = nil
        panel?.contentView = nil
        panel = nil
        output = nil
    }

    func textDidChange(_ notification: Notification) {
        guard let editor, !editor.hasMarkedText() else { return }
        source = editor.string
        refresh()
    }

    func replace(_ text: String) {
        if source != text { previous = source.isEmpty ? nil : source }
        source = text
        editor?.undoManager?.removeAllActions()
        refresh()
    }

    var canRestore: Bool { previous != nil }
    func restore() {
        guard let previous else { return }
        replace(previous)
        self.previous = nil
    }

    private func refresh() {
        task?.cancel()
        output = nil
        failure = ""
        notice = ""
        guard !source.isEmpty else { return }
        let input = source, op = operation, indent = indent, quotes = quotes
        task = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(120))
                let work = Task.detached(priority: .userInitiated) { try op.apply(input, indent: indent, quotes: quotes) }
                let value = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                self?.output = value
            } catch {
                guard !Task.isCancelled else { return }
                switch error {
                case JSONToolError.notEscaped: self?.failure = "无法反转义，请检查引号和反斜杠"
                case JSONToolError.tooLarge: self?.failure = "内容过大，请分段处理"
                case JSONToolError.trailingComma: self?.failure = "请删除末尾多余的逗号"
                case JSONToolError.invalid(let offset):
                    let position = offset.map { "（位置 \($0) 附近）" } ?? ""
                    self?.failure = "JSON 格式有误" + position + "，请检查引号、逗号和括号"
                default: self?.failure = "处理失败"
                }
            }
        }
    }

    func render() {
        guard let output else { return }
        picture = JSONCode.image(output, dark: dark)
        notice = picture == nil ? "图片过大，请缩短内容后重试" : ""
    }

    func copy(image: Bool, to board: NSPasteboard = .general) {
        let ok: Bool
        if image, let picture {
            ok = Screenshot.copy(picture, to: board)
        } else if !image, let output {
            board.clearContents()
            ok = board.setString(output, forType: .string)
        } else { return }
        notice = ok ? (image ? "图片已复制" : "结果已复制") : "复制失败"
        if ok { picture = nil }
    }

    func save() {
        guard let picture else { return }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.png]
        dialog.nameFieldStringValue = "JSON.png"
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do {
            guard let png = picture.shotPNG else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: url, options: .atomic)
            self.picture = nil
            notice = "已保存 PNG"
        } catch { notice = "保存失败，请检查目录权限" }
    }
}

private struct JSONToolView: View {
    @ObservedObject var model: JSONWindow
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("操作", selection: $model.operation) {
                    ForEach(JSONOperation.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 300)
                if model.operation == .format {
                    Picker("缩进", selection: $model.indent) {
                        Text("2 空格").tag(2)
                        Text("4 空格").tag(4)
                    }.fixedSize()
                } else if model.operation == .escape {
                    Toggle("保留外层引号", isOn: $model.quotes)
                }
                Spacer()
                Button { model.render() } label: { Label("生成图片", systemImage: "photo") }
                    .disabled(model.output?.isEmpty != false).actionHint("预览并复制或保存 PNG")
                Button("复制结果") { model.copy(image: false) }
                    .buttonStyle(.borderedProminent).disabled(model.output == nil)
            }.padding(14)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Label("输入", systemImage: "square.and.pencil").fontWeight(.semibold)
                        Spacer()
                        if model.canRestore { Button("恢复上次") { model.restore() } }
                        Button("粘贴") {
                            if let value = NSPasteboard.general.string(forType: .string) { model.replace(value) }
                            else { model.notice = "剪贴板没有文本" }
                        }
                        Button("清空") { model.replace("") }.disabled(model.source.isEmpty)
                    }.buttonStyle(.borderless).padding(.horizontal, 14).frame(height: 40)
                    Divider()
                    JSONEditor(model: model, input: true)
                        .overlay(alignment: .topLeading) {
                            if model.source.isEmpty {
                                Text("粘贴或输入内容，右侧会自动更新").foregroundStyle(.secondary)
                                    .padding(16).allowsHitTesting(false)
                            }
                        }
                }.frame(minWidth: 0, maxWidth: .infinity)
                Divider()
                VStack(spacing: 0) {
                    HStack {
                        Label("结果", systemImage: "curlybraces").fontWeight(.semibold)
                        Spacer()
                        Button("用作输入") {
                            if let value = model.output {
                                model.replace(value)
                                model.operation = .format
                            }
                        }.buttonStyle(.borderless).disabled(model.output == nil)
                        .actionHint("将结果移到左侧并格式化")
                    }.padding(.horizontal, 14).frame(height: 40)
                    Divider()
                    JSONEditor(model: model, input: false)
                }.frame(minWidth: 0, maxWidth: .infinity)
            }
            Divider()
            HStack {
                if !model.failure.isEmpty {
                    Label(model.failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if !model.notice.isEmpty { Text(model.notice) }
                else if let value = model.output { Text("输入 \(model.source.utf8.count) B   →   输出 \(value.utf8.count) B") }
                else if !model.source.isEmpty { Text("处理中…") }
                Spacer()
                Text("仅在本机处理 · 退出后清空")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 34)
        }.background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
        .sheet(isPresented: Binding(get: { model.picture != nil }, set: { if !$0 { model.picture = nil } })) {
            if let image = model.picture {
                VStack(spacing: 14) {
                    HStack {
                        Text("图片预览").font(.headline)
                        Text("\(image.width) × \(image.height) px").foregroundStyle(.secondary)
                        Spacer()
                        Picker("主题", selection: $model.dark) {
                            Text("浅色").tag(false)
                            Text("深色").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 120)
                            .onChange(of: model.dark) { model.render() }
                    }
                    ScrollView {
                        Image(decorative: image, scale: 2).resizable().scaledToFit()
                    }.frame(height: min(380, CGFloat(image.height) / 2))
                    HStack {
                        Button("取消") { model.picture = nil }.keyboardShortcut(.cancelAction)
                        Text(model.notice).foregroundStyle(.secondary)
                        Spacer()
                        Button("保存 PNG…") { model.save() }
                        Button("复制图片") { model.copy(image: true) }.buttonStyle(.borderedProminent)
                    }
                }.padding(18).frame(width: 610)
            }
        }
    }
}
