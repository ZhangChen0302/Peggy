import SwiftUI
import PeggyCore

@MainActor final class JSONMapSession: ObservableObject {
    private(set) var tree: JSONTree
    @Published var editing: JSONNodeDraft?
    weak var editorPanel: JSONNodePanel?
    @Published private(set) var layout: JSONMindMap
    @Published var selected: Int?
    @Published var scale: CGFloat = 1
    @Published var offset = CGPoint.zero
    @Published var message = ""
    @Published var search = "" { didSet { find() } }
    @Published private(set) var hits: [Int] = []
    @Published private(set) var hitIndex = 0
    @Published private(set) var searchStatus = ""
    private(set) var highlights: Set<Int> = []
    private var pending: Task<Void, Never>?

    private func find() {
        pending?.cancel()
        if let selected, highlights.contains(selected) { self.selected = nil }
        highlights = []
        hits = []
        hitIndex = 0
        searchStatus = ""
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchStatus = "查找中…"
        pending = Task { [weak self, tree] in
            do {
                try await Task.sleep(for: .milliseconds(130))
                let work = Task.detached { try tree.mapMatches(q) }
                let ids = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard let self, !Task.isCancelled else { return }
                highlights = Set(ids)
                hits = ids
                searchStatus = ids.isEmpty ? "没有匹配节点" : ""
                navigate(0)
            } catch {
                guard !Task.isCancelled else { return }
                self?.searchStatus = error as? JSONTree.QueryError == .complexity ? "查询过于复杂" : "JSONPath 格式有误"
            }
        }
    }

    func navigate(_ step: Int) {
        guard !hits.isEmpty else { return }
        hitIndex = (hitIndex + step + hits.count) % hits.count
        let id = hits[hitIndex]
        let expanded = tree.reveals(id, through: folded)
        var pages = starts
        for (parent, slot) in tree.ancestors(of: id) where tree.nodes[parent].children.count > JSONMindMap.batch && pages[parent] != JSONMindMap.allItems {
            pages[parent] = slot / JSONMindMap.batch * JSONMindMap.batch
        }
        if (expanded != folded || pages != starts) && !rebuild(expanded, pages: pages) {
            selected = nil
            return
        }
        guard let target = layout.cards.first(where: { $0.id == id }) else { return }
        message = ""
        selected = id
        fitting = false
        scale = min(max(scale, 1), max(1, (viewport.width-48)/target.frame.width))
        offset = CGPoint(x: (layout.size.width/2-target.frame.midX)*scale,
                         y: (layout.size.height/2-target.frame.midY)*scale)
    }

    private(set) var starts: [Int: Int] = [:]
    var paged: [Int] {
        layout.cards.compactMap { card in
            tree.nodes[card.id].children.count > JSONMindMap.batch && !folded.contains(card.id) ? card.id : nil
        }
    }

    func showPage(_ id: Int, start: Int) {
        let children = tree.nodes[id].children
        let first = start == JSONMindMap.allItems ? 0 : start
        guard children.indices.contains(first), first % JSONMindMap.batch == 0 else { return }
        var pages = starts
        pages[id] = start
        guard rebuild(folded, pages: pages),
              let target = layout.cards.first(where: { $0.id == children[first] }) else { return }
        selected = id
        fitting = false
        scale = 1
        offset = CGPoint(x: layout.size.width/2-target.frame.midX,
                         y: layout.size.height/2-target.frame.minY-viewport.height/2+28)
    }

    private var automatic: JSONMindMap
    private var shifts: [Int: CGPoint] = [:]
    enum Change { case layout([Int: CGPoint]), edit }
    private var history: [Change] = []
    var canUndo: Bool { !history.isEmpty }
    var manual: Bool { !shifts.isEmpty }
    private(set) var folded: Set<Int>
    private(set) var dark: Bool
    private(set) var fitting = true
    var viewport = CGSize.zero

    private static func folds(_ tree: JSONTree, _ level: Int) -> Set<Int> {
        guard level > 0 else { return [] }
        return Set(tree.nodes.lazy.filter { $0.depth == level && !$0.children.isEmpty }.map(\.id))
    }

    // Node IDs are preorder indices. Reuse them only for the same ordered structure.
    struct Snapshot {
        let structure: [(path: String, container: Character?)]
        let starts: [Int: Int]
        let shifts: [Int: CGPoint]
        var history: [Change]
        let folded: Set<Int>
        let selected: Int?
        let scale: CGFloat
        let offset: CGPoint
        let fitting: Bool

