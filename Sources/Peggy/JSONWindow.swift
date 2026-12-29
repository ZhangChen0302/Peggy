import SwiftUI
import PeggyCore

@MainActor
final class JSONWindow: NSObject, ObservableObject, NSWindowDelegate {
    @Published var pages = [JSONPage("JSON 1")]
    @Published var index = 0
    @Published var closing: JSONPage?
    private var serial = 1
    var current: JSONPage { pages[index] }
    private(set) var panel: NSPanel?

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
            if !current.source.isEmpty || current.picture != nil { add() }
            current.query = ""
            current.treeMode = false
            current.replace(input)
            current.refresh(.format)
        }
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
            win.contentMinSize = NSSize(width: 760, height: 360)
            win.prepareTool(.json)
            win.delegate = self
            panel = win
        }
        panel?.recallPeggyWindow()
    }

    func windowWillClose(_ notification: Notification) {
        for page in pages { page.picture = nil }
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
                                    } label: { Image(systemName: "xmark").font(.caption) }.actionHint("关闭标签")
                                }.buttonStyle(.plain).padding(.horizontal, 10).frame(height: 30)
                                    .background(model.current === page ? Color.peggyAccent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 7))
                                    .foregroundStyle(model.current === page ? Color.peggyAccent : .secondary)
                                    .id(page.id)
                            }
                        }
                    }.onChange(of: model.current.id, initial: true) { proxy.scrollTo(model.current.id) }
                }
                Button { model.add() } label: { Image(systemName: "plus") }
                    .keyboardShortcut("t").actionHint("新建标签 ⌘T")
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

private struct JSONDocumentView: View {
    @ObservedObject var model: JSONPage
    @State private var actualSize = false
    @FocusState private var searching: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("视图", selection: $model.treeMode) {
                    Text("代码").tag(false)
                    Text("树形").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 116)
                ForEach(JSONOperation.allCases, id: \.self) { operation in
                    Button(operation.rawValue) { model.refresh(operation) }
                        .disabled(model.source.isEmpty)
                }
                Menu {
                    Picker("缩进", selection: $model.indent) {
                        Text("2 空格").tag(2)
                        Text("4 空格").tag(4)
                    }
                    Toggle("转义保留外层引号", isOn: $model.quotes)
                } label: { Image(systemName: "slider.horizontal.3") }.fixedSize().actionHint("格式选项")
                Spacer()
                Button { model.render() } label: { Label("生成脑图", systemImage: "network") }
                    .disabled(model.tree == nil).actionHint("将当前文档绘制为 JSON 脑图")
                Button("复制全文") { model.copy(model.source) }
                    .buttonStyle(.borderedProminent).disabled(model.source.isEmpty)
            }.padding(.horizontal, 14).frame(height: 48)
            Divider()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索字段或输入 JSONPath，例如 $.items[?(@.price >= 10)] 或 $.items[:5]", text: $model.query)
                    .textFieldStyle(.plain).focused($searching)
                    .onChange(of: model.query) { if model.filtering { model.treeMode = true } }
                    .onSubmit { model.treeMode = true }
                    .onExitCommand { model.query = ""; searching = false }
                if model.filtering {
                    Text("\(model.matches.count) 项").foregroundStyle(.secondary)
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).actionHint("清除搜索")
                } else if model.treeMode, let tree = model.tree {
                    Button("全部展开") { model.collapsed = [] }
                    Button("折叠子层") { model.collapsed = Set(tree.nodes.filter { $0.depth > 0 && !$0.children.isEmpty }.map(\.id)) }
                }
                Button("查找") { model.treeMode = true; searching = true }.keyboardShortcut("f")
                Button("粘贴") {
                    if let s = NSPasteboard.general.string(forType: .string) {
                        model.query = ""
                        model.treeMode = false
                        model.replace(s)
                        model.refresh(.format)
                    } else { model.notice = "剪贴板没有文本" }
                }.actionHint("替换当前文档并格式化，可撤销")
                Button("清空") { model.replace(""); model.query = ""; model.treeMode = false }.disabled(model.source.isEmpty)
            }.buttonStyle(.borderless).padding(.horizontal, 16).frame(height: 38)
            Divider()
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
                            Text("粘贴或输入 JSON，点击格式化 · ⌘T 新建标签")
                                .padding(16).foregroundStyle(.secondary).allowsHitTesting(false)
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
                Text("仅在本机处理 · 退出后清空")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 32)
        }
        .sheet(isPresented: Binding(get: { model.picture != nil }, set: { if !$0 { model.picture = nil; model.notice = "" } })) {
            if let image = model.picture {
                VStack(spacing: 14) {
                    HStack {
                        Text("JSON 脑图").font(.headline)
                        Text("\(image.width) × \(image.height) px").foregroundStyle(.secondary)
                        Spacer()
                        Button(actualSize ? "适应窗口" : "原始大小") { actualSize.toggle() }
                        Picker("层级", selection: Binding(get: { model.mapDepth }, set: { model.mapDepth = $0; model.render() })) {
                            Text("全部").tag(0)
                            ForEach(1...3, id: \.self) { Text("\($0) 层").tag($0) }
                        }.frame(width: 126)
                        Picker("主题", selection: $model.dark) {
                            Text("浅色").tag(false)
                            Text("深色").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 120)
                            .onChange(of: model.dark) { model.render() }
                    }
                    GeometryReader { proxy in
                        let w = CGFloat(image.width)/2, h = CGFloat(image.height)/2
                        let scale = actualSize ? 1 : min(proxy.size.width/w, proxy.size.height/h, 1)
                        ScrollView([.horizontal, .vertical]) {
                            Image(decorative: image, scale: 2).resizable()
                                .frame(width: w*scale, height: h*scale)
                                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                        }
                    }.frame(height: 390)
                    HStack {
                        Button("取消") { model.picture = nil; model.notice = "" }.keyboardShortcut(.cancelAction)
                        Text(model.notice).foregroundStyle(.secondary)
                        Spacer()
                        Button("保存 PNG…") { model.save() }
                        Button("复制图片") { model.copyImage() }.buttonStyle(.borderedProminent)
                    }
                }.padding(18).frame(width: 720)
            }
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
