import SwiftUI
import PeggyCore

struct JSONNodeEditor: View {
    let page: JSONPage
    @State var draft: JSONTree.Edit
    @State private var error = ""
    let dismiss: () -> Void
    @FocusState private var focus: Field?
    private enum Field { case key, value }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑节点").font(.headline)
            if draft.key != nil {
                TextField("字段名", text: Binding(get: { draft.key ?? "" }, set: { draft.key = $0 }))
                    .focused($focus, equals: .key)
            }
            if let kind = draft.kind {
                Picker("值类型", selection: Binding(get: { draft.kind ?? .string }, set: { newKind in
                    draft.kind = newKind
                    if newKind == .bool && draft.text != "true" { draft.text = "false" }
                    error = ""
                })) {
                    ForEach(JSONTree.Edit.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                switch kind {
                case .string, .number:
                    TextField(kind == .string ? "字符串，无需外层引号" : "数字", text: $draft.text, axis: .vertical)
                        .lineLimit(1...4).focused($focus, equals: .value)
                case .bool:
                    Picker("布尔值", selection: $draft.text) {
                        Text("true").tag("true")
                        Text("false").tag("false")
                    }.pickerStyle(.segmented).labelsHidden()
                case .null: Text("null").font(.body.monospaced()).foregroundStyle(.secondary)
                }
            }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    do {
                        try page.applyNode(draft)
                        dismiss()
                    } catch JSONTree.EditError.duplicateKey { self.error = "同一对象中已有该字段名" }
                    catch JSONTree.EditError.invalidScalar { self.error = "请输入有效的 JSON 数字" }
                    catch { self.error = "无法保存，请检查内容和文档大小" }
                }.keyboardShortcut(.defaultAction)
            }
        }.textFieldStyle(.roundedBorder).padding(16).frame(width: 324)
            .task {
                await Task.yield()
                if focus == nil { focus = draft.kind == .string || draft.kind == .number ? .value : .key }
            }
    }
}