        func matches(_ tree: JSONTree) -> Bool {
            structure.elementsEqual(tree.nodes) { $0.path == $1.path && $0.container == $1.container }
        }
    }

    func snapshot() -> Snapshot {
        Snapshot(structure: tree.nodes.map { ($0.path, $0.container) },
                 starts: starts, shifts: shifts, history: history, folded: folded, selected: selected,
                 scale: scale, offset: offset, fitting: fitting)
    }

    init?(_ tree: JSONTree, dark: Bool, restoring saved: Snapshot? = nil) {
        self.tree = tree
        self.dark = dark
        if let saved, saved.matches(tree),
           let map = JSONMindMap.layout(tree, dark: dark, folded: saved.folded, starts: saved.starts) {
            starts = saved.starts
            automatic = map
            layout = map.positioned(saved.shifts)
            folded = saved.folded
            shifts = saved.shifts
            history = saved.history
            selected = saved.selected
            scale = saved.scale
            offset = saved.offset
            fitting = saved.fitting
            return
        }
        let folds = tree.nodes.count > 500
            ? Set(tree.nodes.lazy.filter { $0.depth >= 2 && !$0.children.isEmpty }.map(\.id))
            : Set<Int>()
        guard let map = JSONMindMap.layout(tree, dark: dark, folded: folds) else { return nil }
        automatic = map
        layout = map
        folded = folds
    }

    func fit() {
        fitting = true
        offset = .zero
        scale = min(1, viewport.width/layout.size.width, viewport.height/layout.size.height)
    }

    func zoom(_ factor: CGFloat, around anchor: CGPoint = .zero) {
        fitting = false
        let next = min(5, max(min(0.1, viewport.width/layout.size.width, viewport.height/layout.size.height), scale*factor))
        offset = CGPoint(x: anchor.x + (offset.x-anchor.x)*next/scale, y: anchor.y + (offset.y-anchor.y)*next/scale)
        scale = next
    }

    func pan(_ delta: CGPoint) {
        fitting = false
        offset = CGPoint(x: offset.x+delta.x, y: offset.y+delta.y)
    }

    func depth(_ level: Int) {
        guard rebuild(Self.folds(tree, level)) else { return }
        selected = nil
        fit()
    }

    func theme(_ dark: Bool) {
        self.dark = dark
        _ = rebuild(folded)
    }

    private func rebuild(_ folds: Set<Int>, pages: [Int: Int]? = nil) -> Bool {
        let nextPages = pages ?? starts
        guard let next = JSONMindMap.layout(tree, dark: dark, folded: folds, starts: nextPages) else {
            message = "脑图布局失败"
            return false
        }
        starts = nextPages
        automatic = next
        layout = next.positioned(shifts)
        folded = folds
        message = ""
        return true
    }

    private func checkpoint(_ change: Change? = nil) {
        history.append(change ?? .layout(shifts))
        if history.count > 50 { history.removeFirst() }
    }

    func move(_ id: Int, by delta: CGPoint, starting: Bool) {
        guard id != 0 else { pan(delta); return }
        if starting {
            checkpoint()
            selected = id
            message = ""
        }
        shifts[id, default: .zero].x += delta.x/scale
        shifts[id, default: .zero].y += delta.y/scale
        reposition()
    }

    private func reposition() {
        // Expanding the export bounds must not move the canvas beneath the pointer.
        let old = layout
        layout = automatic.positioned(shifts)
        let a = old.cards[0].frame, b = layout.cards[0].frame
        pan(CGPoint(x: (a.midX-b.midX+(layout.size.width-old.size.width)/2)*scale,
                    y: (a.midY-b.midY+(layout.size.height-old.size.height)/2)*scale))
    }

    func undo(_ page: JSONPage? = nil) {
        guard let previous = history.last else { return }
        switch previous {
        case .layout(let positions):
            history.removeLast()
            shifts = positions
            reposition()
        case .edit:
            guard let page, page.undoNode() else { return }
            history.removeLast()
        }
    }

    func update(_ next: JSONTree, undoing: Bool) {
        if !undoing { checkpoint(.edit) }
        tree = next
        let saved = selected
        search = ""
        selected = saved
        _ = rebuild(folded)
    }

    func beginEdit(_ id: Int) {
        selected = id
        let node = tree.nodes[id]
        guard node.key != nil || node.container == nil else {
            message = "请双击子节点编辑字段或值"
            return
        }
        editing = JSONNodeDraft(tree.edit(id))
    }

