import SwiftUI
import PeggyCore

struct Hook: Identifiable, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    let url: URL
    let name: String
    let appName: String
    let icon: NSImage
    let folder: URL?
    let action: HookAction
    let id: String

    static func screenshot(_ action: ShotAction) -> Hook {
        Hook(id: action.rawValue, name: action.title, symbol: action.symbol)
    }
    var shotAction: ShotAction? { ShotAction(rawValue: id) }
    static let canvas = Hook(id: "canvas", name: "画板", symbol: "rectangle.on.rectangle")
    static let translate = Hook(id: "translation", name: "划词翻译", symbol: "character.bubble")
    static let typeTranslation = Hook(id: "inputTranslation", name: "输入翻译", symbol: "keyboard")
    var isTranslation: Bool { self == .translate || self == .typeTranslation }
    var toolTint: Color { Peg.owner(id)?.tint ?? .peggyFill }
    var displaySymbol: String? {
        if isTodo { return "checklist" }
        if isClipboard { return "doc.on.clipboard" }
        return toolSymbol
    }
    var toolSymbol: String? {
        if self == .qr { return "qrcode" }
        if self == .json { return "curlybraces" }
        if self == .diff { return "rectangle.split.2x1" }
        if self == .scratch { return "square.and.pencil" }
        if self == .awake { return "cup.and.saucer" }
        if self == .shelf { return "tray.full" }
        if self == .translate { return "character.bubble" }
        if self == .typeTranslation { return "keyboard" }
        return self == .canvas ? "rectangle.on.rectangle" : shotAction?.symbol
    }
    static let todo = Hook(id: "todo", name: "待办", symbol: "checklist")
    static let qr = Hook(id: "qr", name: "二维码", symbol: "qrcode")
    static let json = Hook(id: "json", name: "JSON 工具", symbol: "curlybraces")
    static let diff = Hook(id: "diff", name: "文本对比", symbol: "rectangle.split.2x1")
    static let scratch = Hook(id: "scratch", name: "草稿纸", symbol: "square.and.pencil")
    static let awake = Hook(id: "awake", name: "防休眠", symbol: "cup.and.saucer")
    static let shelf = Hook(id: "shelf", name: "文件中转", symbol: "tray.full")
    static let clipboard = Hook(id: "clipboard", name: "剪贴板", symbol: "doc.on.clipboard")
    var isClipboard: Bool { id == "clipboard" }
    var isWidget: Bool { isTodo || isClipboard || self == .shelf }
    var isTodo: Bool { id == "todo" }

    private init(id: String, name: String, symbol: String) {
        self.id = id
        self.name = name
        appName = name
        url = URL(string: "peggy:" + id)!
        action = .open
        folder = nil
        icon = NSImage(systemSymbolName: symbol, accessibilityDescription: name)!
    }

    init(_ url: URL) { self.init(url, action: nil) }

    init(_ url: URL, action requested: HookAction?, folder: URL? = nil) {
        self.url = url
        let options = HookAction.options(for: url)
        let primary: HookAction = options.contains(.newSticky) ? .newSticky : .open
        action = requested.flatMap { options.contains($0) ? $0 : nil } ?? primary
        self.folder = action == .terminalFolder ? folder?.standardizedFileURL : nil
        // Legacy path-only bindings keep invoking the primary action.
        if action == .terminalFolder {
            id = "action:terminalFolder:" + (self.folder?.path ?? "")
        } else {
            id = action == primary ? url.path : "action:" + action.rawValue + ":" + url.path
        }
        let bundle = url.pathExtension == "app" ? Bundle(url: url)?.localizedInfoDictionary : nil
        let display = bundle?["CFBundleDisplayName"] as? String ?? bundle?["CFBundleName"] as? String
            ?? FileManager.default.displayName(atPath: url.path)
        let app = display.hasSuffix(".app") ? String(display.dropLast(4)) : display
        appName = app
        if let folder = self.folder {
            name = "终端 · " + (folder.lastPathComponent.isEmpty ? "/" : folder.lastPathComponent)
        } else {
            name = action == .open ? (primary == .newSticky ? "打开" + app : app) : action.title
        }
        icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
    }

    @MainActor func configured() -> Hook? {
        guard action == .terminalFolder, folder == nil else { return self }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.prompt = "选择目录"
        picker.message = "在此目录打开终端"
        NSApp.activate()
        guard picker.runModal() == .OK, let selected = picker.url else { return nil }
        return Hook(url, action: action, folder: selected)
    }

    static func restore(_ key: String) -> Hook? {
        if let action = ShotAction(rawValue: key) { return .screenshot(action) }
        if key == translate.id { return .translate }
        if key == typeTranslation.id { return .typeTranslation }
        if key == "canvas" { return .canvas }
        if key == "qr" { return .qr }
        if key == "json" { return .json }
        if key == "diff" { return .diff }
        if key == "scratch" { return .scratch }
        if key == "awake" { return .awake }
        if key == "shelf" { return .shelf }
        if key == "clipboard" { return .clipboard }
        if key == "todo" { return .todo }
        if key.hasPrefix("/") { return Hook(URL(fileURLWithPath: key)) }
        let parts = key.split(separator: ":", maxSplits: 2)
        guard parts.count == 3, parts[0] == "action", let action = HookAction(rawValue: String(parts[1])),
              parts[2].hasPrefix("/") else { return nil }
        if action == .terminalFolder {
            return Hook(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                        action: action, folder: URL(fileURLWithPath: String(parts[2]), isDirectory: true))
        }
        return Hook(URL(fileURLWithPath: String(parts[2])), action: action)
    }
}

