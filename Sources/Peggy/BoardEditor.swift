import SwiftUI
import PeggyCore

@MainActor
final class BoardEditor: ObservableObject {
    let id = UUID()
    @Published var edit: LayoutEdit<Hook>?
    @Published var selected: Int?
    @Published var source: Int?
    @Published var resizing: TileSize?
    @Published var target: Int?
    @Published var libraryOpen = false
    @Published var preferred: Int?
    var active: Bool { edit != nil }
    var cancelledDrag = false

    var hint: String {
        guard let target, target != source else { return "松开回到原位" }
        return "松开确认布局"
    }

    func openLibrary(at index: Int?) {
        reset()
        preferred = index
        libraryOpen = true
    }

    func add(_ urls: [URL], at index: Int?) {
        edit?.apply { $0.insert(urls.filter(\.isFileURL).map(Hook.init), at: index) }
        reset()
    }

    func addHook(_ hook: Hook, at index: Int? = nil) {
        guard let hook = hook.configured() else { return }
        let slot = index ?? preferred
        edit?.apply { $0.insert([hook], at: slot, size: hook.isWidget ? .large : .single) }
        reset()
    }

    func setBoard(columns: Int, rows: Int) {
        reset()
        edit?.apply { $0.setBoard(columns: columns, minimumRows: rows) }
    }

    func resize(_ index: Int, to size: TileSize) {
        var anchor: Int?
        edit?.apply { anchor = $0.resizeFitting(at: index, to: size) }
        selected = anchor
        resizing = nil
    }

    func reset() {
        resizing = nil
        preferred = nil
        source = nil
        target = nil
        selected = nil
    }

    func remove(_ index: Int) {
        edit?.apply { $0.remove(at: index) }
        reset()
    }

    func undo() { edit?.undo(); reset() }
    func redo() { edit?.redo(); reset() }

    func finishDrag() {
        if !cancelledDrag, let from = source, let to = target {
            edit?.apply { $0.move(from: from, to: to) }
        }
        cancelledDrag = false
        reset()
    }
}

struct HookTile: View {
    let hook: Hook
    let size: TileSize
    var body: some View {
        let wide = size.columns > size.rows
        let side: CGFloat = size.rows >= 2 ? (size.columns == 1 ? 48 : 64) : 38
        let layout = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 5))
        layout {
            if let symbol = hook.displaySymbol {
                PegGlyph(symbol: symbol, tint: hook.toolTint, side: side)
            } else { Image(nsImage: hook.icon).resizable().frame(width: side, height: side) }
            Text(hook.name).lineLimit(size == .single ? 1 : 2).truncationMode(.middle)
                .font(.system(size: size.columns > 1 ? 13 : 11, weight: .medium))
        }
        .padding(.horizontal, wide ? 10 : 4).frame(maxWidth: .infinity, maxHeight: .infinity)
        .pegCard()
    }
}

struct BoardGrid: View {
    @ObservedObject var editor: BoardEditor
    @ObservedObject var hooks: Hooks
    let todoFocus: (Bool) -> Void
    let begin: () -> Void
    let accent: Color
    let metrics: BoardMetrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var translation = CGSize.zero
    @State private var dropIndex: Int?
    @State private var scrollOrigin: CGPoint = .zero
    private var layout: SlotLayout<Hook> { editor.edit?.draft ?? hooks.layout }
    private var rows: Int { layout.rows(editing: editor.active) }
    private var pitch: CGFloat { metrics.pitch }
    private var columns: Int { layout.columns }
    private var animation: Animation? { reduceMotion ? nil : .spring(duration: 0.26, bounce: 0.12) }
    private var line: CGFloat { metrics.line }

    private func destination(_ event: DragGesture.Value, index: Int) -> Int? {
        guard let anchor = layout.owner(at: index) else { return nil }
        let visibleY = event.location.y + scrollOrigin.y
        guard visibleY >= 0, visibleY < metrics.height else { return nil }
        let x = Int(floor((event.location.x + 5) / pitch))
        let y = Int(floor((event.location.y + 6) / line))
        let col = x - (index - anchor) % columns
        let row = y - (index - anchor) / columns
        guard (0..<rows).contains(row), col >= 0, col + layout.size(at: anchor).columns <= columns else { return nil }
        return row * columns + col
    }

