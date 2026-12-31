import SwiftUI
import PeggyCore

// Route find-next before the native text field consumes ⌘G.
private final class JSONPanel: TranslationWindow {
    weak var owner: JSONWindow?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if attachedSheet == nil, event.charactersIgnoringModifiers?.lowercased() == "g",
           flags == .command || flags == [.command, .shift],
           let map = owner?.current.map, map.editing == nil, !map.hits.isEmpty {
            map.navigate(flags.contains(.shift) ? -1 : 1)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class JSONWindow: NSObject, ObservableObject, NSWindowDelegate {
    @Published var pages = [JSONPage("JSON 1")]
    @Published var index = 0
    @Published var closing: JSONPage?
    private var serial = 1
    var current: JSONPage { pages[index] }
    private(set) var panel: NSPanel?

    func loadTabs(_ tabs: [EditingSession.Tab], selected: Int) {
        pages = tabs.map { tab in
            let page = JSONPage(tab.title)
            page.editor.string = tab.text
            page.refresh()
            return page
        }
        serial = max(tabs.count, tabs.compactMap { Int($0.title.dropFirst(5)) }.max() ?? 1)
        index = selected
    }

    func add() {
        serial += 1
        pages.append(JSONPage("JSON \(serial)"))
        index = pages.count - 1
    }

    func close(_ page: JSONPage) {
        guard let i = pages.firstIndex(where: { $0 === page }) else { return }
        page.stop()
        if pages.count == 1 { add() }
        if index > i || index == pages.count - 1 { index -= 1 }
        pages.remove(at: i)
    }

    func open(_ input: String? = nil) {
        if let input, !input.isEmpty {
            if !current.source.isEmpty || current.map != nil { add() }
            current.query = ""
            current.treeMode = false
            current.replace(input)
            current.refresh(.format)
        }
        if panel == nil {
            let win = JSONPanel(contentRect: NSRect(x: 0, y: 0, width: 940, height: 560),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            win.owner = self
            win.title = "JSON 工具"
            win.peggyLabel = win.title
            win.isReleasedWhenClosed = false
            win.isRestorable = false
            win.hidesOnDeactivate = false
            win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: JSONToolView(model: self))
            host.sizingOptions = []
            win.contentView = host
            win.contentMinSize = NSSize(width: 760, height: 360)
            win.prepareTool(.json)
            win.delegate = self
            panel = win
        }
        panel?.recallPeggyWindow()
    }

    func windowWillClose(_ notification: Notification) {
        for page in pages { page.leaveMap() }
        panel?.contentView = nil
        panel = nil
    }
}

private struct JSONToolView: View {
    @ObservedObject var model: JSONWindow
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.pages) { page in
                                HStack(spacing: 8) {
                                    Button {
                                        if let i = model.pages.firstIndex(where: { $0 === page }) { model.index = i }
                                    } label: {
                                        Label(page.title, systemImage: "curlybraces")
                                            .frame(minWidth: 76).contentShape(Rectangle())
                                    }
                                    Button {
                                        if page.source.isEmpty { model.close(page) } else { model.closing = page }
                                    } label: { Image(systemName: "xmark").font(.caption).frame(width: 19, height: 20).contentShape(Rectangle()) }.actionHint("关闭标签")
                                }.buttonStyle(.plain).padding(.horizontal, 8).frame(height: 30)
                                    .background(model.current === page ? Color.peggyAccent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 7))
                                    .foregroundStyle(model.current === page ? Color.peggyAccent : .secondary)
                                    .id(page.id)
                            }
                        }
                    }.onChange(of: model.current.id, initial: true) { proxy.scrollTo(model.current.id) }
                }
                EditorAction(symbol: "plus", title: "新建标签 ⌘T", iconOnly: true) { model.add() }
                    .keyboardShortcut("t")
                Divider().frame(height: 18).padding(.horizontal, 6)
                JSONModePicker(page: model.current)
            }.padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            JSONDocumentView(model: model.current).id(model.current.id)
        }.background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
        .alert("关闭标签并丢弃内容？", isPresented: Binding(get: { model.closing != nil },
            set: { if !$0 { model.closing = nil } }), presenting: model.closing) { page in
            Button("关闭", role: .destructive) { model.close(page) }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct JSONModePicker: View {
    @ObservedObject var page: JSONPage
    enum Mode { case code, tree, map }
    var body: some View {
        Picker("视图", selection: Binding<Mode>(
            get: { page.map != nil ? .map : page.treeMode ? .tree : .code },
            set: { mode in
                if let session = page.map, session.editing != nil {
                    session.editorPanel?.makeKeyAndOrderFront(nil)
                    return
                }
                if mode == .map { page.render() }
                else {
                    page.leaveMap()
                    page.treeMode = mode == .tree
                }
            })) {
            Text("代码").tag(Mode.code)
            Text("树形").tag(Mode.tree)
            Text("脑图").tag(Mode.map).disabled(page.tree == nil)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 184)
    }
}

private struct JSONDocumentView: View {
    @ObservedObject var model: JSONPage
    @FocusState private var searching: Bool
    @State private var showSearch = false
    var body: some View {
        if let session = model.map {
            JSONMapPanel(page: model, session: session).id(ObjectIdentifier(session))
        } else {
            document
        }
    }

    private var document: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                EditorAction(symbol: "text.alignleft", title: "格式化") { model.refresh(.format) }
                    .disabled(model.source.isEmpty)
                EditorAction(symbol: "arrow.right.and.line.vertical.and.arrow.left", title: "压缩") { model.refresh(.compact) }
                    .disabled(model.source.isEmpty)
                Menu {
                    Button("转义") { model.refresh(.escape) }.disabled(model.source.isEmpty)
                    Button("反转义") { model.refresh(.unescape) }.disabled(model.source.isEmpty)
                    Divider()
                    Picker("缩进", selection: $model.indent) {
                        Text("2 空格").tag(2)
                        Text("4 空格").tag(4)
                    }
                    Toggle("转义保留外层引号", isOn: $model.quotes)
                } label: { Label("更多", systemImage: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize().actionHint("转义、反转义和缩进选项")
                Spacer()
                Button {
                    if searching && !model.treeMode { showSearch = false; searching = false; model.query = "" }
                    else { showSearch = true; searching = true }
                } label: { Image(systemName: "magnifyingglass").frame(width: 28, height: 28) }
                    .buttonStyle(PeggyButtonStyle(selected: showSearch || model.treeMode))
                    .keyboardShortcut("f").actionHint("查找字段或 JSONPath ⌘F")
                EditorAction(symbol: "doc.on.clipboard", title: "粘贴并格式化，可撤销", iconOnly: true) {
                    if let s = NSPasteboard.general.string(forType: .string) {
                        model.query = ""
                        model.treeMode = false
                        model.replace(s)
                        model.refresh(.format)
                    } else { model.notice = "剪贴板没有文本" }
                }
                EditorAction(symbol: "eraser", title: "清空全文，可撤销", iconOnly: true) {
                    model.replace(""); model.query = ""; model.treeMode = false
                }.disabled(model.source.isEmpty)
                Divider().frame(height: 18).padding(.horizontal, 5)
                EditorAction(symbol: "doc.on.doc", title: "复制全文", primary: true) { model.copy(model.source) }
                    .disabled(model.source.isEmpty)
            }.editorToolbar()
            Divider()
            if showSearch || model.treeMode {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索字段、值或 JSONPath，例如 $.items[:5]", text: $model.query)
                        .textFieldStyle(.plain).focused($searching)
                        .onAppear { if showSearch { searching = true } }
                        .onChange(of: model.query) { if model.filtering { model.treeMode = true } }
                        .onSubmit { model.treeMode = true }
                        .onExitCommand { model.query = ""; searching = false; showSearch = false }
                    if model.filtering {
                        Text("\(model.matches.count) 项").foregroundStyle(.secondary)
                        Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).actionHint("清除搜索")
                    } else if model.treeMode, let tree = model.tree {
                        Button("全部展开") { model.collapsed = [] }
                        Button("折叠子层") { model.collapsed = Set(tree.nodes.filter { $0.depth > 0 && !$0.children.isEmpty }.map(\.id)) }
                    }
                    if !model.treeMode {
                        Button("收起") { showSearch = false; searching = false }
                    }
                }.buttonStyle(.borderless).padding(.horizontal, 16).frame(height: 38)
                Divider()
            }
            if model.treeMode {
                if let tree = model.tree {
                    JSONNodes(page: model, tree: tree)
                } else {
                    Text(model.busy ? "解析中…" : "请切换到代码视图输入有效的 JSON")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                JSONEditor(page: model)
                    .overlay(alignment: .topLeading) {
                        if model.source.isEmpty {
                            Text("输入 JSON，或按 ⌘V 粘贴并格式化")
                                .padding(.leading, 59).padding(.top, 14).foregroundStyle(.secondary).allowsHitTesting(false)
                        }
                    }
            }
            Divider()
            HStack {
                if !model.failure.isEmpty { Text(model.failure).foregroundStyle(.orange) }
                else if !model.notice.isEmpty { Text(model.notice) }
                else if model.busy { Text("处理中…") }
                else { Text("\(model.source.utf8.count) B   ·   \(model.tree?.nodes.count ?? 0) 个节点") }
                Spacer()
                Text("⌘F 查找    ⌘T 新标签")
            }.editorFooter()
        }
    }
}

