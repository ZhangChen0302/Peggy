import SwiftUI
import PeggyCore

struct TodoView: View {
    @ObservedObject var store: TodoStore
    let size: TileSize
    var quick = false
    var preview = false
    var focus: (Bool) -> Void = { _ in }
    var expand: () -> Void = {}
    var close: () -> Void = {}

    @State private var draft: TodoItem?
    @State private var editingID: UUID?
    @State private var dateLocked = false
    @State private var datePicker = false
    @State private var date = Date()
    @State private var remind = false
    @State private var completed = false
    @State private var justCompleted = Set<UUID>()
    @State private var dropActive = false
    @State private var lines: [String] = []
    @State private var focusToken = UUID()
    private var accent: Color { .peggyAccent }
    private let ink = Color.peggyInk
    private var compact: Bool { !quick && !preview && (size.columns == 1 || size.rows == 1) }
    private var narrow: Bool { !quick && !preview && size.columns == 2 }
    private var count: Int { store.items.lazy.filter { !$0.completed }.count }

    var body: some View {
        Group {
            if compact {
                Button(action: expand) {
                    let stack = size.columns > 1 ? AnyLayout(HStackLayout(spacing: 9)) : AnyLayout(VStackLayout(spacing: 3))
                    stack {
                        HStack(spacing: 4) {
                            Image(systemName: "checklist").font(.system(size: 16, weight: .semibold))
                            Text("\(count)").font(.system(size: 22, weight: .bold, design: .rounded))
                                .minimumScaleFactor(0.55).lineLimit(1)
                        }.foregroundStyle(Peg.todo.symbolTint)
                        Text("待办").font(.system(size: 12, weight: .medium))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }.actionHint("打开待办 · \(count) 项未完成")
            } else if preview {
                Button(action: expand) {
                    VStack(alignment: .leading, spacing: 8) {
                        title
                        ForEach(Array(store.items.lazy.filter { !$0.completed }.prefix(5))) { item in
                            HStack {
                                Image(systemName: "circle").foregroundStyle(ink.opacity(0.4))
                                Text(item.text).lineLimit(1)
                            }
                        }
                        if count == 0 { empty }
                        Spacer(minLength: 0)
                        Text("点击展开编辑").font(.caption).foregroundStyle(accent)
                    }.padding(15).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .contentShape(Rectangle())
                }
            } else {
                list
                    .dropDestination(for: String.self) { text, _ in
                        guard editingID == nil, draft?.text.isEmpty ?? true else { return false }
                        let parts = text.flatMap { $0.components(separatedBy: .newlines) }
                            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        guard !parts.isEmpty else { return false }
                        begin()
                        lines = parts
                        change(parts.joined(separator: " "))
                        return true
                    } isTargeted: { dropActive = $0 }
            }
        }
        .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(ink)
        .background(Color.paper.opacity(0.96), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(dropActive ? accent : Color.rim.opacity(0.85)))
        .onAppear { if quick && draft == nil { begin() } }
        .onDisappear {
            if draft != nil { focus(false) }
            justCompleted.removeAll()
        }
    }

    private var title: some View {
        HStack(spacing: 5) {
            Image(systemName: "checklist").foregroundStyle(Peg.todo.symbolTint)
            Text(completed ? "已完成" : "待办").font(.system(size: 14, weight: .semibold))
            if !completed {
                Text("\(count)").font(.system(size: 11, weight: .bold, design: .rounded))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .foregroundStyle(accent).background(accent.opacity(0.11), in: Capsule())
            }
            Spacer(minLength: 0)
        }
    }

    private var empty: some View {
        Text(completed ? "暂无已完成事项" : "没有未完成事项")
            .font(.system(size: 12)).foregroundStyle(ink.opacity(0.55))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        let items = store.items.filter {
            completed ? $0.completed : !$0.completed || justCompleted.contains($0.id)
        }
        return VStack(spacing: quick ? 9 : 5) {
            HStack(spacing: 3) {
                if quick {
                    HStack(spacing: 3) {
                        title
                        Text("本地清单").font(.caption).foregroundStyle(.secondary)
                    }.frame(height: 22).overlay(PanelDragArea())
                } else { title }
                Button {
                    justCompleted.removeAll()
                    completed.toggle()
                } label: {
                    Image(systemName: completed ? "arrow.backward" : "checkmark.circle")
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }.actionHint(completed ? "返回待办" : "查看已完成").disabled(editingID != nil)
                if quick {
                    Button(action: close) { Image(systemName: "xmark").frame(width: 22, height: 22) }.actionHint("关闭快速待办 · ⌘W")
                } else {
                    Button(action: expand) { Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 22, height: 22) }
                        .actionHint("展开待办").disabled(draft != nil)
                }
            }
            if quick && editingID == nil { editor }
            if items.isEmpty {
                empty
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(items) { item in
                                if item.id == editingID {
                                    editor
                                } else {
                                    row(item)
                                }
                            }
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                    .onChange(of: editingID) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .center) }
                    }
                }
            }
            if let notice = store.notice {
                Text(notice).font(.caption).foregroundStyle(accent).lineLimit(2)
            }
            if !quick && editingID == nil {
                if draft != nil {
                    editor
                } else {
                    Button { begin() } label: {
                        Label("添加待办", systemImage: "plus.circle.fill")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(accent)
                            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                }
            } else if quick {
                Text("回车保存   ⇧ 回车继续   Esc 取消").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, quick ? 16 : 10).padding(.vertical, quick ? 15 : 8)
    }

    private func row(_ item: TodoItem) -> some View {
        HStack(spacing: 4) {
            Button {
                if !item.completed { justCompleted.insert(item.id) }
                else { justCompleted.remove(item.id) }
                store.toggle(item.id)
            } label: {
                Image(systemName: item.completed ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.completed ? accent : ink.opacity(0.45))
                    .font(.system(size: 15)).frame(width: 21, height: 26).contentShape(Rectangle())
            }.actionHint(item.completed ? "恢复" : "完成")
            Button { begin(item) } label: {
                HStack(spacing: 5) {
                    Text(item.text).strikethrough(item.completed).lineLimit(1)
                        .foregroundStyle(ink.opacity(item.completed ? 0.5 : 1))
                    Spacer(minLength: 0)
                    if let due = item.due {
                        Group {
                            if narrow { Image(systemName: item.remind ? "bell" : "calendar") }
                            else { Text(format(due, timed: item.remind)).lineLimit(1).fixedSize() }
                        }.font(.caption).foregroundStyle(!item.completed && overdue(item, due) ? .red : accent)
                    }
                }.frame(minHeight: 26).contentShape(Rectangle())
            }.actionHint(item.text).disabled(draft?.text.isEmpty == false)
        }
        .contextMenu {
            Button("编辑") { begin(item) }.disabled(draft?.text.isEmpty == false)
            Button("删除", role: .destructive) { store.remove(item.id) }
        }
    }

    private func overdue(_ item: TodoItem, _ due: Date) -> Bool {
        item.remind ? due < Date() : due < Calendar.current.startOfDay(for: Date())
    }

    private func format(_ value: Date, timed: Bool) -> String {
        let day = Calendar.current.isDateInToday(value) ? "今天" : value.formatted(.dateTime.month(.defaultDigits).day())
        return timed ? day + " " + value.formatted(date: .omitted, time: .shortened) : day
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                TodoTextField(text: draft?.text ?? "", token: focusToken, change: change, submit: save, cancel: cancel)
                    .frame(height: 24)
                Button { save(false) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 17)).foregroundStyle(accent)
                }.actionHint("保存")
                if !quick || editingID != nil {
                    Button(action: finish) { Image(systemName: "xmark").font(.system(size: 11)).frame(width: 17, height: 19) }
                        .actionHint("取消编辑")
                }
            }.padding(.horizontal, 5).padding(.vertical, 2)
                .background(Color.tile, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(accent.opacity(0.45)))
            HStack(spacing: 5) {
                Button {
                    date = draft?.due ?? Date().addingTimeInterval(3600)
                    remind = draft?.remind ?? false
                    datePicker = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: draft?.remind == true ? "bell.fill" : "calendar")
                        if let due = draft?.due { Text(format(due, timed: draft?.remind == true)).lineLimit(1) }
                        else if !narrow || lines.count < 2 { Text("截止日期") }
                    }
                }.actionHint("设置截止日期和提醒").popover(isPresented: $datePicker) {
                    VStack(alignment: .leading, spacing: 12) {
                        DatePicker("截止日期", selection: $date, displayedComponents: .date)
                        Toggle("定时提醒", isOn: $remind)
                        if remind { DatePicker("提醒时间", selection: $date, displayedComponents: .hourAndMinute) }
                        Button("确定") {
                            draft?.due = date
                            draft?.remind = remind
                            dateLocked = true
                            datePicker = false
                            focusToken = UUID()
                        }.buttonStyle(.borderedProminent).tint(accent)
                    }.padding(16).frame(width: 252)
                }
                if draft?.due != nil {
                    Button { draft?.due = nil; draft?.remind = false; dateLocked = true } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.actionHint("移除日期，保留原文")
                }
                Spacer(minLength: 0)
                if lines.count > 1 {
                    Button("拆为 \(lines.count) 项") {
                        guard store.appendLines(lines) else { return }
                        if quick { close() } else { begin() }
                    }.fixedSize()
                }
                if let id = editingID {
                    Button { store.remove(id); finish() } label: { Image(systemName: "trash") }.actionHint("删除待办")
                }
            }.font(.system(size: 11)).foregroundStyle(accent).frame(height: 17)
        }
    }

    private func begin(_ item: TodoItem? = nil) {
        if item == nil { completed = false }
        editingID = item?.id
        draft = item ?? TodoItem(text: "")
        dateLocked = item?.due != nil
        lines = []
        focus(true)
        focusToken = UUID()
    }

    private func change(_ text: String) {
        draft?.text = text
        if lines.count > 1 && text != lines.joined(separator: " ") { lines = [] }
        guard !dateLocked else { return }
        let time = TodoTime.detect(text)
        draft?.due = time?.date
        draft?.remind = time?.remind ?? false
    }

    private func save(_ more: Bool) {
        guard var item = draft else { return }
        item.text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item.text.isEmpty else { return }
        store.save(item)
        guard store.items.contains(item) else { return }
        if quick && !more { close() }
        else if editingID == nil || quick { begin() }
        else { finish() }
    }

    private func cancel() {
        if quick { close() } else { finish() }
    }

    private func finish() {
        draft = nil
        editingID = nil
        datePicker = false
        focus(false)
        if quick { begin() }
    }
}

// Let AppKit resolve input-method candidates before interpreting Return or Escape.
private struct TodoTextField: NSViewRepresentable {
    let text: String
    let token: UUID
    let change: (String) -> Void
    let submit: (Bool) -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.placeholderString = "输入待办"
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let editor = field.currentEditor() as? NSTextView
        context.coordinator.owner = self
        if editor?.hasMarkedText() != true && field.stringValue != text { field.stringValue = text }
        if context.coordinator.token != token {
            context.coordinator.token = token
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window else { return }
                window.makeFirstResponder(field)
            }
        }
    }

    class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: TodoTextField
        var token: UUID?
        init(_ owner: TodoTextField) { self.owner = owner }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            owner.change(field.stringValue)
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if command == #selector(NSResponder.insertNewline(_:)) ||
                command == #selector(NSResponder.insertLineBreak(_:)) ||
                command == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                if owner.text != textView.string { owner.change(textView.string) }
                owner.submit(NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
                return true
            }
            if command == #selector(NSResponder.cancelOperation(_:)) {
                owner.cancel()
                return true
            }
            return false
        }
    }
}
