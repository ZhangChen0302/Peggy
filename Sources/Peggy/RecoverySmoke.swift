import AppKit

// Use a random test directory shared only by the two smoke runner processes.
@MainActor
func checkRecovery(_ check: (Bool, String) -> Void) async throws {
    let env = ProcessInfo.processInfo.environment
    let id = env["PEGGY_RECOVERY_TEST"].flatMap(UUID.init(uuidString:)) ?? UUID()
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appending(path: "peggy-test-\(id)")
    let url = folder.appending(path: "session.json")
    let suite = "local.peggy.smoke.\(id)"
    let defaults = UserDefaults(suiteName: suite)!
    let hooks = Hooks(defaults)
    let recovery = hooks.recovery
    let invalid = "{\"field\":  "
    func read() throws -> EditingSession {
        try JSONDecoder().decode(EditingSession.self, from: Data(contentsOf: url))
    }
    if env["PEGGY_RECOVERY_PHASE"] != "check" {
        check(!manager.fileExists(atPath: folder.path), "fresh recovery directory")
        recovery.start(directory: folder)
        hooks.scratch.create(text: "临时草稿")
        hooks.scratch.current.name = "自定义"
        hooks.scratch.step(1)
        hooks.json.current.replace("[]")
        hooks.json.add()
        hooks.json.current.replace("{}")
        hooks.diff.left = "before"
        hooks.diff.right = "after"
        hooks.diff.ignoreCase = true
        try await Task.sleep(for: .seconds(1))
        let first = try read()
        check(first.tabs.count == 2 && !first.cleanExit, "automatic checkpoint")
        hooks.json.current.replace(invalid)
        try await Task.sleep(for: .seconds(1))
        let second = try read()
        check(second.tabs.last?.text == invalid, "subsequent JSON edits without tab changes")
        if env["PEGGY_RECOVERY_PHASE"] == "seed" {
            try Data().write(to: folder.appending(path: "ready"))
            try await Task.sleep(for: .seconds(30))
            exit(1)
        }
        // Standalone run simulates a new launch from the last checkpoint.
    }
    defer {
        try? manager.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }
    let data = try Data(contentsOf: url)
    let mode = try manager.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    check(mode == 0o600, "private checkpoint permissions")
    func test(_ name: String, _ content: Data) throws -> (Hooks, URL) {
        let dir = folder.appending(path: name)
        try manager.createDirectory(at: dir, withIntermediateDirectories: false)
        try content.write(to: dir.appending(path: "session.json"))
        return (Hooks(defaults), dir)
    }
    let (restored, dir) = try test("restore", data)
    var asked = false
    restored.recovery.start(directory: dir) { _ in asked = true; return true }
    check(asked && restored.scratch.pages.count == 2 && restored.scratch.current.number == 1 &&
          restored.scratch.pages.first?.name == "自定义" && restored.scratch.pages.first?.editor.string == "临时草稿", "restore draft names, order, selection and content")
    check(restored.json.index == 1 && restored.json.pages.first?.source == "[]" &&
          restored.json.current.source == invalid, "restore raw unfinished JSON and selection")
    check(restored.diff.ignoreCase && restored.diff.left == "before" && restored.diff.right == "after", "restore diff inputs and options")
    let other = Hooks(defaults)
    other.recovery.start(directory: dir) { _ in false }
    check(!other.recovery.error.isEmpty, "second instance cannot overwrite recovery")
    restored.recovery.finish()
    check(!manager.fileExists(atPath: dir.appending(path: "session.json").path), "normal exit removes checkpoint by default")
    let (discard, discardDir) = try test("discard", data)
    discard.recovery.start(directory: discardDir) { _ in false }
    check(discard.diff.left.isEmpty && !manager.fileExists(atPath: discardDir.appending(path: "session.json").path), "discard without restoring")
    discard.recovery.keep = true
    discard.diff.left = "last edit"
    discard.recovery.finish()
    let kept = try Data(contentsOf: discardDir.appending(path: "session.json"))
    let (next, nextDir) = try test("kept", kept)
    next.recovery.start(directory: nextDir) { _ in false }
    check(next.diff.left == "last edit", "flush pending edit and restore clean session silently")
    next.diff.right = "new"
    next.recovery.setEnabled(false)
    next.diff.right = "memory only"
    try await Task.sleep(for: .seconds(1))
    check(next.diff.left == "last edit" && !manager.fileExists(atPath: nextDir.appending(path: "session.json").path), "disable clears disk and cancels pending writes")
    next.recovery.setEnabled(true)
    let bad = Data("truncated".utf8)
    let (broken, badDir) = try test("broken", bad)
    broken.recovery.start(directory: badDir)
    broken.diff.left = "do not overwrite"
    broken.recovery.finish()
    let untouched = try Data(contentsOf: badDir.appending(path: "session.json"))
    check(broken.recovery.damaged && untouched == bad, "preserve unreadable recovery file")
}
