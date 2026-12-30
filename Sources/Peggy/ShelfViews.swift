import SwiftUI
import PeggyCore

// Use AppKit's completion operation. SwiftUI onDrag alone doesn't report acceptance.
struct ShelfPort: NSViewRepresentable {
    let shelf: FileShelf
    let tray: UUID
    var items: [ShelfEntry] = []
    var click: () -> Void = {}
    var accepts = true
    func makeNSView(context: Context) -> Port { Port(self) }
    func updateNSView(_ view: Port, context: Context) { view.config = self }
    final class Port: NSView, NSDraggingSource {
        var config: ShelfPort
        private var origin: NSEvent?
        private var outbound: (UUID, Set<UUID>)?
        private var inside = false { didSet { needsDisplay = true } }
        init(_ config: ShelfPort) {
            self.config = config
            super.init(frame: .zero)
            if config.accepts { registerForDraggedTypes([.fileURL, .URL, .png, .tiff, .string]) }
        }
        required init?(coder: NSCoder) { fatalError() }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            if inside {
                let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
                NSColor.systemOrange.withAlphaComponent(0.14).setFill()
                path.fill()
                NSColor.systemOrange.setStroke()
                path.lineWidth = 2
                path.stroke()
            }
        }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            if let source = sender.draggingSource as? Port, source.outbound?.0 == config.tray { return [] }
            inside = sender.draggingSourceOperationMask.contains(.copy)
            return inside ? .copy : []
        }
        override func draggingExited(_ sender: NSDraggingInfo?) { inside = false }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            defer { inside = false }
            guard inside else { return false }
            return config.shelf.ingest(sender.draggingPasteboard, to: config.tray)
        }
        override func mouseDown(with event: NSEvent) { origin = event }
        override func mouseUp(with event: NSEvent) {
            if origin != nil && bounds.contains(convert(event.locationInWindow, from: nil)) { config.click() }
            origin = nil
        }
        override func mouseDragged(with event: NSEvent) {
            guard let down = origin, hypot(event.locationInWindow.x-down.locationInWindow.x, event.locationInWindow.y-down.locationInWindow.y) > 4 else { return }
            origin = nil
            let entries = config.items
            guard config.shelf.valid(entries) else { return }
            let point = convert(event.locationInWindow, from: nil)
            let batch = entries.enumerated().map { i, entry in
                let item = NSDraggingItem(pasteboardWriter: entry.url as NSURL)
                let icon = NSWorkspace.shared.icon(forFile: entry.url.path)
                let offset = CGFloat(min(4, i)) * 3
                item.setDraggingFrame(CGRect(x: point.x-16+offset, y: point.y-16+offset, width: 32, height: 32), contents: icon)
                return item
            }
            outbound = (config.tray, Set(entries.map(\.id)))
            beginDraggingSession(with: batch, event: event, source: self).draggingFormation = .pile
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            if let (id, ids) = outbound { config.shelf.finishDrag(ids, tray: id, operation: operation) }
            outbound = nil
        }
    }
}

struct ShelfTile: View {
    @ObservedObject var shelf: FileShelf
    let size: TileSize
    private func pocket(_ tray: ShelfTray) -> some View {
        VStack(spacing: -8) {
            ZStack {
                Image(systemName: "folder.fill").font(.system(size: 52)).foregroundStyle(Color.peggyAccent.opacity(0.32))
                ForEach(Array(tray.entries.prefix(3).enumerated()), id: \.element.id) { i, item in
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().frame(width: 37, height: 37)
                        .rotationEffect(.degrees(Double(i-1)*12)).offset(x: CGFloat(i-1)*14)
                }
                if tray.entries.isEmpty { Image(systemName: "plus").foregroundStyle(Color.peggyAccent) }
            }
            HStack(spacing: 4) {
                if tray.keep { Image(systemName: "pin.fill").foregroundStyle(Color.peggyAccent) }
                Text(tray.name).lineLimit(1)
                Text("\(tray.entries.count)").bold()
            }.font(.caption).frame(maxWidth: .infinity).frame(height: 34)
                .background(Color.paper.gradient, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(Color.peggyInk).shadow(color: .brown.opacity(0.16), radius: 3, y: 2)
        }.frame(maxWidth: .infinity)
            .overlay(ShelfPort(shelf: shelf, tray: tray.id, items: tray.entries, click: {
                if let i = shelf.trays.firstIndex(where: { $0.id == tray.id }) { shelf.active = i; shelf.open() }
            }))
            .actionHint("放入「" + tray.name + "」 · 点击展开，拖动全部取出")
    }
    var body: some View {
        VStack(spacing: 5) {
            if size.columns >= 2 && size.rows >= 2 {
                HStack {
                    Label { Text("文件中转") } icon: { Image(systemName: "tray.full").foregroundStyle(Peg.shelf.symbolTint) }.font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button { shelf.newTray(); shelf.open() } label: { Image(systemName: "plus") }.actionHint("新建托盘")
                    Button { shelf.open() } label: { Image(systemName: "arrow.up.right") }.actionHint("展开文件中转")
                }.buttonStyle(.plain)
                HStack(spacing: 7) {
                    if size.columns >= 4 && shelf.trays.count > 1 {
                        let start = min(shelf.active, shelf.trays.count - 2)
                        ForEach(Array(shelf.trays[start...start+1])) { tray in pocket(tray) }
                    } else { pocket(shelf.current) }
                }
                Text(shelf.notice.isEmpty ? "拖入暂存 · 拖出全部" : shelf.notice).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Image(systemName: "tray.full.fill").font(.title2).foregroundStyle(Peg.shelf.symbolTint)
                Text("中转 \(shelf.current.entries.count)").font(.caption).lineLimit(1)
            }
        }.padding(size.columns == 1 ? 4 : 10).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.tile.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                if size.columns < 2 || size.rows == 1 {
                    ShelfPort(shelf: shelf, tray: shelf.current.id, items: shelf.current.entries, click: shelf.open)
                }
            }
    }
}

