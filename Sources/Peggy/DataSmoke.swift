import AppKit
import PeggyCore

@MainActor
func dataSmoke(_ check: (Bool, String) -> Void) throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "local.peggy.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { try? fm.removeItem(at: base); defaults.removePersistentDomain(forName: suite) }
    let folder = base.appending(path: "Shelf")
    let shelf = FileShelf(defaults, directory: folder)
    func make(_ age: TimeInterval) throws -> URL {
        let id = UUID().uuidString
        let dir = folder.appending(path: id)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "图片-" + id.prefix(6) + ".png")
        try Data(repeating: 1, count: 128).write(to: url)
        try fm.setAttributes([.creationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: dir.path)
        return url
    }
    let recent = try make(10), old = try make(90000), active = try make(91000)
    let foreign = old.deletingLastPathComponent().appending(path: "original.png")
    try Data([1]).write(to: foreign)
    try fm.createSymbolicLink(at: folder.appending(path: UUID().uuidString), withDestinationURL: old.deletingLastPathComponent())
    let result = LocalStorage.scan(base)
    check(result.shelf == 385 && result.candidates.count == 2, "skip symlinks and fresh copies")
    shelf.add([active])
    check(shelf.clearExpired(result.candidates) == 1 && !fm.fileExists(atPath: old.path), "recheck tray references before deleting")
    check([recent, active, foreign].allSatisfy(LocalStorage.regular), "preserve active and unrelated files")
    let hooks = Hooks(defaults)
    let settings = BoardSettings(defaults)
    defaults.set(try JSONEncoder().encode([String: Shortcut]()), forKey: "shortcuts.v1")
    for id in ["ocr","pickColor","shelf","awake","scratch","qr","liveInk"] {
        defaults.set(true, forKey: "shortcuts." + id + "Added")
    }
    let keys = HotKeys(defaults: defaults, hooks: hooks) {}
    keys.start()
    defer { keys.stop() }
    let key = Shortcut(26, Shortcut.control | Shortcut.option | Shortcut.shift | Shortcut.command)
    keys.assign(key, to: "board")
    check(keys.isRegistered("board"), "register test shortcut")
    hooks.place(.todo, onBoard: true)
    hooks.setQuick(.todo, enabled: true)
    let layout = hooks.layout
    defaults.set("test-private-key", forKey: "token")
    let backup = SettingsBackup(hooks, settings, keys)
    let data = try JSONEncoder().encode(backup)
    let json = String(decoding: data, as: UTF8.self)
    check(!json.contains("Finder") && !json.contains("test-private-key"), "export excludes paths and arbitrary settings")
    let url = base.appending(path: "config.json")
    let previous = base.appending(path: "previous.json")
    try data.write(to: url)
    let parsed = try SettingsBackup.read(url)
    hooks.remove(.todo)
    settings.delay = 700
    keys.assign(nil, to: "board")
    try parsed.apply(hooks, settings, keys, previous: previous)
    check(settings.delay == 150 && hooks.layout == layout && hooks.quickItems.contains(.todo), "restore board sizes, local hooks and quick bar")
    check(keys.isRegistered("board") && HotKeys(defaults: defaults, hooks: hooks) {}.bindings.values["board"] == key, "restore and persist shortcuts")
    do {
        try keys.importBindings(["todo": key]) { throw BackupError("simulated disk error") }
        check(false, "failed backup should abort")
    } catch {
        check(keys.isRegistered("board") && !keys.isRegistered("todo"), "registration intact after backup failure")
    }
    let restore = try SettingsBackup.read(previous)
    try restore.apply(hooks, settings, keys, previous: previous)
    check(settings.delay == 700 && !hooks.items.contains(.todo) && !keys.isRegistered("board"), "undo import")
    for change: [String: Any] in [["version": 2], ["columns": 0], ["quick": ["/tmp/private"]],
        ["tiles": [["action": "/tmp/file", "index": 1, "size": "single"]]],
        ["tiles": [["action": "todo", "index": 0, "size": "large"]]],
        ["shortcuts": ["todo": ["code": 1, "modifiers": 0]]]] {
        var dict = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        dict.merge(change) { _, new in new }
        let bad = try JSONDecoder().decode(SettingsBackup.self, from: JSONSerialization.data(withJSONObject: dict))
        check((try? bad.preview(hooks, keys)) == nil, "reject unsafe or conflicting " + change.keys.first!)
    }
    try Data(repeating: 0, count: 65537).write(to: url)
    check((try? SettingsBackup.read(url)) == nil, "reject oversized file")
}
