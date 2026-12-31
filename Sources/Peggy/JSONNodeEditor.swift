import SwiftUI
import PeggyCore

// Keep the draft with its map when the user switches tabs.
@MainActor
final class JSONNodeDraft: ObservableObject {
    @Published var value: JSONTree.Edit
    var id: Int { value.id }
    init(_ value: JSONTree.Edit) { self.value = value }
}

@MainActor
final class JSONNodePanel: TranslationWindow, NSWindowDelegate {
    private weak var session: JSONMapSession?
    let draft: JSONNodeDraft
    private var automatic = true

    init(parent: NSWindow, page: JSONPage, session: JSONMapSession, draft: JSONNodeDraft, anchor: CGRect) {
        self.session = session
        self.draft = draft
        super.init(contentRect: CGRect(x: 0, y: 0, width: 440, height: 300),
                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        title = "编辑节点"
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        animationBehavior = .none
        level = parent.level
        let host = NSHostingView(rootView: JSONNodeEditor(page: page, model: draft,
            fit: { [weak self] manual in self?.fit(requested: manual) },
            dismiss: { [weak self] in self?.close() }))
        host.sizingOptions = []
        // Keep SwiftUI's fitting-size updates from resetting the panel minimum.
        let wrapper = NSView(frame: CGRect(origin: .zero, size: contentRect(forFrameRect: frame).size))
        host.frame = wrapper.bounds
        host.autoresizingMask = [.width, .height]
        wrapper.addSubview(host)
        contentView = wrapper
        contentMinSize = CGSize(width: 380, height: draft.value.kind == nil ? 152 : 268)
        delegate = self
        let area = (parent.screen?.visibleFrame ?? parent.frame).insetBy(dx: 12, dy: 12)
        var box = fittedFrame(in: area)
        let right = anchor.maxX + 16, left = anchor.minX - 16 - box.width
        let x = right + box.width <= area.maxX ? right : left >= area.minX ? left : parent.frame.midX - box.width / 2
        box.origin = CGPoint(x: x, y: anchor.midY - box.height / 2)
        setFrame(clamped(box, in: area), display: false)
    }

    private func fittedFrame(in area: CGRect) -> CGRect {
        let text = draft.value.text
        let multiline = draft.value.kind == .string || draft.value.kind == .number
        let font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        let sample = multiline ? String(text.prefix(5000)) : ""
        let width = min(area.width, multiline && (sample.count > 100 || sample.contains("\n")) ? 660 : 440)
        let measured = (sample as NSString).boundingRect(
            with: CGSize(width: width - 76, height: 800), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font])
        let height = multiline ? min(max(300, area.height * 0.75), max(300, measured.height + 214)) : contentMinSize.height
        var box = frameRect(forContentRect: CGRect(x: 0, y: 0, width: width, height: height))
        box.size.height = min(area.height, box.height)
        return box
    }

    private func clamped(_ box: CGRect, in area: CGRect) -> CGRect {
        var result = box
        result.origin.x = max(area.minX, min(box.minX, area.maxX - box.width))
        result.origin.y = max(area.minY, min(box.minY, area.maxY - box.height))
        result.origin.x.round(.down)
        result.origin.y.round(.down)
        return result
    }

    func fit(requested: Bool) {
        if requested { automatic = true }
        guard automatic, let area = screen?.visibleFrame.insetBy(dx: 12, dy: 12) else { return }
        var box = fittedFrame(in: area)
        box.origin = CGPoint(x: frame.minX, y: frame.maxY - box.height)
        let target = clamped(box, in: area)
        if target != frame { setFrame(target, display: true) }
    }

    func windowWillStartLiveResize(_ notification: Notification) { automatic = false }
    func windowWillClose(_ notification: Notification) {
        parent?.removeChildWindow(self)
        if session?.editing === draft { session?.editing = nil }
    }
    func detach() {
        delegate = nil
        parent?.removeChildWindow(self)
        orderOut(nil)
        contentView = nil
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 13, event.modifierFlags.intersection([.command,.option,.shift,.control]) == .command {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct JSONNodeEditor: View {
    let page: JSONPage
    @ObservedObject var model: JSONNodeDraft
    let fit: (Bool) -> Void
    let dismiss: () -> Void
    @State private var error = ""
    @FocusState private var focus: Field?
    private enum Field { case key, value }

    private func save() {
        do {
            try page.applyNode(model.value)
            dismiss()
        } catch JSONTree.EditError.duplicateKey { self.error = "同一对象中已有该字段名" }
        catch JSONTree.EditError.invalidScalar { self.error = "请输入有效的 JSON 数字" }
        catch { self.error = "无法保存，请检查内容和文档大小" }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                if model.value.key != nil {
                    TextField("字段名", text: Binding(get: { model.value.key ?? "" }, set: { model.value.key = $0 }))
                        .textFieldStyle(.roundedBorder).focused($focus, equals: .key)
                }
                if let kind = model.value.kind {
                    Picker("值类型", selection: Binding(get: { model.value.kind ?? .string }, set: { newKind in
                        model.value.kind = newKind
                        if newKind == .bool && model.value.text != "true" { model.value.text = "false" }
                        error = ""
                        fit(false)
                    })) {
                        ForEach(JSONTree.Edit.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                    switch kind {
                    case .string, .number:
                        TextEditor(text: $model.value.text)
                            .font(.system(size: 14, design: .monospaced))
                            .autocorrectionDisabled().focused($focus, equals: .value)
                            .padding(8).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)))
                            .task(id: model.value.text) {
                                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                                fit(false)
                            }
                    case .bool:
                        Picker("布尔值", selection: $model.value.text) {
                            Text("true").tag("true")
                            Text("false").tag("false")
                        }.pickerStyle(.segmented).labelsHidden()
                    case .null: Text("null").font(.body.monospaced()).foregroundStyle(.secondary)
                    }
                }
                if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack {
                EditorAction(symbol: "arrow.up.left.and.arrow.down.right", title: "适应内容") { fit(true) }
                Spacer()
                if model.value.kind == .string {
                    Text("\(model.value.text.count) 字").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Button("取消", action: dismiss).keyboardShortcut(.cancelAction)
                EditorAction(symbol: "checkmark", title: "保存", primary: true, action: save)
                    .keyboardShortcut(.return, modifiers: .command)
            }.editorToolbar()
        }.background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
            .task {
                await Task.yield()
                focus = model.value.kind == .string || model.value.kind == .number ? .value : .key
            }
    }
}