struct ShelfStrip: View {
    @ObservedObject var shelf: FileShelf
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "circle.grid.2x2.fill").foregroundStyle(.tertiary).help("拖动浮条")
            HStack {
                Image(systemName: "folder.fill").font(.largeTitle).foregroundStyle(Peg.shelf.tint.gradient)
                VStack(alignment: .leading) {
                    Text(shelf.current.name).font(.headline).lineLimit(1)
                    Text("\(shelf.current.entries.count) 项" + (shelf.current.keep ? " · 保留" : " · 拖入或拖出")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.overlay(ShelfPort(shelf: shelf, tray: shelf.current.id, items: shelf.current.entries, click: shelf.open))
            Button(action: shelf.open) { Image(systemName: "chevron.down") }.actionHint("展开文件中转")
            Button { shelf.strip?.close() } label: { Image(systemName: "xmark") }.actionHint("关闭浮条")
        }.buttonStyle(.plain).padding(.horizontal, 16).frame(width: 278, height: 68).background(.regularMaterial, in: Capsule())
    }
}

struct ShelfList: View {
    @ObservedObject var shelf: FileShelf
    @State private var name = ""
    @State private var rename = false
    @State private var clearing = false
    private var header: some View {
        HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(shelf.trays) { tray in
                        HStack {
                            Text(tray.name).lineLimit(1)
                            Text("\(tray.entries.count)").font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.peggyAccent.opacity(0.18), in: Capsule())
                        }.padding(.horizontal, 11).frame(height: 32)
                            .background(shelf.current.id == tray.id ? Color.peggyAccent.opacity(0.18) : Color.secondary.opacity(0.07), in: Capsule())
                            .overlay(ShelfPort(shelf: shelf, tray: tray.id, click: {
                                if let i = shelf.trays.firstIndex(where: { $0.id == tray.id }) { shelf.active = i }
                            }))
                    }
                }
            }.frame(height: 36)
            Button(action: shelf.newTray) { Image(systemName: "plus") }.actionHint("新建托盘")
            Button { shelf.compact(at: NSEvent.mouseLocation) } label: { Image(systemName: "rectangle.compress.vertical") }.actionHint("收成浮条")
            Menu {
                Button(shelf.selected.isEmpty ? "分享全部（\(shelf.chosen.count) 项）…" : "分享选中的 \(shelf.chosen.count) 项…", action: shelf.share)
                    .disabled(shelf.chosen.isEmpty)
                Divider()
                Button("重命名…") { name = shelf.current.name; rename = true }
                Button("清空当前托盘…") { clearing = true }.disabled(shelf.current.entries.isEmpty)
                Button("删除空托盘") { shelf.deleteEmpty() }.disabled(!shelf.current.entries.isEmpty || shelf.trays.count < 2)
                Divider()
                Toggle("拖到屏幕边缘唤起浮条", isOn: $shelf.edge)
                Toggle("拖动时左右晃动唤起", isOn: $shelf.shake)
                Toggle("退出后恢复托盘", isOn: $shelf.restore)
            } label: { Image(systemName: "ellipsis.circle") }.fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden).actionHint("更多").accessibilityLabel("更多")
        }.buttonStyle(.plain)
    }
    private func row(_ entry: ShelfEntry) -> some View {
        let chosen = shelf.selected.contains(entry.id)
        let exists = entry.available
        return HStack(spacing: 10) {
            HStack {
                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path)).resizable().frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Text(exists ? entry.url.deletingLastPathComponent().lastPathComponent : "原文件已失效")
                        .font(.caption).foregroundStyle(exists ? Color.secondary : .red).lineLimit(1)
                }
                Spacer()
                if chosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.peggyAccent) }
            }.overlay(ShelfPort(shelf: shelf, tray: shelf.current.id, items: chosen ? shelf.chosen : [entry], click: {
                if NSEvent.modifierFlags.contains(.command) {
                    if chosen { shelf.selected.remove(entry.id) } else { shelf.selected.insert(entry.id) }
                } else { shelf.selected = chosen && shelf.selected.count == 1 ? [] : [entry.id] }
            }))
            Button { shelf.inspect(entry) } label: { Image(systemName: "eye") }.actionHint("预览 · 空格")
            Button { shelf.remove([entry.id], from: shelf.current.id) } label: { Image(systemName: "xmark") }.actionHint("移除引用")
        }.buttonStyle(.plain).padding(9).background(chosen ? Color.peggyAccent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
    }
    var body: some View {
        VStack(spacing: 12) {
            header
            if shelf.recoveryIssue {
                Label("旧托盘无法读取，已保留原记录。新内容将单独保存。", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !shelf.current.entries.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(shelf.current.entries) { item in row(item); Divider() }
                    }
                }.frame(maxHeight: .infinity)
            }
            VStack(spacing: 6) {
                if shelf.current.entries.isEmpty { Image(systemName: "tray.and.arrow.down").font(.largeTitle).foregroundStyle(Color.peggyAccent) }
                Text("拖入文件、文件夹、图片、链接或文字").font(.callout)
            }.frame(maxWidth: .infinity, maxHeight: shelf.current.entries.isEmpty ? .infinity : 40)
                .background(Color.peggyAccent.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.peggyAccent.opacity(0.42), style: StrokeStyle(lineWidth: 1, dash: [5,4])))
                .overlay(ShelfPort(shelf: shelf, tray: shelf.current.id, click: shelf.choose))
            HStack {
                Text(shelf.notice.isEmpty ? "⌘ 点按多选 · 空格预览" : shelf.notice).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !shelf.selected.isEmpty { Button("取消选择") { shelf.selected.removeAll() }.buttonStyle(.plain) }
            }
            HStack(spacing: 10) {
                Button(action: shelf.choose) { Image(systemName: "folder.badge.plus") }.actionHint("添加文件")
                Button(shelf.packing ? "打包中…" : "打包 ZIP", action: shelf.pack).actionHint("将选中项或整组打包").disabled(shelf.packing || shelf.chosen.isEmpty)
                Toggle("保留", isOn: $shelf.trays[shelf.active].keep).toggleStyle(.switch).controlSize(.small).actionHint("接收后仍保留托盘条目")
                Spacer()
                Label(shelf.selected.isEmpty ? "全部拖出" : "拖出 \(shelf.selected.count) 项", systemImage: "circle.grid.2x3.fill")
                    .font(.headline).foregroundStyle(.white).padding(.horizontal, 12).frame(height: 32)
                    .background(Color.peggyFill.gradient, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(ShelfPort(shelf: shelf, tray: shelf.current.id, items: shelf.chosen, click: { shelf.notice = "按住并拖到目标窗口" }))
                    .opacity(shelf.chosen.isEmpty ? 0.4 : 1)
            }
        }.padding(16).frame(minWidth: 460, minHeight: 310)
            .background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
            .alert("重命名托盘", isPresented: $rename) {
                TextField("名称", text: $name)
                Button("保存") { if !name.trimmingCharacters(in: .whitespaces).isEmpty { shelf.trays[shelf.active].name = String(name.prefix(24)) } }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("只移除引用，原文件不会被删除", isPresented: $clearing) {
                Button("清空当前托盘", role: .destructive) { shelf.remove(Set(shelf.current.entries.map(\.id)), from: shelf.current.id) }
            }
    }
}

// Peggy content provides a copy on demand. A drag that is never started does not render a bitmap.
struct ShelfSend: NSViewRepresentable {
    let build: () -> [NSPasteboardWriting]
    let send: ([NSPasteboardWriting]) -> Void

    func makeNSView(context: Context) -> TransferButton {
        let button = TransferButton()
        button.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: "放入文件中转")
        button.isBordered = false
        button.hint = "点击放入文件中转，或拖到托盘"
        return button
    }
    func updateNSView(_ view: TransferButton, context: Context) {
        view.build = build
        view.send = send
    }
}

final class TransferButton: HintButton, NSDraggingSource {
    var build: () -> [NSPasteboardWriting] = { [] }
    var send: ([NSPasteboardWriting]) -> Void = { _ in }
    private var start: CGPoint?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseUp(with event: NSEvent) {
        defer { start = nil }
        guard start != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        let data = build()
        if !data.isEmpty { send(data) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) >= 4 else { return }
        self.start = nil
        let data = build()
        guard !data.isEmpty else { return }
        let items = data.map { writer in
            let item = NSDraggingItem(pasteboardWriter: writer)
            item.setDraggingFrame(bounds, contents: image)
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}
