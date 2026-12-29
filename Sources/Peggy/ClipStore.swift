import AppKit
import Combine
import ImageIO
import PeggyCore

@MainActor
final class ClipStore: ObservableObject {
    @Published private(set) var items: [Clip] = []
    @Published private(set) var queue: [UUID] = []
    @Published private(set) var policy: ClipPolicy
    @Published private(set) var accessDenied = false
    @Published var notice: String?
    @Published private(set) var revision = 0
    let board: NSPasteboard
    private let defaults: UserDefaults
    private let directory: URL
    private let live: Bool
    private let thumbnails = NSCache<NSString, NSImage>()
    private var timer: Timer?
    private var wake: Task<Void, Never>?
    private var cleanup: Task<Void, Never>?
    private var dismiss: Task<Void, Never>?
    private var lastChange = 0
    private var previousSource: String?
    private var epoch = 0
    private let io = DispatchQueue(label: "Peggy.Clipboard", qos: .utility)
    private var enabled: Bool
    func setEnabled(_ value: Bool) {
        enabled = value
        monitor()
    }
    private let policyKey = "clipboard.policy.v1"
    var next: Clip? { items.first { $0.id == queue.first } }
    var ordered: [Clip] { items.filter(\.pinned) + items.filter { !$0.pinned } }
    var isLive: Bool { live }

    init(_ defaults: UserDefaults, board: NSPasteboard? = nil, directory: URL? = nil) {
        self.defaults = defaults
        live = board == nil && !ProcessInfo.processInfo.arguments.contains("--smoke-test")
        enabled = !(defaults.stringArray(forKey: "disabledPegs.v1") ?? []).contains("clipboard")
        self.board = board ?? (live ? .general : NSPasteboard.withUniqueName())
        self.directory = directory ?? (live
            ? URL.applicationSupportDirectory.appending(path: "Peggy/Clipboard")
            : FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        policy = defaults.data(forKey: policyKey).flatMap { try? JSONDecoder().decode(ClipPolicy.self, from: $0) } ?? ClipPolicy()
        thumbnails.totalCostLimit = 4 * 1024 * 1024
        let files = (try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil)) ?? []
        items = files.filter { $0.pathExtension == "plist" }.compactMap {
            guard let data = try? Data(contentsOf: $0),
                  let item = try? PropertyListDecoder().decode(Clip.self, from: data),
                  $0.deletingPathExtension().lastPathComponent == item.id.uuidString else { return nil }
            return item
        }.sorted { $0.date > $1.date }
        // Remove incomplete attachment writes left by a previous interrupted save.
        let ids = Set(items.map { $0.id.uuidString })
        for file in files where file.pathExtension == "data" {
            let name = file.deletingPathExtension().lastPathComponent
            if UUID(uuidString: name) != nil && !ids.contains(name) &&
                !FileManager.default.fileExists(atPath: file.deletingPathExtension().appendingPathExtension("plist").path) {
                try? FileManager.default.removeItem(at: file)
            }
        }
        prune()
        monitor()
    }