    func resetLayout() {
        checkpoint()
        shifts.removeAll()
        layout = automatic
        fit()
    }

    func toggle(_ card: JSONMindMap.Card) {
        let old = layout.size
        guard card.toggle != nil, rebuild(folded.symmetricDifference([card.id])),
              let updated = layout.cards.first(where: { $0.id == card.id }) else { return }
        if !folded.contains(card.id), tree.nodes[card.id].children.count > JSONMindMap.batch {
            showPage(card.id, start: starts[card.id] ?? 0)
            return
        }
        selected = card.id
        // Keep the disclosure button under the pointer as siblings reflow.
        pan(CGPoint(x: (card.frame.maxX-updated.frame.maxX+(layout.size.width-old.width)/2)*scale,
                    y: (card.frame.midY-updated.frame.midY+(layout.size.height-old.height)/2)*scale))
    }
}

@MainActor final class JSONMapView: NSView {
    let session: JSONMapSession
    let page: JSONPage
    private(set) var nodePanel: JSONNodePanel?

    func syncEditor() {
        guard let parent = window, page.map === session, let draft = session.editing else {
            nodePanel?.detach()
            nodePanel = nil
            return
        }
        guard nodePanel?.draft !== draft else { return }
        nodePanel?.detach()
        let card = session.layout.cards.first { $0.id == draft.id }
        let rect = card.map { screenRect($0.frame) } ?? bounds
        let anchor = parent.convertToScreen(convert(rect, to: nil))
        let panel = JSONNodePanel(parent: parent, page: page, session: session, draft: draft, anchor: anchor)
        nodePanel = panel
        session.editorPanel = panel
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { syncEditor() }
        else { DispatchQueue.main.async { [weak self] in self?.syncEditor() } }
    }

    var board = NSPasteboard.general
    private var pendingCopy: Task<Void, Never>?
    private var dragID: Int?
    private var start: CGPoint?
    private var last: CGPoint?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(_ page: JSONPage, _ session: JSONMapSession) {
        self.page = page
        self.session = session
        super.init(frame: .zero)
        clipsToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width > 0, newSize.height > 0 else { return }
        session.viewport = newSize
        if session.fitting {
            DispatchQueue.main.async { [weak self] in
                if let self, self.session.fitting { self.session.fit() }
            }
        }
    }

    var origin: CGPoint {
        CGPoint(x: bounds.midX + session.offset.x - session.layout.size.width*session.scale/2,
                y: bounds.midY + session.offset.y - session.layout.size.height*session.scale/2)
    }

    func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x-origin.x)/session.scale, y: (point.y-origin.y)/session.scale)
    }

    func screenRect(_ rect: CGRect) -> CGRect {
        CGRect(x: origin.x+rect.minX*session.scale, y: origin.y+rect.minY*session.scale,
               width: rect.width*session.scale, height: rect.height*session.scale)
    }

    override func draw(_ dirtyRect: NSRect) {
        bounds.clip()
        session.layout.paper.setFill()
        dirtyRect.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: session.scale, y: session.scale)
        let visible = CGRect(origin: local(.zero), size: CGSize(width: bounds.width/session.scale, height: bounds.height/session.scale))
        session.layout.draw(interactive: true, selected: session.selected, highlights: session.highlights, visible: visible)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
        for card in session.layout.cards {
            let region = screenRect(card.frame.insetBy(dx: -10, dy: 0)).intersection(bounds)
            if !region.isNull { addCursorRect(region, cursor: .pointingHand) }
        }
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    private func zoom(_ factor: CGFloat, _ event: NSEvent) {
        let p = point(event)
        session.zoom(factor, around: CGPoint(x: p.x-bounds.midX, y: p.y-bounds.midY))
    }

    override func magnify(with event: NSEvent) { zoom(1+event.magnification, event) }
    override func scrollWheel(with event: NSEvent) {
        zoom(exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.12)), event)
    }
    private func hit(_ point: CGPoint) -> JSONMindMap.Card? {
        func contains(_ card: JSONMindMap.Card) -> Bool {
            card.frame.contains(point) || (card.toggle != nil && card.handle.insetBy(dx: -3, dy: -3).contains(point))
        }
        return session.layout.cards.first { $0.id == session.selected && contains($0) }
            ?? session.layout.cards.last(where: contains)
    }

    override func mouseDown(with event: NSEvent) {
        pendingCopy?.cancel()
        window?.makeFirstResponder(self)
        start = point(event)
        dragID = hit(local(point(event)))?.id
        last = nil
    }
    override func mouseDragged(with event: NSEvent) {
        guard let previous = last ?? start else { return }
        let p = point(event)
        let delta = CGPoint(x: p.x-previous.x, y: p.y-previous.y)
        guard last != nil || hypot(delta.x, delta.y) > 3 else { return }
        NSCursor.closedHand.set()
        if let dragID {
            if last == nil { page.notice = "" }
            session.move(dragID, by: delta, starting: last == nil)
        } else { session.pan(delta) }
        last = p
    }
    override func mouseUp(with event: NSEvent) {
        defer { dragID = nil; start = nil; last = nil; window?.invalidateCursorRects(for: self) }
        guard start != nil, last == nil else { return }
        let p = local(point(event))
        page.notice = ""
        session.message = ""
        if let card = hit(p), card.id == dragID {
            if card.toggle != nil && card.handle.insetBy(dx: -3, dy: -3).contains(p) {
                session.toggle(card)
                return
            }
            if card.frame.contains(p) {
                session.selected = card.id
                if event.clickCount >= 2 {
                    session.beginEdit(card.id)
                } else {
                    pendingCopy = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
                        guard let self, !Task.isCancelled, window != nil, page.map === session,
                              session.selected == card.id, session.editing == nil else { return }
                        page.copy(session.tree.nodes[card.id].path, to: board)
                    }
                }
                return
            }
        }
        session.selected = nil
    }
}

