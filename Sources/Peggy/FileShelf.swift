import SwiftUI
import Quartz
import PeggyCore

struct ShelfEntry: Identifiable, Codable {
    var id = UUID()
    let url: URL
    var available: Bool { FileManager.default.fileExists(atPath: url.path) }
}

struct ShelfTray: Identifiable, Codable {
    var id = UUID()
    var name: String
    var entries = [ShelfEntry]()
    var keep = false
}

enum ShelfArchive {
    // Stage copies to disambiguate identical names without renaming any source.
    static func pack(_ urls: [URL], to target: URL) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = work.appendingPathComponent("Files")
        let archive = work.appendingPathComponent("bundle.zip")
        guard !urls.isEmpty, !fm.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        for url in urls {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard url.isFileURL, path != "/", !work.resolvingSymlinksInPath().path.hasPrefix(path + "/"),
                  !target.resolvingSymlinksInPath().path.hasPrefix(path + "/") else { throw CocoaError(.fileWriteInvalidFileName) }
            var dest = folder.appendingPathComponent(url.lastPathComponent)
            var n = 1
            while fm.fileExists(atPath: dest.path) {
                n += 1
                let suffix = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
                dest = folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent + " (\(n))" + suffix)
            }
            try fm.copyItem(at: url, to: dest)
        }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--norsrc", folder.path, archive.path]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        try fm.copyItem(at: archive, to: target)
    }
}

@MainActor
final class FileShelf: NSObject, ObservableObject, NSWindowDelegate {
    private let defaults: UserDefaults
    private let root: URL
    @Published var trays: [ShelfTray] { didSet { save() } }
    @Published var active = 0 { didSet { selected.removeAll(); notice = ""; save() } }
    @Published var selected = Set<UUID>()
    @Published var notice = ""
    @Published private(set) var recoveryIssue = false
    @Published var restore: Bool {
        didSet {
            defaults.set(restore, forKey: "shelf.restore")
            if !restore { recoveryIssue = false }
            save()
        }
    }
    @Published var shake: Bool { didSet { defaults.set(shake, forKey: "shelf.shake") } }
    @Published var edge: Bool { didSet { defaults.set(edge, forKey: "shelf.edge") } }
    @Published var packing = false
    private(set) var panel: NSPanel?
    private(set) var strip: NSPanel?
    private var preview: NSPanel?
    private var sharing: NSSharingServicePicker?
    var current: ShelfTray { trays[active] }
    var chosen: [ShelfEntry] { current.entries.filter { selected.isEmpty || selected.contains($0.id) } }
    init(_ defaults: UserDefaults, directory: URL? = nil) {
        self.defaults = defaults
        root = directory ?? LocalStorage.root.appending(path: "Shelf")
        restore = defaults.bool(forKey: "shelf.restore")
        shake = defaults.bool(forKey: "shelf.shake")
        edge = defaults.object(forKey: "shelf.edge") as? Bool ?? true
        func decoded(_ key: String) -> [ShelfTray]? {
            guard let data = defaults.data(forKey: key),
                  let saved = try? JSONDecoder().decode([ShelfTray].self, from: data),
                  !saved.isEmpty, Set(saved.map(\.id)).count == saved.count,
                  saved.allSatisfy({ Set($0.entries.map(\.id)).count == $0.entries.count }) else { return nil }
            return saved
        }
        let enabled = defaults.bool(forKey: "shelf.restore")
        let original = enabled ? decoded("shelf.trays") : nil
        let damaged = enabled && original == nil && defaults.object(forKey: "shelf.trays") != nil
        let saved = damaged ? decoded("shelf.recovered") : original
        trays = saved ?? [ShelfTray(name: "暂存")]
        let index = defaults.integer(forKey: damaged ? "shelf.recovered.active" : "shelf.active")
        active = saved?.indices.contains(index) == true ? index : 0
        recoveryIssue = damaged
        if damaged { notice = "旧托盘无法读取，已保留原记录" }
        super.init()
        let folder = root
        Task { [weak self] in
            let files = await Task.detached(priority: .utility) { LocalStorage.expired(in: folder) }.value
            _ = self?.clearExpired(files)
        }
    }

    func unused(_ files: [URL]) -> [URL] {
        guard !recoveryIssue else { return [] }
        let active = Set(trays.flatMap(\.entries).map { $0.url.deletingLastPathComponent().lastPathComponent })
        return files.filter { !active.contains($0.deletingLastPathComponent().lastPathComponent) }
    }