    private func file(_ id: UUID, _ ext: String) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension(ext)
    }

    func message(_ text: String) {
        notice = text
        dismiss?.cancel()
        dismiss = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.notice = nil
        }
    }

    func configure(_ edit: (inout ClipPolicy) -> Void) {
        let old = policy
        var copy = old
        edit(&copy)
        policy = copy
        defaults.set(try? JSONEncoder().encode(copy), forKey: policyKey)
        if old.recording != copy.recording || old.resumeAt != copy.resumeAt || old.excluded != copy.excluded {
            epoch += 1
            monitor()
        }
        prune()
    }

    func record(_ on: Bool, pauseFor: TimeInterval? = nil) {
        configure { $0.recording = on; $0.resumeAt = pauseFor.map { Date().addingTimeInterval($0) } }
    }

    private func monitor() {
        timer?.invalidate()
        timer = nil
        wake?.cancel()
        wake = nil
        guard enabled else { return }
        refreshAccess()
        if !policy.recording {
            if let date = policy.resumeAt {
                wake = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) } catch { return }
                    self?.record(true)
                }
            }
            return
        }
        lastChange = board.changeCount
        previousSource = currentSource
        let poller = Timer(timeInterval: 0.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.capturePending()
            }
        }
        poller.tolerance = 0.08
        RunLoop.main.add(poller, forMode: .common)
        timer = poller
    }

    private var currentSource: String? {
        live ? NSWorkspace.shared.frontmostApplication?.bundleIdentifier : "local.peggy.smoke"
    }

    func refreshAccess() {
        guard #available(macOS 15.4, *) else { return }
        let denied = policy.recording && board.accessBehavior == .alwaysDeny
        if accessDenied != denied { accessDenied = denied }
    }

    var copyingSelection = false
    func skipSelectionChange() { lastChange = board.changeCount }

    func capturePending() {
        guard enabled, !copyingSelection else { return }
        guard policy.recording else { return }
        let source = currentSource
        defer { previousSource = source }
        poll(source: source, previous: previousSource)
    }

    func poll(source: String?, previous: String? = nil) {
        guard enabled else { return }
        let count = board.changeCount
        guard count != lastChange else { return }
        lastChange = count
        refreshAccess()
        guard !accessDenied, policy.allows(source: source, types: []),
              previous.map({ policy.allows(source: $0, types: []) }) ?? true else { return }
        guard let entries = board.pasteboardItems, !entries.isEmpty else {
            refreshAccess()
            return
        }
        let types = Set(entries.flatMap { $0.types.map(\.rawValue) })
        guard policy.allows(source: source, types: types) else { return }
        for entry in entries {
            if let origin = entry.string(forType: .init("org.nspasteboard.source")), !origin.isEmpty,
               !policy.allows(source: origin, types: types) { return }
        }

        var clip: Clip
        var payload: Data?
        let files = entries.compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:)) }.filter(\.isFileURL)
        if !files.isEmpty {
            clip = Clip(text: files.map(\.lastPathComponent).joined(separator: "、"), files: files)
        } else if let text = board.string(forType: .string) ?? board.string(forType: .URL),
                  !text.isEmpty {
            guard text.utf8.count <= 1024 * 1024 else { return }
            if types.contains(NSPasteboard.PasteboardType.rtf.rawValue),
               let data = board.data(forType: .rtf), data.count <= 4 * 1024 * 1024 { payload = data }
            clip = Clip(text: text, bytes: payload?.count ?? 0, format: payload == nil ? nil : "rtf")
        } else {
            let png = types.contains(NSPasteboard.PasteboardType.png.rawValue)
            guard let data = board.data(forType: png ? .png : .tiff), data.count <= 64 * 1024 * 1024,
                  let image = CGImageSourceCreateWithData(data as CFData, nil),
                  let meta = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
                  let w = meta[kCGImagePropertyPixelWidth] as? Int, let h = meta[kCGImagePropertyPixelHeight] as? Int else { return }
            clip = Clip(text: "\(w) × \(h)", bytes: data.count, format: png ? "png" : "tiff")
            payload = data
        }
        guard board.changeCount == count else { return }
        if let payload {
            let token = epoch, path = file(clip.id, "data")
            guard prepare() else { return }
            io.async { [weak self, clip] in
                do {
                    try payload.write(to: path, options: .atomic)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.epoch == token, self.insert(clip) else {
                            try? FileManager.default.removeItem(at: path)
                            return
                        }
                    }
                } catch { DispatchQueue.main.async { [weak self] in self?.message("附件保存失败") } }
            }
        } else { _ = insert(clip) }
    }

    private func prepare() -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                   attributes: [.posixPermissions: 0o700])
            return true
        } catch { message("无法访问本机历史目录"); return false }
    }

    private func persist(_ item: Clip) -> Bool {
        guard prepare() else { return false }
        do {
            try PropertyListEncoder().encode(item).write(to: file(item.id, "plist"), options: .atomic)
            return true
        } catch { message("无法保存记录"); return false }
    }

    private func insert(_ record: Clip) -> Bool {
        var item = record
        if item.format == nil, let old = items.first(where: {
            $0.kind == item.kind && $0.text == item.text && $0.files == item.files && $0.format == nil
        }) {
            item = old
            item.date = record.date
        }
        guard persist(item) else { return false }
        var next = items.filter { $0.id != item.id }
        let index = next.firstIndex { $0.date < item.date } ?? next.endIndex
        next.insert(item, at: index)
        items = next
        revision += 1
        prune()
        return true
    }

    func update(_ id: UUID, _ edit: (inout Clip) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[index]
        edit(&item)
        if !item.favorite { item.group = "" }
        guard persist(item) else { return }
        items[index] = item
        prune()
    }

    func clearHistory() {
        epoch += 1
        remove(Set(items.filter { !$0.favorite }.map(\.id)))
    }

    func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        for id in ids {
            for ext in ["plist", "data"] {
                let path = file(id, ext)
                if FileManager.default.fileExists(atPath: path.path) {
                    do { try FileManager.default.removeItem(at: path) } catch { message("部分记录未能从磁盘移除") }
                }
            }
            thumbnails.removeObject(forKey: id.uuidString as NSString)
        }
        items.removeAll { ids.contains($0.id) }
        queue.removeAll { ids.contains($0) }
    }

    func prune() {
        let keep = Set(policy.retained(items).map(\.id))
        remove(Set(items.map(\.id)).subtracting(keep))
        cleanup?.cancel()
        guard live, !items.isEmpty else { return }
        cleanup = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3600)) } catch { return }
            self?.prune()
        }
    }

    func enqueue(_ id: UUID) {
        if queue.contains(id) { queue.removeAll { $0 == id } }
        else if items.contains(where: { $0.id == id }) { queue.append(id) }
    }
    func moveUp(_ id: UUID) {
        if let index = queue.firstIndex(of: id), index > 0 { queue.swapAt(index, index - 1) }
    }
    func endQueue() { queue = [] }

    func originalImage(_ clip: Clip) -> CGImage? {
        guard clip.kind == .image, let src = CGImageSourceCreateWithURL(file(clip.id, "data") as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    func image(_ clip: Clip, large: Bool = false) -> NSImage? {
        let key = clip.id.uuidString as NSString
        if !large, let cached = thumbnails.object(forKey: key) { return cached }
        guard let source = CGImageSourceCreateWithURL(file(clip.id, "data") as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceThumbnailMaxPixelSize: large ? 1200 : 112,
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: thumb, size: .zero)
        if !large { thumbnails.setObject(image, forKey: key, cost: thumb.bytesPerRow * thumb.height) }
        return image
    }

    func writers(_ clip: Clip, plain: Bool = false) -> [NSPasteboardWriting] {
        if clip.kind == .files { return clip.files.map { $0 as NSURL } }
        let item = NSPasteboardItem()
        if clip.isText { item.setString(clip.text, forType: .string) }
        if !plain, let format = clip.format {
            guard let data = try? Data(contentsOf: file(clip.id, "data"), options: .mappedIfSafe) else { return [] }
            item.setData(data, forType: format == "rtf" ? .rtf : format == "png" ? .png : .tiff)
        }
        return item.types.isEmpty ? [] : [item]
    }

    func copy(_ clip: Clip, plain: Bool = false) -> Bool {
        guard items.contains(where: { $0.id == clip.id }) else { return false }
        let objects = writers(clip, plain: plain)
        guard !objects.isEmpty else { message("原始内容不可用"); return false }
        board.clearContents()
        let success = board.writeObjects(objects)
        lastChange = board.changeCount
        if !success { message("复制失败") }
        return success
    }
}