private struct SavedBoard: Codable {
    let slots: [String]
    let sizes: [Int: TileSize]
    let columns: Int
    let minimumRows: Int
}

@MainActor
final class Hooks: ObservableObject {
    private func sendToShelf(_ values: [NSPasteboardWriting]) {
        guard enabled(.shelf) else { managePegs(); return }
        shelf.receive(values)
    }
    lazy var recovery = SessionRecovery(hooks: self)
    lazy var json = recovery.watch(JSONWindow())
    lazy var diff = recovery.watch(DiffWindow())
    lazy var scratch: Scratchpad = {
        let pad = Scratchpad()
        pad.json = { [weak self] text in self?.send(text, to: .json, from: "草稿纸") }
        pad.compare = { [weak self] text in self?.send(text, to: .compare, from: "草稿纸") }
        return recovery.watch(pad)
    }()
    lazy var awake = Awake(defaults)
    lazy var shelf = FileShelf(defaults)
    lazy var translator = Translator(defaults: defaults) { [weak self] in self?.history.store }
    lazy var canvas: ShotBoard = {
        let board = ShotBoard(testing: ProcessInfo.processInfo.arguments.contains("--smoke-test"))
        board.shelve = { [weak self] in self?.sendToShelf($0) }
        board.sendImage = { [weak self] in self?.send($0, to: $1) }
        return board
    }()
    lazy var screenshot: Screenshot = {
        let capture = Screenshot(defaults: defaults) { [unowned self] in self.canvas }
        capture.allowed = { [weak self] in self?.enabled($0) == true }
        capture.shelve = { [weak self] in self?.sendToShelf($0) }
        capture.reader.sendText = { [weak self] in self?.send($0, to: $1, from: "取字") }
        return capture
    }()
    lazy var history: ClipHistory = {
        let history = ClipHistory(ClipStore(defaults))
        history.shelve = { [weak self] in self?.sendToShelf($0) }
        history.sendImage = { [weak self] in self?.send($0, to: $1) }
        history.sendText = { [weak self] in self?.send($0, to: $1, from: "剪贴板") }
        return history
    }()
    lazy var todos = TodoStore(defaults)
    var quickAdd: () -> Void = {}
    @Published private(set) var layout: SlotLayout<Hook>
    @Published private(set) var editor: UUID?
    var items: [Hook] { layout.slots.compactMap { $0 } }
    @Published private(set) var quickIDs: Set<String>?
    var quickItems: [Hook] {
        let items = items.filter { allows($0.id) }
        guard let quickIDs else { return Array(items.prefix(4)) }
        return items.filter { quickIDs.contains($0.id) }
    }

    func setQuick(_ hook: Hook, enabled: Bool) {
        var ids = quickIDs ?? Set(quickItems.map(\.id))
        if enabled { ids.insert(hook.id) } else { ids.remove(hook.id) }
        quickIDs = ids
        defaults.set(ids.sorted(), forKey: "quickIDs")
    }

    func restoreQuick(_ ids: Set<String>?) {
        quickIDs = ids
        defaults.set(ids?.sorted(), forKey: "quickIDs")
    }

    func useFirstFour() {
        quickIDs = nil
        defaults.removeObject(forKey: "quickIDs")
    }