private struct MapSurface: NSViewRepresentable {
    let page: JSONPage
    @ObservedObject var session: JSONMapSession
    func makeNSView(context: Context) -> JSONMapView { JSONMapView(page, session) }
    func updateNSView(_ view: JSONMapView, context: Context) {
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
        if view.nodePanel?.draft !== session.editing {
            DispatchQueue.main.async { [weak view] in view?.syncEditor() }
        }
    }
}

struct JSONMapPanel: View {
    @ObservedObject var page: JSONPage
    @ObservedObject var session: JSONMapSession

    @State private var fullText = false
    @FocusState private var searching: Bool

    private var searchBar: some View {
        HStack(spacing: 10) {
            Button { searching = true } label: { Image(systemName: "magnifyingglass") }
                .keyboardShortcut("f").actionHint("查找节点 ⌘F")
            TextField("搜索字段名、值或 JSONPath", text: $session.search)
                .textFieldStyle(.plain).focused($searching)
                .onChange(of: session.search) { page.notice = "" }
                .onSubmit { session.navigate(NSEvent.modifierFlags.contains(.shift) ? -1 : 1) }
                .onExitCommand { session.search = ""; searching = false }
            if !session.search.isEmpty {
                Button { session.search = ""; searching = true } label: { Image(systemName: "xmark.circle.fill") }
                    .actionHint("清除搜索")
                Text(session.hits.isEmpty ? session.searchStatus : "\(session.hitIndex+1) / \(session.hits.count)")
                    .foregroundStyle(.secondary).monospacedDigit().fixedSize()
            }
            Button { session.navigate(-1) } label: { Image(systemName: "chevron.up") }
                .disabled(session.hits.isEmpty).keyboardShortcut("g", modifiers: [.command, .shift]).actionHint("上一个 ⇧⌘G")
            Button { session.navigate(1) } label: { Image(systemName: "chevron.down") }
                .disabled(session.hits.isEmpty).keyboardShortcut("g").actionHint("下一个 ⌘G")
        }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 34)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { page.leaveMap() } label: { Label("返回", systemImage: "chevron.left") }
                    .keyboardShortcut(searching ? nil : .cancelAction)
                Menu("层级") {
                    Button("全部展开") { session.depth(0) }
                    ForEach(1...3, id: \.self) { level in
                        Button("展开到第 \(level) 层") { session.depth(level) }
                    }
                }.fixedSize()
                Button { session.undo(page) } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z").disabled(!session.canUndo).actionHint("撤销编辑或布局调整 ⌘Z")
                Button("自动布局") { session.resetLayout() }.disabled(!session.manual).actionHint("恢复自动排布")
                Button { page.dark.toggle(); session.theme(page.dark) } label: {
                    Image(systemName: page.dark ? "sun.max" : "moon")
                }.actionHint("切换深浅主题")
                Spacer()
                Button { session.zoom(1/1.25) } label: { Image(systemName: "minus") }.actionHint("缩小")
                Button("\(Int((session.scale*100).rounded()))%") { session.zoom(1/session.scale) }
                    .monospacedDigit().frame(width: 58).actionHint("恢复 100%")
                Button { session.zoom(1.25) } label: { Image(systemName: "plus") }.actionHint("放大")
                Button("适应窗口") { session.fit() }
                Spacer()
                Button("保存 PNG…") { session.message = ""; page.save() }
                Button("复制脑图") { session.message = ""; page.copyImage() }.buttonStyle(.borderedProminent)
            }.padding(.horizontal, 12).frame(height: 46)
            Divider()
            searchBar
            if !session.paged.isEmpty { JSONMapPager(session: session) }
            Divider()
            MapSurface(page: page, session: session).frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                if let id = session.selected {
                    Text(session.tree.nodes[id].path).font(.system(.caption, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                    if session.tree.nodes[id].key != nil || session.tree.nodes[id].container == nil {
                        Button("编辑") { session.beginEdit(id) }
                    }
                    if session.layout.cards.first(where: { $0.id == id })?.shortened == true {
                        Button("查看全文") { fullText = true }
                            .popover(isPresented: $fullText) {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Text(session.tree.nodes[id].path).bold()
                                        Text(session.tree.value(id))
                                    }.textSelection(.enabled).padding()
                                }.frame(width: 460, height: 300)
                            }
                    }
                    Button("复制路径") { page.copy(session.tree.nodes[id].path) }
                    Button("复制值") { page.copy(session.tree.value(id)) }
                } else {
                    Text("拖节点移动分支 · 拖空白平移 · 滚轮缩放 · 点 ± 收放 · 单击复制路径 · 双击编辑")
                }
                Spacer()
                Text(session.message.isEmpty ? page.notice : session.message).foregroundStyle(.secondary)
                Text("\(session.layout.cards.count) 个节点").foregroundStyle(.secondary)
            }.font(.caption).padding(.horizontal, 14).frame(height: 38)
        }
        .disabled(session.editing != nil)
        .overlay {
            if session.editing != nil {
                Color.black.opacity(0.04).contentShape(Rectangle())
                    .onTapGesture {
                        session.editorPanel?.makeKeyAndOrderFront(nil)
                    }
            }
        }
    }
}