    private func drag(_ index: Int) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("boardGrid"))
            .onChanged { event in
                guard let anchor = layout.owner(at: index), !editor.cancelledDrag else { return }
                if editor.source == nil {
                    guard hypot(event.translation.width, event.translation.height) >= 4 else { return }
                    editor.reset()
                    editor.source = anchor
                }
                translation = event.translation
                let next = destination(event, index: index)
                if editor.target != next { editor.target = next }
            }
            .onEnded { event in
                if editor.source == nil {
                    if !editor.cancelledDrag && hypot(event.translation.width, event.translation.height) < 4 {
                        tap(index)
                    }
                    return
                }
                editor.target = destination(event, index: index)
                withAnimation(animation) { editor.finishDrag(); translation = .zero }
            }
    }

    private func tap(_ index: Int) {
        let anchor = layout.owner(at: index)
        if let from = editor.selected {
            if from != anchor { editor.edit?.apply { $0.move(from: from, to: anchor ?? index) } }
            editor.reset()
        } else if let anchor {
            editor.preferred = nil
            editor.selected = anchor
        } else { editor.openLibrary(at: index) }
    }

    @ViewBuilder private func tile(_ hook: Hook, size: TileSize) -> some View {
        if !hooks.allows(hook.id) && !editor.active {
            Button(action: hooks.managePegs) {
                VStack(spacing: 5) {
                    Image(systemName: "pause.circle").font(.title2)
                    Text(hook.name + " · 已停用").font(.caption).lineLimit(1)
                }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }.actionHint("在挂件管理中启用")
                .contextMenu { Button("从板面摘下") { hooks.remove(hook) } }
        } else if hook.isWidget && !editor.active {
            Group {
                if hook == .shelf {
                    ShelfTile(shelf: hooks.shelf, size: size)
                } else if hook.isClipboard {
                    ClipTile(store: hooks.history.store, history: hooks.history, size: size, open: hooks.history.open)
                } else {
                    TodoView(store: hooks.todos, size: size, focus: todoFocus, expand: hooks.quickAdd)
                }
            }.contextMenu {
                    if hook == .shelf {
                        Button("收成浮条") { hooks.shelf.compact(at: NSEvent.mouseLocation) }
                    }
                    Button(hook == .shelf ? "打开文件中转" : hook.isClipboard ? "打开剪贴板历史" : "快速添加待办") { hooks.launch(hook) }
                    let included = hooks.quickItems.contains(hook)
                    Button(included ? "从快捷栏移除" : "加入快捷栏") { hooks.setQuick(hook, enabled: !included) }
                    Button("编辑布局", action: begin).disabled(hooks.editor != nil)
                    Button(hook == .shelf ? "摘下文件中转，保留内容" : hook.isClipboard ? "摘下剪贴板，保留历史" : "摘下待办，保留清单") { hooks.remove(hook) }.disabled(hooks.editor != nil)
                }
        } else if editor.active {
            HookTile(hook: hook, size: size)
        } else {
            Button { hooks.launch(hook) } label: {
                if hook == .awake { AwakeTile(awake: hooks.awake, size: size) }
                else { HookTile(hook: hook, size: size) }
            }.actionHint((hook.folder?.path ?? hook.name) + (hooks.shortcutTitles[hook.id].map { " · " + $0 } ?? ""))
            .modifier(HookDrop(hook: hook, hooks: hooks))
            .buttonStyle(PeggyButtonStyle(kind: .tile))
            .contextMenu {
                if hook == .qr || hook.shotAction == .scanQR {
                    Button("框选识别二维码") { hooks.screenshot.start(.scanQR) }
                    Button("从图片识别…") { hooks.screenshot.qr.choose() }
                    Divider()
                }
                if hook == .awake { AwakeMenu(awake: hooks.awake) }
                if hook.isTranslation {
                    Button("划词翻译") { hooks.launch(.translate) }
                    Button("输入翻译…") { hooks.launch(.typeTranslation) }
                    Button("翻译设置…") { hooks.translator.settings() }
                    Divider()
                }
                if hook.shotAction?.isColor == true {
                    Button("取色") { hooks.screenshot.start(.pickColor) }
                    Button("连续取色") { hooks.screenshot.start(.pickSeries) }
                    Button("我的色板…") { hooks.screenshot.colors.open() }
                    Divider()
                } else if hook.shotAction == .liveInk {
                    Button("切换屏幕标注") { hooks.screenshot.start(.liveInk) }
                    Divider()
                } else if hook.shotAction != nil && hook.shotAction != .scanQR {
                    ForEach(ShotAction.allCases.filter { !$0.isColor && $0 != .scanQR && $0 != .liveInk && $0.isOCR == hook.shotAction?.isOCR }, id: \.self) { action in
                        Button(action.title) { hooks.screenshot.start(action) }
                    }
                    if hooks.enabled(.canvas) && hook.shotAction?.isOCR != true { Button("摊开画板") { hooks.canvas.open() } }
                    Divider()
                }
                ForEach((hook.toolSymbol == nil ? HookAction.options(for: hook.url) : []).filter { $0 != hook.action || $0 == .terminalFolder }, id: \.self) { action in
                    let variant = Hook(hook.url, action: action)
                    Button(variant.name) { hooks.launch(variant) }
                    if !hooks.items.contains(variant) {
                        Button("挂上「" + variant.name + "」") { hooks.addAction(variant) }.disabled(hooks.editor != nil)
                    }
                    Divider()
                }
                let included = hooks.quickItems.contains(hook)
                Button(included ? "从快捷栏移除" : "加入快捷栏") { hooks.setQuick(hook, enabled: !included) }
                Button("编辑布局", action: begin).disabled(hooks.editor != nil)
                Button(hook == .canvas ? "摘下画板，保留图片" : "摘下挂钩") { hooks.remove(hook) }.disabled(hooks.editor != nil)
            }
        }
    }

    private func hitArea(_ index: Int) -> some View {
        Color.clear.frame(width: pitch - 1, height: line - 1)
            .contentShape(Rectangle())
            .gesture(drag(index))
            .actionHint(layout.owner(at: index) == nil ? "点击添加挂件" : "点击选中，拖动换位")
            .dropDestination(for: String.self) { ids, _ in
                guard layout.owner(at: index) == nil, let id = ids.first, (id.hasPrefix("action:") || id == "qr" || id == "json" || id == "diff" || id == "scratch" || id == "awake" || id == "shelf" || id == "todo" || id == Hook.translate.id || id == Hook.typeTranslation.id || id == "canvas" || id == "clipboard" || ShotAction(rawValue: id) != nil),
                      let hook = Hook.restore(id), hook.id == id else { return false }
                editor.addHook(hook, at: index)
                return true
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard layout.owner(at: index) == nil, urls.contains(where: \.isFileURL) else { return false }
                editor.add(urls, at: index)
                return true
            } isTargeted: { inside in
                if inside && layout.owner(at: index) == nil { dropIndex = index }
                else if dropIndex == index { dropIndex = nil }
            }
    }

    private func removeButton(_ index: Int, hook: Hook) -> some View {
        Button {
            withAnimation(animation) { editor.remove(index) }
        } label: {
            Image(systemName: "minus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 17, height: 17)
                .background(Color.paired(0x675D56, 0x49494F), in: Circle())
                .overlay(Circle().stroke(.white, lineWidth: 1.3))
                .shadow(color: .black.opacity(0.13), radius: 1, y: 1)
                .frame(width: 24, height: 24).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("摘下" + hook.name)
        .actionHint("摘下「" + hook.name + "」 · 不删除原文件")
        .offset(offset(index)).offset(x: -6, y: -6)
    }

    private func handle(_ anchor: Int, preview: SlotLayout<Hook>, position: Int) -> some View {
        let size = preview.size(at: position)
        return Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .frame(width: 20, height: 20).background(accent, in: Circle())
            .frame(width: 30, height: 30).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("boardGrid"))
                .onChanged { event in
                    guard !editor.cancelledDrag else { return }
                    let original = layout.size(at: anchor)
                    let w = CGFloat(original.columns) + event.translation.width / pitch
                    let h = CGFloat(original.rows) + event.translation.height / line
                    let nearest = TileSize(columns: min(layout.columns, Int(w.rounded())), rows: Int(h.rounded()))
                    if editor.resizing != nearest { editor.resizing = nearest }
                }
                .onEnded { _ in
                    if let size = editor.resizing, !editor.cancelledDrag { editor.resize(anchor, to: size) }
                    editor.cancelledDrag = false
                })
            .offset(x: CGFloat(position % columns + size.columns) * pitch - 31,
                    y: CGFloat(position / columns + size.rows) * line - 33)
            .help("拖动调整尺寸")
    }

    private func offset(_ index: Int) -> CGSize {
        CGSize(width: CGFloat(index % columns) * pitch, height: CGFloat(index / columns) * line)
    }

    private func tiles(_ preview: SlotLayout<Hook>, selected: Int?) -> some View {
        let anchors = preview.slots.indices.compactMap { i in preview[i].map { (index: i, hook: $0) } }
        return ForEach(anchors, id: \.hook.id) { entry in
            let index = entry.index
            let lifted = editor.source != nil && editor.source.flatMap { layout[$0] } == entry.hook
            let size = preview.size(at: index)
            let origin = offset(lifted ? editor.source ?? index : index)
            let shift = lifted ? translation : .zero
            tile(entry.hook, size: size)
                .frame(width: pitch * CGFloat(size.columns) - 10, height: line * CGFloat(size.rows) - 12)
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(selected == index ? accent : .clear, lineWidth: 2))
                .scaleEffect(lifted && !reduceMotion ? 1.035 : 1)
                .shadow(color: .brown.opacity(lifted ? 0.23 : 0), radius: 9, y: 5)
                .offset(x: origin.width + shift.width, y: origin.height + shift.height)
                .zIndex(lifted ? 2 : 1)
                .animation(lifted ? nil : animation, value: index)
                .animation(animation, value: size)
        }
    }

    var body: some View {
        let draft = layout
        let preview: SlotLayout<Hook> = {
            var result = draft
            if let from = editor.source, let to = editor.target { result.move(from: from, to: to) }
            if let index = editor.selected, let size = editor.resizing { result.resizeFitting(at: index, to: size) }
            return result
        }()
        let selected = editor.selected.flatMap { draft[$0] }.flatMap { preview.slots.firstIndex(of: $0) }
        let count = max(rows, preview.rows(editing: false))
        ScrollView {
            ZStack(alignment: .topLeading) {
                if editor.active {
                    ForEach(0..<(count * columns), id: \.self) { index in
                        if preview.owner(at: index) == nil {
                            let highlight = (dropIndex ?? editor.target ?? editor.preferred) == index
                            let size = preview.size(at: index)
                            RoundedRectangle(cornerRadius: 15)
                                .strokeBorder(accent.opacity(highlight ? 1 : 0.28),
                                    style: StrokeStyle(lineWidth: highlight ? 2 : 1, dash: [4, 4]))
                                .background(highlight ? accent.opacity(0.14) : Color.tile.opacity(0.24),
                                            in: RoundedRectangle(cornerRadius: 15))
                                .overlay(Image(systemName: highlight ? "plus.circle.fill" : "plus").font(.system(size: highlight ? 20 : 14, weight: .medium)).foregroundStyle(accent.opacity(highlight ? 1 : 0.65)))
                                .frame(width: pitch * CGFloat(size.columns) - 10, height: line * CGFloat(size.rows) - 12)
                                .offset(offset(index))
                        }
                    }
                }
                tiles(preview, selected: selected)
                if let target = editor.target, let position = preview.owner(at: target), editor.source != nil {
                    let span = preview.size(at: position)
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(accent, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
                        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 15))
                        .frame(width: pitch * CGFloat(span.columns) - 10, height: line * CGFloat(span.rows) - 12)
                        .offset(offset(position)).zIndex(1.5).allowsHitTesting(false)
                }
                if editor.active {
                    ForEach(0..<(rows * columns), id: \.self) { index in
                        hitArea(index).offset(offset(index)).offset(x: -4, y: -4).zIndex(3)
                    }
                    if editor.source == nil && editor.resizing == nil {
                        ForEach(draft.slots.indices, id: \.self) { index in
                            if let hook = draft[index] { removeButton(index, hook: hook).zIndex(5) }
                        }
                    }
                    if let anchor = editor.selected, let position = selected {
                        handle(anchor, preview: preview, position: position).zIndex(4)
                    }
                }
            }
            .frame(width: pitch * CGFloat(columns) - 10, height: max(0, CGFloat(count) * line - 8), alignment: .topLeading)
            .background {
                GeometryReader { proxy in
                    let origin = proxy.frame(in: .named("gridViewport")).origin
                    Color.clear.onChange(of: origin, initial: true) { _, value in scrollOrigin = value }
                }
            }
            .coordinateSpace(name: "boardGrid")
            .padding(4)
        }.coordinateSpace(name: "gridViewport")
        .scrollBounceBehavior(.basedOnSize, axes: .vertical)
        .frame(height: metrics.height)
    }
}