    @Published var shortcutTitles: [String: String] = [:]
    @Published var notice: String?
    let defaults: UserDefaults
    @Published var disabledPegs: Set<String>
    var availabilityChanged: (Peg) -> Void = { _ in }
    var managePegs: () -> Void = {}
    private var clearNotice: Task<Void, Never>?

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        disabledPegs = Set(defaults.stringArray(forKey: "disabledPegs.v1") ?? [])
        quickIDs = defaults.stringArray(forKey: "quickIDs").map { Set($0) }
        if let data = defaults.data(forKey: "board.v2"),
           let saved = try? JSONDecoder().decode(SavedBoard.self, from: data) {
            layout = SlotLayout(saved.slots.map(Hook.restore), sizes: saved.sizes,
                                columns: saved.columns, minimumRows: saved.minimumRows)
            return
        }
        let paths = defaults.stringArray(forKey: "hooks") ?? [
            "/System/Library/CoreServices/Finder.app", "/System/Applications/Stickies.app",
            "/Applications/Safari.app", "/System/Applications/Calculator.app"
        ]
        // Existing ordered arrays load unchanged. An empty string represents a free cell.
        let widths = defaults.array(forKey: "wideHooks") as? [String] ?? []
        let wide = Set(widths)
        let sizes = Dictionary(uniqueKeysWithValues: paths.indices.filter { wide.contains(paths[$0]) }.map { ($0, TileSize.wide) })
        layout = SlotLayout(paths.map { $0.isEmpty ? nil : Hook(URL(fileURLWithPath: $0)) }, sizes: sizes)
    }

    func begin(_ id: UUID) -> Bool {
        guard editor == nil else { return false }
        editor = id
        return true
    }

    func finish(_ id: UUID, saving draft: SlotLayout<Hook>?) {
        guard editor == id else { return }
        if let draft { save(draft) }
        editor = nil
    }

    func add(_ urls: [URL]) {
        guard editor == nil else { return }
        var next = layout
        next.insert(urls.filter(\.isFileURL).map(Hook.init))
        save(next)
    }

    func remove(_ hook: Hook) {
        guard editor == nil, let index = layout.slots.firstIndex(of: hook) else { return }
        var next = layout
        next.remove(at: index)
        save(next)
    }

    func save(_ next: SlotLayout<Hook>) {
        guard layout != next else { return }
        layout = next
        if let quickIDs {
            let remaining = quickIDs.intersection(items.map(\.id))
            if remaining != quickIDs {
                self.quickIDs = remaining
                defaults.set(remaining.sorted(), forKey: "quickIDs")
            }
        }
        let saved = SavedBoard(slots: next.slots.map { $0?.id ?? "" }, sizes: next.sizes,
                               columns: next.columns, minimumRows: next.minimumRows)
        defaults.set(try? JSONEncoder().encode(saved), forKey: "board.v2")
    }

    func addAction(_ hook: Hook) {
        guard editor == nil, let hook = hook.configured() else { return }
        var next = layout
        next.insert([hook])
        save(next)
    }

    private var running = Set<String>()
    func launch(_ hook: Hook) {
        guard allows(hook.id) else { return }
        if hook == .qr { screenshot.qr.open(); return }
        if hook == .json { json.open(); return }
        if hook == .diff { diff.open(); return }
        if hook == .scratch { scratch.open(); return }
        if hook == .awake { awake.toggle(); return }
        if hook == .shelf { shelf.open(); return }
        if hook.isTranslation { translator.start(input: hook == .typeTranslation); return }
        if hook == .canvas { canvas.open(); return }
        if let action = hook.shotAction { screenshot.start(action); return }
        if hook.isClipboard { history.open(); return }
        if hook.isTodo { quickAdd(); return }
        guard let hook = hook.configured(), running.insert(hook.id).inserted else { return }
        Task { [self] in
            defer { running.remove(hook.id) }
            if let message = await hook.action.perform(hook.url, folder: hook.folder) {
                notice = message
                clearNotice?.cancel()
                clearNotice = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    self?.notice = nil
                }
            }
        }
    }
}

final class PinState: ObservableObject {
    @Published var value = false
    @Published var screenSize = CGSize.zero
    @Published var libraryOnRight = false
}

struct BoardView: View {
    static let cornerRadius: CGFloat = 20
    @ObservedObject var hooks: Hooks
    @ObservedObject var pin: PinState
    let todoFocus: (Bool) -> Void
    let togglePin: () -> Void
    @ObservedObject var editor: BoardEditor
    let begin: () -> Void
    let finish: (Bool) -> Void
    let choose: (Int?) -> Void
    let settings: () -> Void
    let close: () -> Void
    @State private var targeting = false
    private var libraryOnRight: Bool { pin.libraryOnRight }
    private var metrics: BoardMetrics {
        BoardMetrics(editor.edit?.draft ?? hooks.layout, screen: pin.screenSize,
                     editing: editor.active, library: editor.libraryOpen)
    }
    private let ink = Color.peggyInk
    private var accent: Color { .peggyAccent }

