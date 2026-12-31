import SwiftUI
import Combine

struct EditingSession: Codable, Equatable {
    struct Draft: Codable, Equatable {
        let number: Int
        let name, text: String
    }
    struct Tab: Codable, Equatable {
        let title, text: String
    }
    struct Comparison: Codable, Equatable {
        let left, right: String
        let trim, json, ignoreCase, onlyChanges: Bool
    }
    var version = 1
    var cleanExit = false
    var drafts: [Draft] = []
    var selectedDraft = 0
    var tabs: [Tab] = []
    var selectedTab = 0
    var comparison: Comparison?
    var empty: Bool { drafts.isEmpty && tabs.isEmpty && comparison == nil }
    var valid: Bool {
        version == 1 && (drafts.isEmpty || drafts.indices.contains(selectedDraft))
            && (tabs.isEmpty || tabs.indices.contains(selectedTab))
            && drafts.allSatisfy { (1..<Int.max).contains($0.number) }
            && tabs.allSatisfy { (1..<Int.max).contains(Int($0.title.dropFirst(5)) ?? 0) }
    }
}

private struct SessionFile {
    let url: URL
    func load() throws -> EditingSession? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard LocalStorage.regular(url) else { throw CocoaError(.fileReadUnknown) }
        let session = try JSONDecoder().decode(EditingSession.self, from: Data(contentsOf: url))
        guard session.valid else { throw CocoaError(.fileReadCorruptFile) }
        return session
    }

    func write(_ session: EditingSession) throws {
        if session.empty {
            if unlink(url.path) != 0 && errno != ENOENT { throw CocoaError(.fileWriteUnknown) }
            return
        }
        try JSONEncoder().encode(session).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

@MainActor
final class SessionRecovery: ObservableObject {
    private unowned let hooks: Hooks
    private let defaults: UserDefaults
    private let io = DispatchQueue(label: "Peggy.SessionRecovery", qos: .utility)
    private var folder = LocalStorage.root.appending(path: "Recovery")
    private var file: SessionFile { SessionFile(url: folder.appending(path: "session.json")) }
    private var lock: Int32 = -1
    private var active = false
    private var pending: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()
    private weak var pad: Scratchpad?
    private weak var json: JSONWindow?
    private weak var diff: DiffWindow?
    @Published private(set) var enabled: Bool
    @Published var keep: Bool { didSet { defaults.set(keep, forKey: "session.keep") } }
    @Published private(set) var error = ""
    @Published private(set) var saving = false
    private var revision = 0
    @Published private(set) var damaged = false

    init(hooks: Hooks) {
        self.hooks = hooks
        defaults = hooks.defaults
        enabled = defaults.object(forKey: "session.enabled") as? Bool ?? true
        keep = defaults.bool(forKey: "session.keep")
    }
    deinit { if lock >= 0 { close(lock) } }

    func watch(_ model: Scratchpad) -> Scratchpad {
        pad = model
        model.recovery = self
        model.$pages.dropFirst().sink { [weak self] _ in self?.changed() }.store(in: &subscriptions)
        model.$current.dropFirst().sink { [weak self] _ in self?.changed() }.store(in: &subscriptions)
        model.draftChanged = { [weak self] in self?.changed() }
        return model
    }

    func watch(_ model: JSONWindow) -> JSONWindow {
        json = model
        model.objectWillChange.sink { [weak self] in self?.changed() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSText.didChangeNotification)
            .sink { [weak self, weak model] note in
                guard let editor = note.object as? NSTextView,
                      model?.pages.contains(where: { $0.editor === editor }) == true else { return }
                self?.changed()
            }.store(in: &subscriptions)
        return model
    }

    func watch(_ model: DiffWindow) -> DiffWindow {
        diff = model
        model.objectWillChange.sink { [weak self] in self?.changed() }.store(in: &subscriptions)
        return model
    }

    private func snapshot() -> EditingSession {
        var state = EditingSession()
        if let pad, pad.pages.contains(where: { !$0.name.isEmpty || !$0.editor.string.isEmpty }) {
            state.drafts = pad.pages.map { .init(number: $0.number, name: $0.name, text: $0.editor.string) }
            state.selectedDraft = pad.pages.firstIndex { $0 === pad.current } ?? 0
        }
        if let json, json.pages.contains(where: { !$0.source.isEmpty }) {
            state.tabs = json.pages.map { .init(title: $0.title, text: $0.source) }
            state.selectedTab = json.index
        }
        if let diff, !diff.left.isEmpty || !diff.right.isEmpty {
            state.comparison = .init(left: diff.left, right: diff.right, trim: diff.trim,
                                     json: diff.json, ignoreCase: diff.ignoreCase, onlyChanges: diff.onlyChanges)
        }
        return state
    }

    private func restore(_ state: EditingSession, show: Bool) {
        if !state.drafts.isEmpty {
            hooks.scratch.loadDrafts(state.drafts, selected: state.selectedDraft)
            if show && hooks.enabled(.scratch) { hooks.scratch.open() }
        }
        if !state.tabs.isEmpty {
            hooks.json.loadTabs(state.tabs, selected: state.selectedTab)
            if show && hooks.enabled(.json) { hooks.json.open() }
        }
        if let values = state.comparison {
            let tool = hooks.diff
            tool.left = values.left
            tool.right = values.right
            tool.trim = values.trim
            tool.json = values.json
            tool.ignoreCase = values.ignoreCase
            tool.onlyChanges = values.onlyChanges
            if show && hooks.enabled(.diff) { tool.open() }
        }
    }

    private func ask(_ state: EditingSession) -> Bool {
        let alert = NSAlert()
        alert.messageText = "上次 Peggy 意外退出，要恢复编辑内容吗？"
        var items = [String]()
        if !state.drafts.isEmpty { items.append("草稿纸 \(state.drafts.count) 页") }
        if !state.tabs.isEmpty { items.append("JSON \(state.tabs.count) 个标签") }
        if state.comparison != nil { items.append("文本对比") }
        alert.informativeText = items.joined(separator: "、") + "。放弃后将删除这份本机副本。"
        alert.addButton(withTitle: "恢复")
        alert.addButton(withTitle: "放弃恢复").hasDestructiveAction = true
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    func start(directory: URL? = nil, decision: ((EditingSession) -> Bool)? = nil) {
        if let directory { folder = directory }
        guard enabled || FileManager.default.fileExists(atPath: folder.path) else { return }
        guard acquire() else { return }
        guard enabled else { clear(); return }
        do {
            if let state = try file.load() {
                if state.cleanExit ? keep : (decision?(state) ?? ask(state)) {
                    restore(state, show: !state.cleanExit && decision == nil)
                    if state.cleanExit { save(snapshot()) }
                } else { clear() }
            }
            active = true
        } catch {
            damaged = true
            self.error = "恢复文件损坏或版本不兼容。已保留原文件，暂停自动保存。"
        }
    }

    private func acquire() -> Bool {
        if lock >= 0 { return true }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            guard LocalStorage.directory(folder) else { throw CocoaError(.fileWriteUnknown) }
            let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                close(fd)
                error = "另一个 Peggy 实例正在使用恢复目录。"
                return false
            }
            guard fchmod(fd, 0o700) == 0 else {
                close(fd)
                throw CocoaError(.fileWriteNoPermission)
            }
            lock = fd
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try? folder.setResourceValues(attributes)
            return true
        } catch {
            self.error = "无法访问本机恢复目录，请检查磁盘空间和权限。"
            return false
        }
    }

    func setEnabled(_ value: Bool) {
        guard acquire() else { return }
        active = false
        pending?.cancel()
        pending = nil
        if !value {
            guard clear() else { active = enabled && !damaged; return }
            keep = false
            damaged = false
        }
        revision &+= 1
        saving = false
        enabled = value
        defaults.set(value, forKey: "session.enabled")
        active = value && !damaged
        if active { changed() }
    }

    @discardableResult
    private func clear() -> Bool {
        do {
            try io.sync { try file.write(EditingSession()) }
            error = ""
            return true
        } catch {
            self.error = "无法删除本机恢复文件，请检查目录权限。"
            return false
        }
    }

    func allowQuit() -> Bool {
        guard !finish() else { return true }
        let alert = NSAlert()
        alert.messageText = error
        alert.informativeText = "可以取消退出，另存重要内容后重试。"
        alert.addButton(withTitle: "取消退出")
        alert.addButton(withTitle: "仍然退出").hasDestructiveAction = true
        if alert.runModal() != .alertSecondButtonReturn { return false }
        active = false
        return true
    }

    private func changed() {
        guard active else { return }
        revision &+= 1
        guard pending == nil else { return }
        saving = true
        // Throttle instead of waiting indefinitely for typing to stop.
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            guard let self else { return }
            self.pending = nil
            self.save(self.snapshot())
        }
    }

    private func save(_ state: EditingSession) {
        io.async { [weak self, file, revision] in
            let success = (try? file.write(state)) != nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active, revision == self.revision else { return }
                self.saving = false
                self.error = success ? "" : "自动保存失败，请检查磁盘空间和权限。"
            }
        }
    }

    @discardableResult
    func finish() -> Bool {
        guard active else { return true }
        active = false
        pending?.cancel()
        pending = nil
        if keep {
            var state = snapshot()
            state.cleanExit = true
            do {
                try io.sync { try file.write(state) }
                return true
            } catch {
                self.error = "无法保存最新编辑内容，请检查磁盘空间和权限。"
            }
        } else if clear() { return true }
        active = true
        return false
    }
}

struct RecoverySettings: View {
    @ObservedObject var model: SessionRecovery
    var body: some View {
        Section("编辑内容恢复") {
            Toggle("异常退出后询问恢复", isOn: Binding(get: { model.enabled }, set: model.setEnabled))
            if model.enabled {
                Toggle("正常退出后也保留，下次启动自动恢复", isOn: $model.keep)
                    .disabled(model.damaged)
            }
            Text("草稿纸、JSON 标签和文本对比在关窗后保留。启用恢复时会在本机以明文暂存，关闭恢复会删除副本，当前编辑不受影响。")
                .font(.callout).foregroundStyle(.secondary)
            if !model.error.isEmpty { Text(model.error).foregroundStyle(.red) }
        }
    }
}
