import SwiftUI
import PeggyCore
import UniformTypeIdentifiers

private var ember: Color { .peggyAccent }
private let cocoa = Color.peggyInk
private let ivory = Color.paper

private struct ClipIcon: View {
    let item: Clip
    let store: ClipStore

    @ViewBuilder var body: some View {
        switch item.kind {
        case .color:
            let hex = item.text.dropFirst()
            let digits = hex.count == 3 ? hex.map { "\($0)\($0)" }.joined() : String(hex.prefix(6))
            let rgb = Int(digits, radix: 16) ?? 0
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(red: Double(rgb >> 16)/255, green: Double(rgb >> 8 & 255)/255, blue: Double(rgb & 255)/255))
                .frame(width: 20, height: 20)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.black.opacity(0.1)))
        case .image:
            if let thumb = store.image(item) { Image(nsImage: thumb).resizable().scaledToFit() }
            else { Image(systemName: "photo") }
        case .text: Image(systemName: "text.alignleft")
        case .link: Image(systemName: "link").foregroundStyle(.blue)
        case .files: Image(systemName: "doc.fill").foregroundStyle(.blue)
        }
    }
}

private struct ClipLabel: View {
    let item: Clip
    let store: ClipStore
    var compact = false
    var body: some View {
        HStack(spacing: compact ? 5 : 9) {
            ClipIcon(item: item, store: store)
                .frame(width: compact ? 22 : item.kind == .image ? 56 : 25, height: compact ? 22 : item.kind == .image ? 34 : 24)
            Text(verbatim: String(item.text.prefix(256)).trimmingCharacters(in: .whitespacesAndNewlines))
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
        .onDrag {
            if let file = item.files.first { return NSItemProvider(object: file as NSURL) }
            if item.kind == .image, let raw = store.writers(item).first as? NSPasteboardItem,
               let data = raw.data(forType: item.format == "png" ? .png : .tiff) {
                return NSItemProvider(item: data as NSData, typeIdentifier: item.format == "png" ? UTType.png.identifier : UTType.tiff.identifier)
            }
            return NSItemProvider(object: item.text as NSString)
        }
    }
}

struct ClipTile: View {
    @ObservedObject var store: ClipStore
    let history: ClipHistory
    let size: TileSize
    var preview = false
    var open: () -> Void
    private var compact: Bool { size.rows == 1 || size.columns == 1 }
    private var narrow: Bool { size.columns == 2 }
    var body: some View {
        Group {
            if compact {
                Button(action: open) {
                    VStack(spacing: 5) {
                        Image(systemName: "doc.on.clipboard").font(.system(size: 21, weight: .medium)).foregroundStyle(Peg.clipboard.symbolTint)
                        Text("剪贴板").font(.system(size: 12, weight: .medium))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Button(action: open) {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.clipboard").foregroundStyle(Peg.clipboard.symbolTint)
                            Text("剪贴板").font(.system(size: 14, weight: .semibold))
                            Spacer(minLength: 0)
                            if store.accessDenied {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ember)
                            } else if !store.policy.recording {
                                if !narrow { Text(store.items.isEmpty ? "未开启" : "已暂停").font(.caption).foregroundStyle(.secondary) }
                                Image(systemName: "pause.circle").foregroundStyle(.secondary)
                            }
                            Image(systemName: "magnifyingglass")
                        }.frame(height: 23).contentShape(Rectangle())
                    }.actionHint("打开剪贴板历史")
                    if store.items.isEmpty && !store.policy.recording && !preview {
                        VStack(spacing: 7) {
                            Text("只在本机保存新复制的内容").font(.caption).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button { store.record(true) } label: {
                                Text("开启记录").fontWeight(.medium).foregroundStyle(Color.onAccent)
                                    .padding(.horizontal, 14).frame(height: 26).background(ember, in: Capsule())
                            }.actionHint("从现在开始记录，可在剪贴板设置中暂停或排除应用")
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if store.policy.hidden || store.items.isEmpty {
                        Button(action: open) {
                            Text(store.accessDenied ? "系统已阻止读取" : store.policy.hidden ? "预览已隐藏" :
                                 store.policy.recording ? "正在记录，请复制一条新内容" : "点击设置剪贴板记录")
                                .multilineTextAlignment(.center).foregroundStyle(ember)
                                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                        }
                    } else {
                        ForEach(Array(store.ordered.prefix(preview ? 5 : (narrow ? 2 : 3) + max(0, size.rows - 2) * 3))) { item in
                            Button {
                                if preview { open() } else { history.choose(item, board: true) }
                            } label: {
                                ClipLabel(item: item, store: store, compact: true).frame(height: 26)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    Button(action: open) {
                        HStack {
                            Text(preview ? "点击打开历史" : store.items.isEmpty ? "历史与设置" : "查看全部").lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right")
                        }.font(.caption).foregroundStyle(ember).contentShape(Rectangle())
                    }
                }.padding(.horizontal, 11).padding(.vertical, 9)
            }
        }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(cocoa)
            .background(ivory, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.rim.opacity(0.9)))
    }
}

struct ClipHistoryView: View {
    @ObservedObject var history: ClipHistory
    @ObservedObject var store: ClipStore
    @FocusState private var searching: Bool
    @State private var hover: UUID?

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 19, weight: .semibold)).foregroundStyle(ember)
                    Text(history.settings ? "剪贴板设置" : "剪贴板").font(.system(size: 18, weight: .bold))
                    if history.settings || history.grouping != nil { Spacer() }
                }.frame(height: 31).overlay(PanelDragArea())
                if !history.settings && history.grouping == nil {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索剪贴板", text: $history.query).textFieldStyle(.plain).focused($searching)
                        if !history.query.isEmpty { Button { history.query = "" } label: { Image(systemName: "xmark.circle.fill") }.actionHint("清空搜索") }
                    }.padding(.horizontal, 10).frame(height: 31)
                        .background(Color.tile.opacity(0.8), in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(searching ? ember.opacity(0.5) : cocoa.opacity(0.11)))
                }
                if history.grouping == nil {
                    Button {
                        history.confirmingClear = false
                        history.settings.toggle()
                    } label: { Image(systemName: history.settings ? "arrow.backward" : "gearshape").frame(width: 24, height: 28) }
                    .actionHint(history.settings ? "返回历史" : "剪贴板设置")
                }
                Button(action: history.close) { Image(systemName: "xmark").frame(width: 22, height: 28) }.actionHint("关闭")
            }.font(.system(size: 15))
            if history.settings { ClipPreferences(store: store, history: history) }
            else if let item = history.grouping { groupEditor(item) }
            else {
                tabs
                if store.accessDenied {
                    Label("系统已拒绝读取。请在系统设置中允许 Peggy 从其他应用粘贴，然后重新复制。", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(ember)
                } else if !store.policy.recording && !store.items.isEmpty {
                    HStack {
                        Label("记录已暂停", systemImage: "pause.circle")
                        Spacer()
                        Button("恢复记录") { store.record(true) }.foregroundStyle(ember)
                    }.font(.caption)
                }
                if history.tab == .favorites && !history.groups.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach([""] + history.groups, id: \.self) { group in
                                Button(group.isEmpty ? "全部分组" : group) {
                                    history.group = group
                                    history.selected = nil
                                }.foregroundStyle(history.group == group ? ember : cocoa)
                            }
                        }
                    }.frame(height: 18)
                }
                content
                Divider()
                footer
            }
        }
        .padding(16).frame(minWidth: ClipPanel.minimum.width, maxWidth: .infinity,
                           minHeight: ClipPanel.minimum.height, maxHeight: .infinity, alignment: .top)
        .font(.system(size: 13)).foregroundStyle(cocoa).buttonStyle(.plain).tint(ember)
        .background(LinearGradient(colors: [ivory, Color.paired(0xFAF0E6, 0x202023)], startPoint: .top, endPoint: .bottom))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.rim.opacity(0.85)))
        .clipShape(RoundedRectangle(cornerRadius: 18)).tint(Color.peggyAccent)
        .onAppear { searching = !history.settings }
        .onChange(of: history.settings) { _, active in searching = !active }
        .onChange(of: searching) { _, active in if active { history.listFocused = false } }
        .onChange(of: store.revision) { _, _ in history.refreshIfEmpty() }
    }

    private var tabs: some View {
        HStack(spacing: 3) {
            ForEach(ClipTab.allCases, id: \.self) { tab in
                Button { history.tab = tab } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                        Text(tab.rawValue)
                        if tab == .queue && !store.queue.isEmpty { Text("\(store.queue.count)").font(.caption) }
                    }.fontWeight(history.tab == tab ? .semibold : .regular)
                        .frame(maxWidth: .infinity).frame(height: 29)
                        .foregroundStyle(history.tab == tab ? ember : cocoa)
                        .background(history.tab == tab ? ember.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }.actionHint("显示" + tab.rawValue)
            }
        }.padding(3).background(Color.tile.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var content: some View {
        let rows = history.results
        let active = rows.first { $0.id == history.selected } ?? rows.first
        if store.items.isEmpty && !store.policy.recording {
            VStack(spacing: 12) {
                Image(systemName: "lock.doc").font(.system(size: 32)).foregroundStyle(ember)
                Text("在这台 Mac 上记录剪贴板").font(.headline)
                Text("只记录开启后复制的内容，跳过带敏感标记的项目。\n文本和文件路径默认保留 30 天，图片 7 天。").multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("开启记录") { store.record(true) }.buttonStyle(.borderedProminent)
                Button("先设置排除的应用") { history.settings = true }.foregroundStyle(ember)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let active, history.preview {
            VStack {
                HStack {
                    Button("‹ 返回列表") { history.preview = false }.foregroundStyle(ember)
                    Spacer()
                    Button("仅复制") { history.choose(active, copyOnly: true) }
                }
                if active.kind == .image, let image = store.image(active, large: true) {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    ScrollView {
                        Text(verbatim: active.files.isEmpty ? active.text : active.files.map(\.path).joined(separator: "\n"))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.tile, in: RoundedRectangle(cornerRadius: 10))
        } else if rows.isEmpty {
            Text(!history.query.isEmpty ? "没有匹配的记录" : history.tab == .queue ? "右键记录即可加入队列" :
                    history.tab == .favorites ? "点击星标收藏常用内容" : "这里还没有记录")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                            row(item, index: index, active: active?.id == item.id).id(item.id)
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize)
                    .onChange(of: active?.id) { _, id in if let id { scroll.scrollTo(id) } }
            }
        }
    }

    private func age(_ date: Date) -> String {
        let minutes = Int(Date().timeIntervalSince(date) / 60)
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes) 分钟前" }
        if minutes < 1440 { return "\(minutes / 60) 小时前" }
        return date.formatted(.dateTime.month(.defaultDigits).day())
    }

    private func row(_ item: Clip, index: Int, active: Bool) -> some View {
        let show = active || hover == item.id
        return HStack(spacing: 6) {
            Button { history.choose(item) } label: {
                HStack(spacing: 8) {
                    Text("\(index + 1)").monospacedDigit().font(.caption).frame(width: 25).foregroundStyle(.secondary)
                    ClipLabel(item: item, store: store)
                }.frame(height: item.kind == .image ? 43 : 36).contentShape(Rectangle())
            }
            if history.tab == .queue {
                Button { store.moveUp(item.id) } label: { Image(systemName: "arrow.up") }.actionHint("上移").disabled(index == 0)
                Button { store.enqueue(item.id) } label: { Image(systemName: "minus.circle") }.actionHint("移出队列")
            } else {
                if !item.group.isEmpty { Text(item.group).font(.caption).lineLimit(1).frame(maxWidth: 75) }
                if show || item.favorite {
                    Button { store.update(item.id) { $0.favorite.toggle() } } label: {
                        Image(systemName: item.favorite ? "star.fill" : "star").foregroundStyle(item.favorite ? ember : cocoa)
                    }.actionHint(item.favorite ? "取消收藏" : "收藏")
                }
                if show || item.pinned {
                    Button { store.update(item.id) { $0.pinned.toggle() } } label: {
                        Image(systemName: item.pinned ? "pin.fill" : "pin").foregroundStyle(item.pinned ? ember : cocoa)
                    }.actionHint(item.pinned ? "取消置顶" : "置顶，下次打开生效")
                }
            }
            if show {
                ShelfSend(build: { store.writers(item) }, send: { writers in
                    history.close()
                    history.shelve?(writers)
                }).frame(width: 22, height: 22)
                Button { history.selected = item.id; history.preview = true } label: { Image(systemName: "eye") }.actionHint("预览")
                Button { history.choose(item, copyOnly: true) } label: { Image(systemName: "doc.on.doc") }.actionHint("仅复制")
                Menu { actions(item) } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().actionHint("更多操作")
            }
            Text(age(item.date)).font(.caption).foregroundStyle(.secondary).frame(width: 68, alignment: .trailing).lineLimit(1)
        }.padding(.horizontal, 8)
            .background(active ? ember.opacity(0.085) : hover == item.id ? Color.tile.opacity(0.72) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(active ? ember.opacity(0.7) : .clear))
            .overlay(alignment: .bottom) { if !show { Divider().padding(.horizontal, 8) } }
            .onHover { inside in hover = inside ? item.id : nil }
            .contextMenu { actions(item) }
    }

    @ViewBuilder private func actions(_ item: Clip) -> some View {
        Button("放入文件中转") {
            let writers = store.writers(item)
            guard !writers.isEmpty else { store.message("原内容不可用"); return }
            history.close()
            history.shelve?(writers)
        }
        Button("预览") { history.selected = item.id; history.preview = true }
        Button("仅复制") { history.choose(item, copyOnly: true) }
        if item.kind == .image {
            ForEach(ImageAction.allCases.filter { $0 != .shelf }, id: \.self) { action in
                Button(action.rawValue) {
                    guard let image = store.originalImage(item) else { store.message("原图不可用"); return }
                    history.close()
                    history.sendImage(image, action)
                }
            }
        }
        if item.isText {
            ForEach(TextAction.allCases, id: \.self) { action in
                Button(action.rawValue) {
                    history.close()
                    history.sendText(item.text, action)
                }
            }
            Button("复制为纯文本") { history.choose(item, copyOnly: true, plain: true) }
            if history.pasteName != nil {
                Button("粘贴为纯文本") { history.choose(item, plain: true) }
            }
        }
        if item.kind == .link, let url = URL(string: item.text) { Button("在浏览器中打开") { NSWorkspace.shared.open(url) } }
        Divider()
        Button("收藏并分组…") { history.groupName = item.group; history.grouping = item }
        Button(store.queue.contains(item.id) ? "移出队列" : "加入队列") { store.enqueue(item.id) }
        Divider()
        Button("删除记录", role: .destructive) { store.remove([item.id]) }
    }

    private func groupEditor(_ item: Clip) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("收藏并分组").font(.headline)
            ClipLabel(item: item, store: store).frame(height: 40)
            TextField("分组名称，留空则不分组", text: $history.groupName).textFieldStyle(.roundedBorder).onSubmit(history.assignGroup)
            Picker("已有分组", selection: $history.groupName) {
                Text("未分组").tag("")
                ForEach(history.groups, id: \.self) { Text($0).tag($0) }
                if !history.groupName.isEmpty && !history.groups.contains(history.groupName) { Text(history.groupName).tag(history.groupName) }
            }
            HStack {
                Spacer()
                Button("取消") { history.grouping = nil }
                Button("保存", action: history.assignGroup).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let notice = store.notice { Text(notice).foregroundStyle(ember) }
            else if history.revision != store.revision {
                Button("有新记录，刷新") { history.refresh() }.foregroundStyle(ember)
            } else if history.tab == .queue && !store.queue.isEmpty {
                Button("粘贴下一条") { history.pasteNext() }.foregroundStyle(ember)
                Button("退出队列") { store.endQueue() }
            } else if store.accessDenied { Text("读取受限").foregroundStyle(ember) }
            else if store.items.isEmpty { Text(store.policy.recording ? "正在记录 · 仅保存在本机" : "尚未开启记录") }
            else { Text("↑ ↓  选择     空格  预览") }
            Spacer()
            if history.results.isEmpty { EmptyView() }
            else if let name = history.pasteName { Text("↩ 粘贴到 \(name)   ⌘C 仅复制") }
            else { Text("↩ 复制") }
            Text("Esc 关闭")
        }.font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).frame(height: 18)
    }
}
