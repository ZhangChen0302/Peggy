import AppKit
import Carbon.HIToolbox
import PeggyCore

@MainActor
final class HotKeys: ObservableObject {
    static let actions = ["board", "todo", "shelf", "awake", "scratch", "json", "diff", "qr", "clipboard", "pasteNext"] + ShotAction.allCases.map(\.rawValue) + ["canvas", "translation", "inputTranslation"]
    private static let names = ["json": "打开 JSON 工具", "diff": "打开文本对比", "ocr": "取字并复制", "ocrReview": "仅查看取字结果", "qr": "打开二维码", "scratch": "打开草稿纸", "awake": "切换防休眠", "canvas": "摊开画板", "board": "显示或收起洞洞板", "todo": "快速添加待办", "screenshot": "框选截图",
                                "clipboard": "打开剪贴板历史", "pasteNext": "队列粘贴下一条", "translation": "划词翻译", "inputTranslation": "输入翻译"]
    private static let signature: UInt32 = 0x50656779
    private var registrations: [String: (UInt32, EventHotKeyRef)] = [:]
    private var serial: UInt32 = 0
    private var handler: EventHandlerRef?
    private let defaults: UserDefaults
    private let hooks: Hooks
    private let toggle: () -> Void
    @Published private(set) var bindings: ShortcutBindings
    @Published private(set) var issues: [String: String] = [:]
    @Published var recording: String?
    @Published var feedback: String?

    init(defaults: UserDefaults, hooks: Hooks, toggle: @escaping () -> Void) {
        self.defaults = defaults
        self.hooks = hooks
        self.toggle = toggle
        let saved = defaults.data(forKey: "shortcuts.v1").flatMap {
            try? JSONDecoder().decode([String: Shortcut].self, from: $0)
        }
        var initial = ShortcutBindings(saved: saved)
        for action in ["ocr", "pickColor", "shelf", "awake", "scratch", "qr", "liveInk"] {
            let flag = "shortcuts." + action + "Added"
            guard !defaults.bool(forKey: flag) else { continue }
            if saved != nil, initial.values[action] == nil, let key = ShortcutBindings.presets[action],
               !initial.values.values.contains(key) {
                _ = initial.assign(key, to: action, system: []) { _ in true }
                if let data = try? JSONEncoder().encode(initial.values) { defaults.set(data, forKey: "shortcuts.v1") }
            }
            defaults.set(true, forKey: flag)
        }
        bindings = initial
    }