private struct JSONNodes: View {
    @ObservedObject var page: JSONPage
    let tree: JSONTree

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if !page.searchError.isEmpty {
                        Text(page.searchError).foregroundStyle(.secondary).padding(32)
                    }
                    ForEach(page.filtering ? page.matches : tree.visible(collapsed: page.collapsed), id: \.self) { id in
                        row(tree.nodes[id])
                            .background(page.located == id ? Color.peggyAccent.opacity(0.14) : .clear)
                            .id(id)
                    }
                }
            }.background(Color(nsColor: .textBackgroundColor))
                .onChange(of: page.located) { if let id = page.located { proxy.scrollTo(id, anchor: .center) } }
        }
    }

    private func row(_ node: JSONTree.Node) -> some View {
        let key = node.key ?? node.index.map { "[\($0)]" } ?? "$"
        let folded = page.collapsed.contains(node.id)
        return HStack(spacing: 8) {
            Image(systemName: page.filtering ? "scope" : folded ? "chevron.right" : "chevron.down")
                .font(.caption).foregroundStyle(.secondary).frame(width: 12)
                .opacity(!page.filtering && node.children.isEmpty ? 0 : 1)
            Text(page.filtering ? node.path : key).foregroundStyle(.blue).lineLimit(2).truncationMode(.middle)
            if let kind = node.container {
                Text(kind == "{" ? "{ \(node.children.count) }" : "[ \(node.children.count) ]").foregroundStyle(.secondary)
            } else {
                Text(tree.value(node.id)).lineLimit(2).textSelection(.enabled)
            }
            Spacer()
            Button { page.copy(node.path) } label: { Image(systemName: "link") }.actionHint("复制 JSONPath")
            Button { page.copy(tree.value(node.id)) } label: { Image(systemName: "doc.on.doc") }.actionHint("复制 JSON 值")
        }.font(.system(size: 13, design: .monospaced)).buttonStyle(.borderless)
            .padding(.leading, page.filtering ? 14 : CGFloat(min(node.depth, 15)*18+14))
            .padding(.trailing, 16).padding(.vertical, 7)
            .contentShape(Rectangle()).onTapGesture {
                if page.filtering {
                    page.query = ""
                    page.collapsed = []
                    page.located = node.id
                    page.notice = "已定位到匹配字段"
                } else if folded { page.collapsed.remove(node.id) }
                else { page.collapsed.insert(node.id) }
            }
    }
}