private struct JSONMapPager: View {
    @ObservedObject var session: JSONMapSession
    var body: some View {
        let parents = session.paged
        let current = session.selected.flatMap { id in
            parents.contains(id) ? id : session.tree.ancestors(of: id).first { parents.contains($0.parent) }?.parent
        } ?? parents.first
        if let id = current {
            let count = session.tree.nodes[id].children.count
            let start = session.starts[id] ?? 0
            let batch = JSONMindMap.batch
            let all = start == JSONMindMap.allItems
            HStack(spacing: 12) {
                if parents.count > 1 {
                    Menu("选择分支") {
                        ForEach(parents, id: \.self) { key in
                            Button(session.tree.nodes[key].path) {
                                session.showPage(key, start: session.starts[key] ?? 0)
                            }
                        }
                    }.fixedSize()
                }
                Text(session.tree.nodes[id].path).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("收起分支") {
                    if let card = session.layout.cards.first(where: { $0.id == id }) {
                        session.toggle(card)
                        session.fit()
                    }
                }
                Text(all ? "共 \(count) 项" : "共 \(count) 项 · 导出当前页").foregroundStyle(.secondary)
                Button { session.showPage(id, start: start-batch) } label: { Image(systemName: "chevron.left") }
                    .disabled(all || start == 0).actionHint("上一页")
                Menu(all ? "全部" : "\(start+1)–\(min(count, start+batch))") {
                    Button("显示全部 \(count) 项") { session.showPage(id, start: JSONMindMap.allItems) }
                    Divider()
                    ForEach(Array(stride(from: 0, to: count, by: batch)), id: \.self) { i in
                        Button("\(i+1)–\(min(count, i+batch))") { session.showPage(id, start: i) }
                    }
                }.fixedSize()
                Button { session.showPage(id, start: start+batch) } label: { Image(systemName: "chevron.right") }
                    .disabled(all || start+batch >= count).actionHint("下一页")
            }.font(.caption).padding(.horizontal, 14).frame(height: 32)
        }
    }
}