    func start() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let data, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x50656779 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<HotKeys>.fromOpaque(data).takeUnretainedValue()
            MainActor.assumeIsolated { owner.handle(id.id) }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        refreshAvailability()
    }

    func isRegistered(_ action: String) -> Bool { registrations[action] != nil }

    func refreshAvailability() {
        if let recording, !hooks.allows(recording) { self.recording = nil; feedback = nil }
        guard handler != nil else { return }
        let system = systemKeys()
        for (action, key) in bindings.values {
            guard hooks.allows(action) else {
                if let old = registrations.removeValue(forKey: action) { UnregisterEventHotKey(old.1) }
                issues[action] = nil
                continue
            }
            if registrations[action] != nil { continue }
            if !key.valid || system.contains(key) || !reserve(key, action) {
                issues[action] = "快捷键不可用，请更换"
            } else { issues[action] = nil }
        }
    }

    func stop() {
        for (_, ref) in registrations.values { UnregisterEventHotKey(ref) }
        registrations.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    func name(_ action: String) -> String {
        Self.names[action] ?? ShotAction(rawValue: action)?.title ?? hooks.items.first { $0.id == action }?.name ?? Hook.restore(action)?.name ?? action
    }


    private func systemKeys() -> Set<Shortcut> {
        var array: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&array) == noErr,
              let entries = array?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Set(entries.compactMap { entry in
            guard entry["kHISymbolicHotKeyEnabled"] as? Bool == true,
                  let code = entry["kHISymbolicHotKeyCode"] as? UInt32,
                  let flags = entry["kHISymbolicHotKeyModifiers"] as? UInt32 else { return nil }
            return Shortcut(code, flags & Shortcut.mask)
        })
    }

    private func reserve(_ key: Shortcut, _ action: String) -> Bool {
        if registrations[action] != nil && bindings.values[action] == key { return true }
        guard handler != nil else { return false }
        serial &+= 1
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: serial)
        guard RegisterEventHotKey(key.code, key.modifiers, id, GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref) == noErr,
              let ref else { return false }
        if let old = registrations.updateValue((serial, ref), forKey: action) { UnregisterEventHotKey(old.1) }
        return true
    }

    func validateImport(_ incoming: [String: Shortcut]) throws {
        let system = systemKeys()
        let local = bindings.values.filter { !Self.actions.contains($0.key) }
        var used = Set(local.values)
        for (action, key) in incoming {
            guard Self.actions.contains(action), key.valid else { throw BackupError("快捷键或动作无效") }
            guard used.insert(key).inserted, !system.contains(key) else {
                throw BackupError(key.title + " 与本机快捷键冲突")
            }
        }
    }

    // Keep existing Carbon registrations alive until every new combination is reserved.
    func importBindings(_ incoming: [String: Shortcut], beforeCommit: () throws -> Void) throws {
        try validateImport(incoming)
        var next = bindings.values.filter { !Self.actions.contains($0.key) }
        next.merge(incoming) { _, new in new }
        let encoded = try JSONEncoder().encode(next)
        let old = registrations
        var staged = old.filter { !Self.actions.contains($0.key) }
        var committed = false
        defer {
            if !committed {
                for entry in staged.values where !old.values.contains(where: { $0.0 == entry.0 }) {
                    UnregisterEventHotKey(entry.1)
                }
            }
        }
        if handler != nil {
            for (action, key) in incoming where hooks.allows(action) {
                if let existing = old.first(where: { bindings.values[$0.key] == key }) {
                    staged[action] = existing.value
                } else {
                    let temporary = UUID().uuidString
                    guard reserve(key, temporary) else {
                        throw BackupError(key.title + " 已被占用，配置未变更")
                    }
                    staged[action] = registrations.removeValue(forKey: temporary)
                }
            }
        }
        try beforeCommit()
        committed = true
        if handler != nil {
            for entry in old.values where !staged.values.contains(where: { $0.0 == entry.0 }) {
                UnregisterEventHotKey(entry.1)
            }
            registrations = staged
        }
        issues = issues.filter { !Self.actions.contains($0.key) }
        bindings = ShortcutBindings(saved: next)
        defaults.set(encoded, forKey: "shortcuts.v1")
    }

    private func handle(_ id: UInt32) {
        guard let action = registrations.first(where: { $0.value.0 == id })?.key, hooks.allows(action) else { return }
        if let recording {
            assign(bindings.values[action], to: recording)
        } else if action == "board" {
            toggle()
        } else if let shot = ShotAction(rawValue: action) {
            hooks.screenshot.start(shot)
        } else if action == "translation" || action == "inputTranslation" {
            hooks.translator.start(input: action == "inputTranslation")
        } else if action == "qr" {
            hooks.launch(.qr)
        } else if action == "json" {
            hooks.launch(.json)
        } else if action == "diff" {
            hooks.launch(.diff)
        } else if action == "scratch" {
            hooks.scratch.open()
        } else if action == "awake" {
            hooks.awake.toggle()
        } else if action == "shelf" {
            hooks.shelf.open()
        } else if action == "canvas" {
            hooks.launch(.canvas)
        } else if action == "clipboard" {
            hooks.history.open()
        } else if action == "pasteNext" {
            hooks.history.pasteNext()
        } else if action == "todo" {
            hooks.quickAdd()
        } else if let hook = hooks.items.first(where: { $0.id == action }) {
            hooks.launch(hook)
        } else if let detached = Hook.restore(action), FileManager.default.fileExists(atPath: detached.url.path) {
            hooks.launch(detached)
        } else { issues[action] = "找不到原文件" }
    }

    func assign(_ key: Shortcut?, to action: String) {
        guard key == nil || hooks.allows(action) else { feedback = "请先启用挂件"; return }
        var next = bindings
        let failure = next.assign(key, to: action, system: systemKeys()) { reserve($0, action) }
        switch failure {
        case .invalid: feedback = "请同时按至少两个修饰键和字母、数字或空格"
        case .duplicate(let other): feedback = "该组合键已用于「\(name(other))」"
        case .system: feedback = "这个组合键已被 macOS 使用"
        case .unavailable: feedback = "无法注册，可能已被其他应用占用"
        case nil:
            if key == nil, let old = registrations.removeValue(forKey: action) { UnregisterEventHotKey(old.1) }
            issues[action] = nil
            bindings = next
            defaults.set(try? JSONEncoder().encode(next.values), forKey: "shortcuts.v1")
            recording = nil
            feedback = nil
        }
    }
}