    func clearExpired(_ files: [URL]) -> Int {
        var count = 0
        for file in unused(files) where LocalStorage.disposable(file, in: root) {
            do {
                try FileManager.default.removeItem(at: file)
                count += 1
                _ = rmdir(file.deletingLastPathComponent().path)
            } catch { continue }
        }
        return count
    }
    private func save() {
        if restore {
            guard let encoded = try? JSONEncoder().encode(trays) else {
                notice = "无法保存托盘，已保留上次记录"
                return
            }
            defaults.set(encoded, forKey: recoveryIssue ? "shelf.recovered" : "shelf.trays")
            defaults.set(active, forKey: recoveryIssue ? "shelf.recovered.active" : "shelf.active")
        } else {
            for key in ["shelf.trays", "shelf.active", "shelf.recovered", "shelf.recovered.active"] {
                defaults.removeObject(forKey: key)
            }
        }
    }
    func newTray() {
        var number = trays.count + 1
        while trays.contains(where: { $0.name == "托盘 \(number)" }) { number += 1 }
        trays.append(ShelfTray(name: "托盘 \(number)"))
        active = trays.count - 1
    }
    func deleteEmpty() {
        guard current.entries.isEmpty, trays.count > 1 else { return }
        let i = active
        active = 0
        trays.remove(at: i)
    }
    func add(_ urls: [URL], to tray: UUID? = nil) {
        guard let i = trays.firstIndex(where: { $0.id == (tray ?? current.id) }) else { return }
        var paths = Set(trays[i].entries.map { $0.url.standardizedFileURL.path })
        let batch = urls.filter { $0.isFileURL && paths.insert($0.standardizedFileURL.path).inserted }
        trays[i].entries.append(contentsOf: batch.map { ShelfEntry(url: $0) })
        notice = batch.isEmpty ? "已在托盘中" : "已放入「\(trays[i].name)」 · \(batch.count) 项"
    }
    private func materialize(_ data: Data, name: String) throws -> URL {
        let dir = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let original = URL(fileURLWithPath: name)
        let file = dir.appendingPathComponent(original.deletingPathExtension().lastPathComponent + "-" + dir.lastPathComponent.prefix(6) + "." + original.pathExtension)
        do { try data.write(to: file, options: .atomic) }
        catch { _ = rmdir(dir.path); throw error }
        return file
    }
    @discardableResult func ingest(_ board: NSPasteboard, to tray: UUID? = nil) -> Bool {
        let target = tray ?? current.id
        guard trays.contains(where: { $0.id == target }) else { notice = "目标托盘已移除"; return false }
        var created = [URL]()
        func stage(_ data: Data, name: String) throws -> URL {
            let file = try materialize(data, name: name)
            created.append(file)
            return file
        }
        defer {
            // Only roll back copies made by this drop, never a supplied file URL.
            for file in created {
                try? FileManager.default.removeItem(at: file)
                _ = rmdir(file.deletingLastPathComponent().path)
            }
        }
        do {
            var urls = [URL]()
            for item in board.pasteboardItems ?? [] {
                if let str = item.string(forType: .fileURL), let url = URL(string: str), url.isFileURL {
                    urls.append(url)
                } else if let str = item.string(forType: .URL), let url = URL(string: str),
                          ["http","https"].contains(url.scheme?.lowercased() ?? "") {
                    let data = try PropertyListSerialization.data(fromPropertyList: ["URL": str], format: .xml, options: 0)
                    urls.append(try stage(data, name: "网页链接.webloc"))
                } else if let data = item.data(forType: .png) {
                    urls.append(try stage(data, name: "图片.png"))
                } else if let data = item.data(forType: .tiff) {
                    urls.append(try stage(data, name: "图片.tiff"))
                } else if let text = item.string(forType: .string), !text.isEmpty {
                    urls.append(try stage(Data(text.utf8), name: "文字.txt"))
                } else { notice = "包含无法接收的内容"; return false }
            }
            guard !urls.isEmpty else { notice = "没有可放入的内容"; return false }
            guard trays.contains(where: { $0.id == target }) else { notice = "目标托盘已移除"; return false }
            add(urls, to: target)
            created.removeAll()
            return true
        } catch { notice = "无法创建中转副本"; return false }
    }
    func receive(_ writers: [NSPasteboardWriting]) {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        if board.writeObjects(writers) { ingest(board) }
        open()
    }
    func remove(_ ids: Set<UUID>, from tray: UUID) {
        guard let i = trays.firstIndex(where: { $0.id == tray }) else { return }
        trays[i].entries.removeAll { ids.contains($0.id) }
        selected.subtract(ids)
        notice = "仅移除中转条目，原文件保留"
    }
    func finishDrag(_ ids: Set<UUID>, tray: UUID, operation: NSDragOperation) {
        guard operation == .copy, trays.first(where: { $0.id == tray })?.keep == false else { return }
        remove(ids, from: tray)
    }
    func valid(_ items: [ShelfEntry]) -> Bool {
        if let missing = items.first(where: { !$0.available }) {
            notice = "找不到「\(missing.url.lastPathComponent)」，请移除后重试"
            return false
        }
        return !items.isEmpty
    }
    func choose() {
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true
        dialog.allowsMultipleSelection = true
        let id = current.id
        dialog.begin { [weak self] result in
            if result == .OK { self?.add(dialog.urls, to: id) }
        }
    }
    func pack() {
        let items = chosen
        guard !packing, valid(items) else { return }
        let save = NSSavePanel()
        save.nameFieldStringValue = current.name + ".zip"
        save.allowedContentTypes = [.zip]
        save.begin { [weak self] result in
            guard let self, result == .OK, let url = save.url else { return }
            self.packing = true
            Task {
                defer { self.packing = false }
                do {
                    try await Task.detached(priority: .userInitiated) { try ShelfArchive.pack(items.map(\.url), to: url) }.value
                    self.notice = "已保存 " + url.lastPathComponent
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } catch { self.notice = "打包失败，请检查文件并另选空白路径" }
            }
        }
    }
    func share() {
        guard valid(chosen), let anchor = panel?.contentView else { return }
        sharing = NSSharingServicePicker(items: chosen.map(\.url))
        sharing?.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
    func inspect(_ entry: ShelfEntry) {
        guard valid([entry]) else { return }
        preview?.close()
        let win = ShelfPanel(contentRect: CGRect(x: 0, y: 0, width: 620, height: 450), styleMask: [.titled,.resizable,.closable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.title = entry.url.lastPathComponent
        win.peggyLabel = "文件预览"
        guard let bounds = win.contentView?.bounds, let view = QLPreviewView(frame: bounds, style: .normal) else {
            notice = "无法启动快速预览，请在访达中打开文件"
            return
        }
        view.previewItem = entry.url as NSURL
        win.contentView = view
        win.delegate = self
        win.shortcut = { [weak win] _ in win?.close() }
        preview = win
        win.prepareTool(.preview)
        win.recallPeggyWindow()
    }
    func open() {
        strip?.close()
        if panel == nil {
            let win = ShelfPanel(contentRect: CGRect(x: 0, y: 0, width: 496, height: 420), styleMask: [.titled,.closable,.resizable], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.title = "文件中转"
            win.peggyLabel = "文件中转"
            win.hidesOnDeactivate = false
            win.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
            win.delegate = self
            win.shortcut = { [weak self] code in
                guard let self else { return }
                if code == 53 { self.panel?.close() }
                else if let entry = self.chosen.first { self.inspect(entry) }
            }
            win.contentView = NSHostingView(rootView: ShelfList(shelf: self))
            win.prepareTool(.shelf)
            panel = win
        }
        panel?.recallPeggyWindow()
    }
    private var previousX: CGFloat?
    private var direction = 0
    private var turns = 0
    private var lastMotion = 0.0
    private var dragVersion = -1
    func dragged(_ point: CGPoint, atEdge: Bool, board: NSPasteboard = NSPasteboard(name: .drag)) -> Bool {
        guard panel == nil, strip == nil, shake || (edge && atEdge) else { return false }
        guard board.availableType(from: [.fileURL, .png, .tiff, .URL, .string]) != nil else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if board.changeCount != dragVersion || now - lastMotion > 0.45 {
            previousX = point.x
            turns = 0
            direction = 0
            dragVersion = board.changeCount
        }
        if let x = previousX, abs(point.x - x) > 32 {
            let next = point.x > x ? 1 : -1
            if direction != 0 && next != direction { turns += 1 }
            direction = next
            previousX = point.x
            lastMotion = now
        } else if direction == 0 { lastMotion = now }
        if (edge && atEdge) || (shake && turns >= 3) {
            compact(at: point)
            turns = 0
            return true
        }
        return false
    }
    func compact(at point: CGPoint) {
        if strip != nil { return }
        panel?.close()
        let win = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 278, height: 68), styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        win.level = .floating
        win.backgroundColor = .clear
        win.isOpaque = false
        win.hidesOnDeactivate = false
        win.isMovableByWindowBackground = true
        win.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = NSHostingView(rootView: ShelfStrip(shelf: self))
        if let a = NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame {
            win.setFrameOrigin(CGPoint(x: max(a.minX, min(point.x-139, a.maxX-278)), y: max(a.minY,min(point.y-34, a.maxY-68))))
        }
        strip = win
        win.orderFrontRegardless()
    }
    func closeWindows() {
        preview?.close()
        strip?.close()
        panel?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let win = notification.object as? NSPanel else { return }
        if win === panel { panel = nil }
        if win === strip { strip = nil }
        if win === preview { preview = nil }
        win.contentView = nil
    }
}

private final class ShelfPanel: TranslationWindow {
    var shortcut: ((UInt16) -> Void)?
    override func sendEvent(_ event: NSEvent) {
        if attachedSheet == nil, event.type == .keyDown, !(firstResponder is NSTextView), [49,53].contains(event.keyCode) {
            shortcut?(event.keyCode)
            return
        }
        super.sendEvent(event)
    }
}
