import SwiftUI
import PeggyCore
import ImageIO
import UniformTypeIdentifiers

private final class BoardWindow: NSWindow {
    weak var board: ShotBoard?
    var pasteImage: () -> Void = {}
    override func sendEvent(_ event: NSEvent) {
        // Catch drags in the margins outside the document as well as over cards.
        if attachedSheet == nil, let document = board?.document,
           document.handlePan(event) || document.handleMarquee(event) { return }
        super.sendEvent(event)
    }
    override func resignKey() {
        board?.document?.stopPanning()
        super.resignKey()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleToolKey(event) || handleEditingKey(event) { return true }
        guard attachedSheet == nil else { return false }
        if firstResponder is NSTextView { return super.performKeyEquivalent(with: event) }
        if let board, event.modifierFlags.intersection([.command, .option, .control]) == .command {
            switch event.charactersIgnoringModifiers {
            case "z", "Z": board.document?.undoLayout(redo: event.modifierFlags.contains(.shift)); return true
            case "a" where !event.modifierFlags.contains(.shift): board.document?.selectCards(); return true
            case "c" where board.selectedCount > 1 && !event.modifierFlags.contains(.shift):
                board.exportAll(save: false, selectedOnly: true); return true
            case "=", "+": board.stepZoom(1.25); return true
            case "-": board.stepZoom(0.8); return true
            case "0": board.document?.fitBoard(); return true
            case "1": board.document?.scaleBoard(to: 1); return true
            default: break
            }
        }
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers == "v" {
            pasteImage()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Local boards share one window and retain the full-resolution PNGs independently.
@MainActor
final class ShotBoard: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var files: [URL] = []
    private let root: URL
    private var directory: URL { catalog.current.map { root.appending(path: $0.uuidString) } ?? root }
    struct Page: Codable, Identifiable {
        let id: UUID?
        var name: String
    }
    struct Catalog: Codable {
        var pages = [Page(id: nil, name: "默认画板")]
        var current: UUID?
    }
    @Published private(set) var catalog = Catalog()
    var pageTitle: String { catalog.pages.first { $0.id == catalog.current }?.name ?? "画板" }
    private var catalogURL: URL { root.appending(path: "boards.json") }
    private var views: [URL: (CGFloat, CGPoint)] = [:]
    private struct Removal: Codable {
        var names: Set<String>
        var layout: [BoardCard]
        var marks: [BoardInk]
        var markOrder: [UUID]
    }
    private var removalURL: URL { directory.appending(path: "removed.json") }
    private var removal: Removal?
    private var clearedInkURL: URL { directory.appending(path: "cleared-ink.json") }
    @Published private(set) var clearedInk = [BoardInk]()
    private var inkIsLatest = false
    private var restoreInkFirst: Bool { !clearedInk.isEmpty && (inkIsLatest || removedCount == 0) }
    var canRestore: Bool { !clearedInk.isEmpty || removedCount > 0 }
    var recoveryTitle: String {
        restoreInkFirst ? "恢复清屏前的标注" : "恢复最近移除的 \(removedCount) 张图片"
    }
    @Published private(set) var removedCount = 0
    private let testing: Bool
    private(set) var window: NSWindow?
    @Published var notice: String?
    @Published private(set) var importing = false
    var shelve: ([NSPasteboardWriting]) -> Void = { _ in }
    var sendImage: (CGImage, ImageAction) -> Void = { _, _ in }

    @Published var selectedCount = 0

    func exportAll(save: Bool, selectedOnly: Bool = false, options: BoardExport = BoardExport()) {
        var options = options
        if save && options.format == .jpeg && options.background == .clear { options.background = .white }
        let title = selectedOnly ? "所选拼图" : "完整画板"
        guard let image = document?.composite(full: true, selectedOnly: selectedOnly, options: options) else {
            notice = "无法导出，请检查画板内容和原图是否可用"
            return
        }
        if !save {
            notice = Screenshot.copy(image, to: .general) ? "已复制\(title) · \(image.width) × \(image.height) px" : "复制失败"
            return
        }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [options.format.type]
        dialog.nameFieldStringValue = title + "." + (options.format.type.preferredFilenameExtension ?? "png")
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do { try options.data(image).write(to: url, options: .atomic); notice = "已保存\(title)" }
        catch { notice = "保存失败，请检查目录权限" }
    }

    let inkStyle: InkStyle
    private(set) var marks = [BoardInk]()
    private var inkURL: URL { directory.appendingPathComponent("annotations.json") }
    func saveMarks(_ new: [BoardInk]) {
        guard marks != new else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(new).write(to: inkURL, options: .atomic)
            marks = new
        } catch { notice = "无法保存画板标注" }
    }
    weak var document: BoardDocument?
    private(set) var layout = [BoardCard]()
    @Published var viewScale: CGFloat = 1
    func stepZoom(_ factor: CGFloat) { document?.scaleBoard(to: viewScale * factor) }
    private(set) var origin = CGPoint.zero
    private var saveTask: Task<Void, Never>?
    private var layoutURL: URL { directory.appendingPathComponent("layout.json") }

    func saveLayout(_ cards: [BoardCard]) {
        guard layout != cards else { return }
        layout = cards
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(260)) } catch { return }
            self?.flush()
        }
    }
    func flush() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveTask = nil
        do { try JSONEncoder().encode(layout).write(to: layoutURL, options: .atomic) }
        catch { notice = "无法保存画板布局" }
    }

    func choose() {
        guard let window else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.allowsMultipleSelection = true
        picker.beginSheetModal(for: window) { [weak self] result in
            if result == .OK { self?.load(picker.urls) }
        }
    }

    func paste(_ source: NSPasteboard) {
        let files = (source.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty { load(files); return }
        guard let image = NSImage(pasteboard: source)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            notice = "剪贴板里没有可粘贴的图片"
            return
        }
        do { try add(image, notify: false) }
        catch { notice = "无法保存图片，请检查磁盘空间" }
    }

    func load(_ urls: [URL], action: ImageAction? = nil) {
        importImages(urls.filter(\.isFileURL).map(DroppedImage.file), action: action)
    }

    func importImages(_ images: [DroppedImage], action: ImageAction? = nil) {
        guard !importing, !images.isEmpty else { return }
        importing = true
        notice = nil
        Task {
            defer { importing = false }
            var failed = 0
            for input in images {
                let folder = directory
                do {
                    let result = try await Task.detached(priority: .userInitiated) { () throws -> (CGImage?, URL?) in
                        guard let source = input.source(),
                              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                              let w = properties[kCGImagePropertyPixelWidth] as? Int,
                              let h = properties[kCGImagePropertyPixelHeight] as? Int,
                              w > 0, h > 0, w <= 64000000 / h
                        else { throw CocoaError(.fileReadCorruptFile) }
                        // Preserve EXIF transforms on imports, skip the full-size thumbnail
                        // pass for upright PNGs and the board's own flattened originals.
                        let upright = (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1
                        let decoded: CGImage?
                        if upright && CGImageSourceGetType(source) as String? == UTType.png.identifier {
                            decoded = CGImageSourceCreateImageAtIndex(source, 0,
                                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                        } else {
                            decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                                kCGImageSourceCreateThumbnailWithTransform: true,
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceThumbnailMaxPixelSize: max(w, h)] as CFDictionary)
                        }
                        guard let image = decoded else { throw CocoaError(.fileReadCorruptFile) }
                        if action != nil { return (image, nil) }
                        return (nil, try Self.store(image, in: folder))
                    }.value
                    if let image = result.0, let action, window?.isVisible == true { sendImage(image, action) }
                    if let file = result.1 { files.append(file) }
                } catch { failed += 1 }
            }
            if failed > 0 { notice = "有 \(failed) 张图片无法读取或保存，请检查格式、大小和磁盘空间" }
        }
    }
    private var toast: NSPanel?
    private var dismissal: Task<Void, Never>?

    init(testing: Bool, testRoot: URL? = nil) {
        self.testing = testing
        inkStyle = InkStyle(defaults: testing ? UserDefaults(suiteName: "local.peggy.smoke")! : .standard)
        root = testing ? (testRoot ?? FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
            : URL.applicationSupportDirectory.appending(path: "Peggy/Board")
        super.init()
        if let data = try? Data(contentsOf: catalogURL),
           let saved = try? JSONDecoder().decode(Catalog.self, from: data),
           saved.pages.contains(where: { $0.id == nil }), saved.pages.contains(where: { $0.id == saved.current }),
           Set(saved.pages.map(\.id)).count == saved.pages.count {
            catalog = saved
        }
        readPage()
    }

    private func readPage() {
        layout = []
        marks = []
        removal = nil
        clearedInk = []
        if let data = try? Data(contentsOf: clearedInkURL),
           let saved = try? JSONDecoder().decode([BoardInk].self, from: data) {
            clearedInk = saved.filter { !$0.points.isEmpty && $0.survives([]) }
        }
        if let data = try? Data(contentsOf: removalURL),
           let saved = try? JSONDecoder().decode(Removal.self, from: data),
           Set(saved.layout.map(\.name)).count == saved.layout.count,
           saved.names.allSatisfy({ $0.hasPrefix("Peggy-") && $0.hasSuffix(".png") && !$0.contains("/") }) {
            removal = saved
        }
        if !clearedInk.isEmpty, removal != nil {
            func modified(_ url: URL) -> Date {
                (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            }
            inkIsLatest = modified(clearedInkURL) >= modified(removalURL)
        }
        removedCount = removal?.names.count ?? 0
        if let data = try? Data(contentsOf: layoutURL),
           let saved = try? JSONDecoder().decode([BoardCard].self, from: data),
           Set(saved.map(\.name)).count == saved.count {
            layout = saved.filter { $0.frame.width >= 200 && $0.frame.height >= 130 && (1...12).contains($0.zoom) }
        }
        if let data = try? Data(contentsOf: inkURL),
           let saved = try? JSONDecoder().decode([BoardInk].self, from: data) {
            marks = saved.filter { !$0.points.isEmpty }
        }
        let stored = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let hidden = removal?.names ?? []
        files = (stored ?? []).filter { $0.lastPathComponent.hasPrefix("Peggy-") && $0.pathExtension == "png" && !hidden.contains($0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let valid = Set(files.map(\.lastPathComponent))
        layout.removeAll { !valid.contains($0.name) }
        marks.removeAll { !$0.survives(valid) }
    }

    func namePage(create: Bool) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = create ? "新建画板" : "重命名画板"
        let field = NSTextField(string: create ? "画板 \(catalog.pages.count + 1)" : pageTitle)
        field.frame.size = CGSize(width: 260, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: create ? "新建" : "保存")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { [weak self] result in
            if result == .alertFirstButtonReturn { self?.setPageName(field.stringValue, create: create) }
        }
    }

    func setPageName(_ value: String, create: Bool) {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 32, !catalog.pages.contains(where: {
            (create || $0.id != catalog.current) && $0.name == name
        }) else { notice = "请输入不重复的画板名称，最多 32 个字符"; return }
        var next = catalog
        if create {
            let id = UUID()
            next.pages.append(Page(id: id, name: name))
            next.current = id
        } else if let i = next.pages.firstIndex(where: { $0.id == next.current }) {
            next.pages[i].name = name
        }
        updateCatalog(next)
    }

    func newPage() {
        let names = Set(catalog.pages.map(\.name))
        var number = catalog.pages.count + 1
        while names.contains("画板 \(number)") { number += 1 }
        setPageName("画板 \(number)", create: true)
    }

    func switchPage(_ id: UUID?) {
        guard catalog.pages.contains(where: { $0.id == id }) else { return }
        var next = catalog
        next.current = id
        updateCatalog(next)
    }

    func forgetEmptyPage() {
        guard let id = catalog.current, files.isEmpty, marks.isEmpty, !canRestore else { return }
        var next = catalog
        next.pages.removeAll { $0.id == id }
        next.current = nil
        updateCatalog(next)
    }

    private func updateCatalog(_ next: Catalog) {
        guard !importing else { return }
        document?.finishText()
        flush()
        let switching = next.current != catalog.current
        do {
            let folder = next.current.map { root.appending(path: $0.uuidString) } ?? root
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(next).write(to: catalogURL, options: .atomic)
        } catch { notice = "无法保存画板列表"; return }
        notice = nil
        views[directory] = (viewScale, document?.visibleRect.origin ?? origin)
        catalog = next
        guard switching else { return }
        (viewScale, origin) = views[directory] ?? (1, .zero)
        readPage()
        document?.reloadPage()
    }

    nonisolated private static func store(_ image: CGImage, in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("Peggy-\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString).png")
        try Screenshot.save(image, at: file)
        return file
    }

    func add(_ image: CGImage, notify: Bool = true) throws {
        files.append(try Self.store(image, in: directory))
        notice = nil
        guard notify, !testing, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        hideToast()
        let area = screen.visibleFrame
        let panel = NSPanel(contentRect: CGRect(x: area.midX - 116, y: area.minY + 60, width: 232, height: 46),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        let count = files.count
        panel.contentView = NSHostingView(rootView: HStack(spacing: 16) {
            Text("已加入画板 · \(count) 张")
            Button("摊开") { [weak self] in self?.open() }.buttonStyle(.borderedProminent).tint(Color.peggyAccent)
        }.frame(width: 232, height: 46).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)))
        toast = panel
        panel.orderFrontRegardless()
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.hideToast()
        }
    }

    private func hideToast() {
        dismissal?.cancel()
        toast?.orderOut(nil)
        toast = nil
    }

    func remove(_ file: URL) { removeFiles([file]) }

    // Keep the original PNGs in place until the next removal. Only the manifest
    // changes, so removing a large group never requires copying decoded images.
    func removeFiles(_ items: [URL], includingAllMarks: Bool = false) {
        let targets = Set(items).intersection(files)
        guard !targets.isEmpty, !importing else { return }
        document?.finishText()
        let remaining = files.filter { !targets.contains($0) }
        let names = Set(remaining.map(\.lastPathComponent))
        let batch = Removal(names: Set(targets.map(\.lastPathComponent)), layout: layout,
                            marks: includingAllMarks ? marks : marks.filter { !$0.survives(names) }, markOrder: marks.map(\.id))
        do {
            try purgeRemoval()
            try JSONEncoder().encode(batch).write(to: removalURL, options: .atomic)
        } catch { notice = "未能保存恢复记录，本次未移除"; return }
        inkIsLatest = false
        removal = batch
        removedCount = targets.count
        saveMarks(includingAllMarks ? [] : marks.filter { $0.survives(names) })
        saveLayout(layout.filter { names.contains($0.name) })
        files = remaining
        document?.sync()
        flush()
    }

    func purgeRemoval() throws {
        guard let removal else { return }
        let fm = FileManager.default
        for name in removal.names {
            let url = directory.appending(path: name)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        }
        try fm.removeItem(at: removalURL)
        self.removal = nil
        removedCount = 0
    }

    // A marks-only clear must not purge the previous batch of removed images.
    func clearInkOnly() {
        guard files.isEmpty, !marks.isEmpty, !importing else { return }
        let saved = marks
        do { try JSONEncoder().encode(saved).write(to: clearedInkURL, options: .atomic) }
        catch { notice = "无法保存恢复记录，本次未清屏"; return }
        saveMarks([])
        guard marks.isEmpty else { return }
        inkIsLatest = true
        clearedInk = saved
        document?.reloadPage()
    }

    func restoreRemoval() {
        if restoreInkFirst {
            guard !importing else { return }
            document?.finishText()
            let existing = Set(marks.map(\.id))
            let merged = clearedInk.filter { !existing.contains($0.id) } + marks
            saveMarks(merged)
            guard marks == merged else { return }
            do { try FileManager.default.removeItem(at: clearedInkURL) }
            catch { notice = "已恢复标注，但无法清除恢复记录" }
            clearedInk = []
            document?.reloadPage()
            return
        }
        guard let batch = removal, !importing else { return }
        document?.finishText()
        let urls = batch.names.map { directory.appending(path: $0) }
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            notice = "部分画板副本缺失，无法完整恢复"; return
        }
        let currentOrigin = document?.visibleRect.origin ?? origin
        var merged = layout
        // Existing intentional overlaps stay intact. Move only newly added cards
        // that would obscure a restored card, keeping their size and viewport.
        let prior = Set(batch.layout.map(\.name))
        let restoredFrames = batch.layout.filter { batch.names.contains($0.name) }.map(\.frame)
        var bottom = max(restoredFrames.map(\.maxY).max() ?? 0, merged.map { $0.frame.maxY }.max() ?? 0)
        for i in merged.indices where !prior.contains(merged[i].name) {
            let frame = merged[i].frame
            if restoredFrames.contains(where: { $0.intersects(frame) }) {
                merged[i].move(CGPoint(x: 0, y: bottom + 20 - frame.minY))
                bottom = merged[i].frame.maxY
            }
        }
        for (i, card) in batch.layout.enumerated() where batch.names.contains(card.name) {
            merged.insert(card, at: min(i, merged.count))
        }
        do { try FileManager.default.removeItem(at: removalURL) }
        catch { notice = "无法恢复画板副本"; return }
        removal = nil
        removedCount = 0
        files = (files + urls).sorted { $0.lastPathComponent < $1.lastPathComponent }
        saveLayout(merged)
        var restored = marks
        for mark in batch.marks where !restored.contains(where: { $0.id == mark.id }) {
            let index = batch.markOrder.firstIndex(of: mark.id) ?? restored.count
            restored.insert(mark, at: min(index, restored.count))
        }
        saveMarks(restored)
        flush()
        origin = currentOrigin
        document?.reloadPage()
    }

    private var teardown: Task<Void, Never>?

    func open() {
        teardown?.cancel()
        teardown = nil
        if window?.isVisible != true, let recent = inkStyle.palette.recent.first, recent != inkStyle.palette.current {
            inkStyle.choose(recent)
        }
        hideToast()
        if window == nil {
            let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
            let frame = (screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)).insetBy(dx: 50, dy: 50)
            let panel = BoardWindow(contentRect: frame, styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.title = "Peggy · 画板"
            panel.peggyLabel = "画板"
            panel.minSize = NSSize(width: 480, height: 310)
            panel.board = self
            panel.pasteImage = { [weak self] in self?.paste(.general) }
            panel.delegate = self
            panel.contentView = NSHostingView(rootView: ShotBoardView(board: self))
            panel.setFrame(frame, display: false)
            panel.prepareTool(.board)
            window = panel
        }
        window?.recallPeggyWindow()
        document?.resume()
    }
    func windowWillClose(_ notification: Notification) {
        document?.finishText()
        origin = document?.visibleRect.origin ?? .zero
        flush()
        document?.releaseImages()
        // Keep rapid reopen cheap, but do not retain a hidden SwiftUI tree or its backing surfaces.
        teardown = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard let self, let panel = self.window, !panel.isVisible else { return }
            panel.delegate = nil
            panel.contentView = nil
            self.document = nil
            self.window = nil
            self.teardown = nil
        }
    }
}