    private var library: some View {
        HookLibrary(hooks: hooks, editor: editor, choose: choose, accent: accent)
    }

    var body: some View {
        HStack(spacing: 0) {
            if editor.libraryOpen && !libraryOnRight { library }
            board.frame(width: metrics.width)
            if editor.libraryOpen && libraryOnRight { library }
        }
        .foregroundStyle(ink).buttonStyle(.plain)
        .background { BoardFinish() }.tint(Color.peggyAccent)
        .overlay(RoundedRectangle(cornerRadius: Self.cornerRadius).strokeBorder(Color.rim.opacity(0.65), lineWidth: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .circular))
    }

    private var board: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                PeggyMark()
                Text("Peggy").font(.system(size: 19, weight: .bold, design: .rounded))
                Spacer(minLength: 4)
                if let edit = editor.edit {
                    Button { editor.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 22, height: 26) }
                        .actionHint("撤销 ⌘Z").disabled(!edit.canUndo)
                    Button { editor.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 22, height: 26) }
                        .actionHint("重做 ⇧⌘Z").disabled(!edit.canRedo)
                    Button { finish(false) } label: { Text("取消").padding(.horizontal, 7).frame(height: 26) }
                        .actionHint("放弃布局修改")
                    Button { finish(true) } label: { Text("完成").padding(.horizontal, 12).frame(height: 26) }
                        .buttonStyle(PeggyButtonStyle(kind: .primary)).actionHint("保存布局")
                } else {
                    HStack(spacing: 3) {
                        Button(action: WindowList.show) {
                            Image(systemName: "macwindow.on.rectangle").frame(width: 30, height: 26)
                        }.actionHint("已打开的窗口")
                        Button(action: begin) { Image(systemName: "square.and.pencil").frame(width: 30, height: 26) }
                            .actionHint("编辑布局").disabled(hooks.editor != nil)
                        Button(action: togglePin) {
                            Image(systemName: pin.value ? "pin.fill" : "pin")
                                .foregroundStyle(pin.value ? accent : ink).frame(width: 30, height: 26)
                        }.buttonStyle(PeggyButtonStyle(selected: pin.value)).actionHint(pin.value ? "取消固定" : "固定到当前屏幕")
                    }.padding(.horizontal, 4)
                        .background(Color.tile.opacity(0.54), in: Capsule())
                    Button(action: settings) { Image(systemName: "gearshape").frame(width: 26, height: 26) }.actionHint("停靠与触边设置")
                    Button(action: close) { Image(systemName: "xmark").frame(width: 24, height: 26) }.actionHint("收起")
                }
            }.font(.system(size: 14, weight: .medium)).buttonStyle(PeggyButtonStyle())
            BoardGrid(editor: editor, hooks: hooks, todoFocus: todoFocus, begin: begin, accent: accent, metrics: metrics)
            if let edit = editor.edit {
                BoardTools(editor: editor, draft: edit.draft, accent: accent)
            } else {
                Button {
                    if hooks.notice == HookAction.permissionMessage {
                        AccessibilityAccess.show()
                        return
                    }
                    begin()
                    if editor.active { editor.openLibrary(at: nil) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: hooks.notice == HookAction.permissionMessage ? "hand.raised" : "plus.circle.fill")
                            .foregroundStyle(accent).font(.system(size: 15))
                        Text(hooks.editor != nil ? "正在另一块屏幕编辑" : hooks.notice ?? (targeting ? "松开添加挂钩" : "添加挂件"))
                            .font(.system(size: 13, weight: .semibold))
                        if hooks.editor == nil && hooks.notice == nil && !targeting {
                            Text("或拖入应用、文件和文件夹").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 38)
                    .background(targeting ? accent.opacity(0.16) : Color.tile.opacity(0.45), in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(accent.opacity(targeting ? 1 : 0.32), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }.buttonStyle(PeggyButtonStyle(kind: .shortcut)).actionHint(hooks.notice ?? "打开挂件库").disabled(hooks.editor != nil)
            }
        }
        .padding(16)
        .modifier(LayoutActivation(editing: editor.active))
        .background {
            BoardDots()
                .padding(.top, 44)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard hooks.editor == nil, urls.contains(where: { $0.isFileURL }) else { return false }
            hooks.add(urls)
            return true
        } isTargeted: { targeting = $0 }
    }
}

// The scroll view inside the hosting view handles its own activation clicks.
private struct LayoutActivation: ViewModifier {
    let editing: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.allowsWindowActivationEvents(editing ? true : nil)
        } else {
            content
        }
    }
}