private struct ShotBoardView: View {
    @ObservedObject var board: ShotBoard
    private static let defaultID = UUID()
    @State private var targeted = false
    @State private var purge = false
    @State private var settings = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu {
                    ForEach(board.catalog.pages) { page in
                        Button { board.switchPage(page.id) } label: {
                            Label(page.name, systemImage: page.id == board.catalog.current ? "checkmark" : "rectangle")
                        }
                    }
                    Divider()
                    Button("新建画板…") { board.namePage(create: true) }
                    Button("重命名…") { board.namePage(create: false) }
                    if !board.files.isEmpty {
                        Button("移除全部图片…", role: .destructive) {
                            board.document?.selectCards()
                            board.document?.confirmRemoval()
                        }
                    }
                    if board.canRestore {
                        Button(board.recoveryTitle) { board.restoreRemoval() }
                        if board.removedCount > 0 { Button("彻底删除已移除的图片…", role: .destructive) { purge = true } }
                    } else if board.catalog.current != nil && board.files.isEmpty && board.marks.isEmpty {
                        Button("移除空画板") { board.forgetEmptyPage() }
                    }
                } label: {
                    Label("画板", systemImage: "rectangle.stack")
                }.fixedSize().actionHint("切换、新建、重命名画板或恢复图片")
                Button { board.newPage() } label: { Image(systemName: "plus") }
                    .actionHint("新建空白画板")
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(board.catalog.pages) { page in
                                let active = page.id == board.catalog.current
                                Button { if !active { board.switchPage(page.id) } } label: {
                                    Text(page.name).lineLimit(1).frame(maxWidth: 150)
                                        .padding(.horizontal, 9).padding(.vertical, 5)
                                        .background(active ? Color.peggyAccent.opacity(0.18) : Color.secondary.opacity(0.08),
                                                    in: RoundedRectangle(cornerRadius: 7))
                                }.buttonStyle(.plain).id(page.id ?? Self.defaultID)
                                .actionHint("切换到" + page.name)
                            }
                        }
                    }.frame(height: 30)
                    .onChange(of: board.catalog.current, initial: true) { _, id in
                        proxy.scrollTo(id ?? Self.defaultID, anchor: .center)
                    }
                }
                Button { board.document?.confirmClear() } label: { Label("清屏", systemImage: "trash") }
                    .actionHint("清空当前画板的全部图片和标注")
            }.padding(.horizontal, 14).padding(.top, 9).disabled(board.importing)
            HStack {
                if board.selectedCount > 1 {
                    Menu("已选 \(board.selectedCount) 张") {
                        ForEach(CardBatch.allCases, id: \.self) { action in
                            if [.top, .row, .front].contains(action) { Divider() }
                            Button(action.rawValue) { board.document?.applyBatch(action) }
                        }
                        Divider()
                        Button("钉住所选拼图") { board.document?.sendCollage(.pin) }
                        Button("所选拼图放入文件中转") { board.document?.sendCollage(.shelf) }
                        Button("复制所选拼图  ⌘C") { board.exportAll(save: false, selectedOnly: true) }
                        Button("保存所选拼图…") { board.exportAll(save: true, selectedOnly: true) }
                        Button("移除所选图片…", role: .destructive) { board.document?.confirmRemoval() }
                    }.fixedSize().actionHint("对齐、排列、重置、导出或移除所选图片")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            Divider().frame(height: 16)
                            Menu("对齐") {
                                ForEach([CardBatch.left, .centerX, .right, .top, .centerY, .bottom], id: \.self) { action in
                                    Button(action.rawValue) { board.document?.applyBatch(action) }
                                }
                            }.fixedSize().actionHint("按选区边缘或中心对齐")
                            Button { board.document?.applyBatch(.row) } label: {
                                Label("横排", systemImage: "square.split.2x1")
                            }.actionHint("横向等距排列")
                            Button { board.document?.applyBatch(.column) } label: {
                                Label("竖排", systemImage: "square.split.1x2")
                            }.actionHint("纵向等距排列")
                            Button("复制拼图") { board.exportAll(save: false, selectedOnly: true) }
                                .actionHint("仅复制所选图片和关联标注  ⌘C")
                        }.fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                } else {
                    Text("\(board.files.count) 张").foregroundStyle(.secondary).fixedSize()
                    if board.canRestore {
                        Button { board.restoreRemoval() } label: { Image(systemName: "arrow.uturn.backward.circle") }
                            .actionHint(board.recoveryTitle)
                    }
                }
                if board.importing { ProgressView().controlSize(.small) }
                Spacer()
                Menu("导出") {
                    Button("拼图设置与导出…") { settings = true }
                    Divider()
                    if board.selectedCount > 0 {
                        Button("复制所选拼图") { board.exportAll(save: false, selectedOnly: true) }
                        Button("保存所选拼图…") { board.exportAll(save: true, selectedOnly: true) }
                        Divider()
                    }
                    Button("复制可见区域") {
                        if board.document?.copyVisible(to: .general) != true { board.notice = "请等待图片载入后再复制画板" }
                    }
                    Divider()
                    Button("复制完整画板") { board.exportAll(save: false) }
                    Button("保存完整画板为 PNG…") { board.exportAll(save: true) }
                }.fixedSize().actionHint("拼图布局、背景、间距及导出格式")
                    .popover(isPresented: $settings) { ExportOptions(board: board, visible: $settings) }
                if !board.files.isEmpty {
                    ShelfSend(build: {
                        let temp = NSPasteboard.withUniqueName()
                        defer { temp.releaseGlobally() }
                        guard board.document?.copyVisible(to: temp) == true, let bytes = temp.data(forType: .png) else {
                            board.notice = "请等待图片载入后再中转"; return []
                        }
                        let item = NSPasteboardItem()
                        item.setData(bytes, forType: .png)
                        return [item]
                    }, send: board.shelve).frame(width: 26, height: 24)
                    Menu {
                        Button("全选图片  ⌘A") { board.document?.selectCards() }
                        Button("左右排列并复位") { board.document?.arrange(stacked: false) }
                        Button("上下排列并复位") { board.document?.arrange(stacked: true) }
                        Divider()
                        Button("撤销上一步  ⌘Z") { board.document?.undoLayout() }
                        Button("重做  ⇧⌘Z") { board.document?.undoLayout(redo: true) }
                    } label: { Image(systemName: "rectangle.3.group") }
                    .fixedSize().actionHint("重新排列")
                }
                Button("粘贴图片  ⌘V") { board.paste(.general) }.actionHint("从剪贴板添加图片")
                Button("添加图片…") { board.choose() }.buttonStyle(.borderedProminent).tint(Color.peggyAccent).actionHint("从访达选择图片")
            }.padding(14).disabled(board.importing)
            if let notice = board.notice {
                HStack { Text(notice); Button("知道了") { board.notice = nil } }.padding(.bottom, 8)
            }
            Divider()
            BoardSurface(board: board, files: board.files)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    InkToolbar(style: board.inkStyle, board: board)
                    Divider().frame(height: 20)
                    zoomControls
                }.fixedSize()
                VStack(spacing: 0) {
                    InkToolbar(style: board.inkStyle, board: board)
                    zoomControls.padding(.bottom, 6)
                }
            }
            ViewThatFits {
                if board.selectedCount > 1 {
                    Text("拖动一起移动    ·    右键批量操作    ·    ⌘C 复制所选拼图    ·    Esc 取消选择")
                } else {
                    Text("空白处拖动框选    ·    ⇧ 点选增减    ·    ⌘A 全选    ·    空格拖动画板    ·    ⌥⌘ 滚轮缩放画板")
                }
                Text("空格拖动画板    ·    ⌥⌘ 滚轮缩放画板    ·    ⌘0 适合窗口")
            }.font(.caption).foregroundStyle(.secondary).padding(.bottom, 7)
        }
        .background(Color(nsColor: .windowBackgroundColor)).tint(Color.peggyAccent)
        .overlay { if targeted { RoundedRectangle(cornerRadius: 12).stroke(Color.peggyAccent, lineWidth: 3) } }
        .alert("彻底删除最近移除的图片？", isPresented: $purge) {
            Button("取消", role: .cancel) {}
            Button("彻底删除", role: .destructive) {
                do { try board.purgeRemoval() } catch { board.notice = "未能完全清除，请重试" }
            }
        } message: { Text("删除后无法恢复。访达中的原始文件不受影响。") }
        .dropDestination(for: DroppedImage.self) { images, _ in
            guard !board.importing, !images.isEmpty else { return false }
            board.importImages(images)
            return true
        } isTargeted: { targeted = $0 }
    }

    private var zoomControls: some View {
        HStack(spacing: 4) {
            Button { board.stepZoom(0.8) } label: { Image(systemName: "minus").frame(width: 24, height: 26) }
                .actionHint("缩小画板  ⌘−").disabled(board.viewScale <= 0.01)
            Button { board.document?.scaleBoard(to: 1) } label: {
                Text("\(Int((board.viewScale * 100).rounded()))%").monospacedDigit().frame(width: 48, height: 26)
            }.actionHint("画板恢复 100%  ⌘1")
            Button { board.stepZoom(1.25) } label: { Image(systemName: "plus").frame(width: 24, height: 26) }
                .actionHint("放大画板  ⌘+").disabled(board.viewScale >= 4)
            Button { board.document?.fitBoard() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 28, height: 26)
            }.actionHint("适合窗口，显示全部图片和标注  ⌘0")
        }.buttonStyle(.plain).padding(.horizontal, 5)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
    }
}
