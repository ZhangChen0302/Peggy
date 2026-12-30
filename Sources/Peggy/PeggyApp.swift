import AppKit
import Combine
import PeggyCore

extension Edge {
    var title: String {
        switch self {
        case .right: "右侧"
        case .left: "左侧"
        case .top: "顶部"
        case .bottom: "底部"
        }
    }
}

@MainActor
final class PeggyApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let defaults = ProcessInfo.processInfo.arguments.contains("--smoke-test")
        ? UserDefaults(suiteName: "local.peggy.smoke")! : UserDefaults.standard
    private lazy var hooks = Hooks(defaults)
    private lazy var hotKeys = HotKeys(defaults: defaults, hooks: hooks) { [weak self] in self?.toggle() }
    private var drawers: [Drawer] = []
    private var monitors: [Any] = []
    private var awakeChanges: AnyCancellable?
    private var clipChanges: AnyCancellable?
    private var todoChanges: AnyCancellable?
    private var noticeChanges: AnyCancellable?
    private var shortcutChanges: AnyCancellable?
    private var changes: AnyCancellable?
    private lazy var settings = BoardSettings(defaults)
    private var settingsWindow: BoardSettingsWindow?
    private var menuOpen = false
    private var shelfTracking: Task<Void, Never>?
    private var current: Drawer? {
        let point = NSEvent.mouseLocation
        return drawers.first { $0.screen.frame.contains(point) } ?? drawers.first
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let testingGuide = ProcessInfo.processInfo.arguments.contains("--smoke-test") && ProcessInfo.processInfo.arguments.contains("--welcome-only")
        if testingGuide || (ProcessInfo.processInfo.arguments.contains("--smoke-test") &&
                            ProcessInfo.processInfo.arguments.contains("--render-only")) {
            defaults.removePersistentDomain(forName: "local.peggy.smoke")
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test") { defaults.removeObject(forKey: Appearance.key) }
        Appearance.shared.start(defaults)
        let firstLaunch = WelcomePlan.isNew(defaults)
        if !firstLaunch { defaults.set(true, forKey: WelcomePlan.flag) }
        NSApp.setActivationPolicy(.accessory)
        if let url = Bundle.main.url(forResource: "Peggy", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }
        if ProcessInfo.processInfo.arguments.contains("--report-accessibility") {
            FileHandle.standardOutput.write(Data((AccessibilityAccess.menuTitle + "\n").utf8))
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
            UserDefaults.standard.removePersistentDomain(forName: "local.peggy.smoke.windows")
            defaults.set(BoardMode.board.rawValue, forKey: "boardMode")
            for key in ["disabledPegs.v1", "clipboard.policy.v1", "todo.test.v1", "quickIDs", "board.v2", "hooks", "wideHooks", "edge", "pauseUntil", "showDelay", "hideDelay", "excludedApps", "hideStatusIcon", "showDock", "clickSettings"] { defaults.removeObject(forKey: key) }
        }
        if let button = status.button {
            let image = NSImage(size: NSSize(width: 18, height: 14), flipped: false) { _ in
                NSColor.black.setFill()
                for x in [1, 7, 13] {
                    for y in [2, 8] {
                        NSBezierPath(ovalIn: NSRect(x: x, y: y, width: 4, height: 4)).fill()
                    }
                }
                return true
            }
            image.isTemplate = true
            awakeChanges = hooks.awake.$active.sink { [weak button] active in
                button?.image = active ? NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "防休眠已开启") : image
                button?.toolTip = active ? "Peggy · 防休眠已开启，右键调整或关闭" : "Peggy · 单击展开，右键设置"
            }
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        _ = hooks.todos // Restore the foreground delegate for previously scheduled reminders.
        hooks.screenshot.didFinish = { [weak self] in self?.updateCursor() }
        hooks.quickAdd = { [weak self] in self?.current?.openTodo() }
        hooks.managePegs = { [weak self] in self?.showPegs() }
        hooks.availabilityChanged = { [weak self] peg in
            guard let self else { return }
            hotKeys.refreshAvailability()
            if !hooks.enabled(peg) {
                if peg == .todo || peg == .clipboard { drawers.forEach { $0.closeWidget() } }
                if peg == .shelf { shelfTracking?.cancel() }
            }
        }
        settings.changed = { [weak self] in self?.applySettings() }
        settings.positionChanged = { [weak self] in self?.rebuild() }
        rebuild()
        changes = hooks.$layout.combineLatest(hooks.$quickIDs, hooks.$disabledPegs).dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.drawers.forEach { $0.resize() } }
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
            if testingGuide && firstLaunch { showWelcome() }
            Task { await smokeTest(drawers, hooks: hooks, settings: settings) }
            return
        }
        hooks.recovery.start()
        if hooks.enabled(.awake) { hooks.awake.resumeForUpdate(ProcessInfo.processInfo.environment["PEGGY_UPDATE_AWAKE_UNTIL"]) }
        settings.observeWorkspace()
        applySettings()
        noticeChanges = hooks.$notice.compactMap { $0 }.sink { [weak self] _ in
            self?.current?.show(manual: true)
        }
        todoChanges = hooks.todos.$notice.dropFirst().sink { [weak self] message in
            guard let self else { return }
            for drawer in self.drawers { drawer.showTodoHint(drawer === self.current ? message : nil) }
        }
        clipChanges = hooks.history.store.$notice.sink { [weak self] message in
            guard let self else { return }
            for drawer in self.drawers {
                drawer.showClipHint(drawer === self.current && self.hooks.history.panel == nil ? message : nil)
            }
        }
        hotKeys.start()
        hooks.translator.configureIcon()
        if ProcessInfo.processInfo.arguments.contains("--report-translation") {
            let key = hotKeys.bindings.values["translation"]?.title ?? "未设置"
            let line = "翻译 \(key) · \(hotKeys.issues["translation"] ?? "无冲突") · 辅助功能 \(AXIsProcessTrusted())\n"
            FileHandle.standardOutput.write(Data(line.utf8))
        }
        if ProcessInfo.processInfo.arguments.contains("--report-shot") {
            let key = hotKeys.bindings.values["screenshot"]?.title ?? "未设置"
            let report = "屏幕标注 \(hotKeys.bindings.values["liveInk"]?.title ?? "未设置") · \(hotKeys.issues["liveInk"] ?? "无注册冲突") · 二维码 \(hotKeys.bindings.values["qr"]?.title ?? "未设置") · \(hotKeys.issues["qr"] ?? "无注册冲突") · 草稿纸 \(hotKeys.bindings.values["scratch"]?.title ?? "未设置") · \(hotKeys.issues["scratch"] ?? "无注册冲突") · 防休眠 \(hotKeys.bindings.values["awake"]?.title ?? "未设置") · \(hotKeys.issues["awake"] ?? "无注册冲突") · 文件中转 \(hotKeys.bindings.values["shelf"]?.title ?? "未设置") · \(hotKeys.issues["shelf"] ?? "无注册冲突") · 取色 \(hotKeys.bindings.values["pickColor"]?.title ?? "未设置") · \(hotKeys.issues["pickColor"] ?? "无注册冲突") · 取字 \(hotKeys.bindings.values["ocr"]?.title ?? "未设置") · \(hotKeys.issues["ocr"] ?? "无注册冲突") · 截图快捷键 \(key) · \(hotKeys.issues["screenshot"] ?? "无注册冲突") · 屏幕访问 \(CGPreflightScreenCaptureAccess() ? "已授权" : "未授权")"
            FileHandle.standardOutput.write(Data((report + "\n").utf8))
        }
        shortcutChanges = hotKeys.$bindings.combineLatest(hotKeys.$issues).sink { [weak self] bindings, issues in
            guard let self else { return }
            let board = bindings.values["board"].map { " · " + $0.title } ?? ""
            self.status.button?.toolTip = issues.isEmpty ? "Peggy · 右键显示菜单" + board : "Peggy · 部分快捷键不可用，右键查看"
            self.hooks.shortcutTitles = bindings.values.filter { !HotKeys.actions.contains($0.key) && issues[$0.key] == nil }.mapValues(\.title)
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in self?.updateCursor(event) }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.updateCursor(event)
            return event
        }) { monitors.append(local) }
        if firstLaunch { showWelcome() }
    }

    private func showWelcome() {
        showSettings()
        settingsWindow?.route.guide = 0
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        // The smoke runner owns its original drawer references for the full run.
        guard !ProcessInfo.processInfo.arguments.contains("--smoke-test") else { return }
        hooks.screenshot.screenChanged()
        for window in WindowList.current { window.ensureReachable() }
        rebuild()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        hooks.recovery.allowQuit() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        hooks.recovery.finish()
        hooks.awake.stop()
        hooks.canvas.flush()
        hotKeys.stop()
        monitors.forEach { NSEvent.removeMonitor($0) }
        drawers.forEach { $0.hide(immediate: true) }
    }

    private func rebuild() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let frames = screens.map(\.frame)
        var pool = drawers
        var slots = [Drawer?](repeating: nil, count: screens.count)
        // Assign in-progress edits first, even when their display has disappeared.
        let ordered = pool.sorted { $0.retentionPriority > $1.retentionPriority }
        for drawer in ordered {
            let available = slots.indices.filter { slots[$0] == nil }
            let same = available.first { screens[$0].peggyDisplayID == drawer.screen.peggyDisplayID }
            guard let index = same ?? (drawer.retentionPriority > 0 ? available.first : nil) else { continue }
            slots[index] = drawer
            pool.removeAll { $0 === drawer }
        }
        pool.forEach { $0.hide(immediate: true) }
        drawers = screens.enumerated().map { i, screen in
            let edge = settings.edge ?? Edge.automatic(on: screen.frame, among: frames)
            let drawer = slots[i] ?? Drawer(screen: screen, edge: edge, hooks: hooks, neighbors: frames)
            if slots[i] != nil { drawer.relocate(to: screen, edge: edge, frames: frames) }
            drawer.showDelay = settings.delay
            drawer.hideDelay = settings.hideDelay
            drawer.settings = { [weak self] in self?.showSettings() }
            drawer.applyMode(settings.mode)
            return drawer
        }
    }

    private func updateCursor(_ event: NSEvent? = nil) {
        guard !menuOpen, !hooks.screenshot.active else { return }
        let point = NSEvent.mouseLocation
        let enabled = !settings.paused
        if event?.type == .leftMouseDown {
            shelfTracking?.cancel()
            if enabled, hooks.editor == nil, hooks.enabled(.shelf), hooks.items.contains(.shelf), hooks.shelf.edge || hooks.shelf.shake {
                trackShelfDrag()
            }
        }
        if event?.type == .leftMouseDragged, hooks.enabled(.shelf), hooks.items.contains(.shelf), hooks.shelf.strip != nil { return }
        for drawer in drawers { drawer.moved(point, enabled: enabled) }
    }

    // Drag tracking loops may consume mouseDragged events. Poll only while the
    // button is held, and only inspect types after the drag pasteboard changes.
    private func trackShelfDrag() {
        let board = NSPasteboard(name: .drag)
        let initial = board.changeCount
        shelfTracking = Task { [weak self] in
            while NSEvent.pressedMouseButtons & 1 == 1 {
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                guard let self, !settings.paused, !hooks.screenshot.active, hooks.editor == nil,
                      NSEvent.pressedMouseButtons & 1 == 1, let drawer = current else { return }
                guard !drawer.expanded, board.changeCount != initial else { continue }
                let point = NSEvent.mouseLocation
                let hit = drawer.edge.hit(point, on: drawer.screen.frame, among: drawer.neighbors)
                if hooks.shelf.dragged(point, atEdge: hit) { return }
            }
        }
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            openMenu()
        } else if settings.clickSettings { showSettings() }
        else { toggle() }
    }

    @objc private func toggle() {
        guard let current else { return }
        if current.editor.active { current.panel?.makeKeyAndOrderFront(nil) }
        else if current.expanded { current.hide() }
        else { current.show(manual: true) }
    }

    @objc private func changeEdge(_ sender: NSMenuItem) {
        guard hooks.editor == nil else { return }
        settings.edge = (sender.representedObject as? String).flatMap(Edge.init(rawValue:))
    }

    private func applySettings() {
        let policy: NSApplication.ActivationPolicy = settings.showDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            if settings.showDock {
                NSApp.mainMenu = dockMenuBar()
            } else { NSApp.mainMenu = nil }
            NSApp.setActivationPolicy(policy)
        }
        status.isVisible = settings.showIcon
        for drawer in drawers {
            drawer.showDelay = settings.delay
            drawer.hideDelay = settings.hideDelay
            drawer.applyMode(settings.mode)
        }
        updateCursor()
    }

    @objc private func pause(_ item: NSMenuItem) {
        let end: Date? = item.tag == 0 ? nil : (item.tag < 0 ? .distantFuture : Date().addingTimeInterval(Double(item.tag)))
        settings.pause(until: end)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if settings.showDock, let front = WindowList.current.first { front.recallPeggyWindow() }
        else { showSettings() }
        return false
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            settingsWindow = BoardSettingsWindow(settings: settings, hooks: hooks, keys: hotKeys)
        }
        settingsWindow?.route.finishGuide = { [weak self] showBoard in
            guard let self, let window = settingsWindow else { return }
            let automatic = defaults.object(forKey: WelcomePlan.flag) == nil
            defaults.set(true, forKey: WelcomePlan.flag)
            window.route.guide = nil
            if showBoard || automatic { window.close() }
            if showBoard { current?.show(manual: true) }
        }
        settingsWindow?.delegate = self
        settingsWindow?.recallPeggyWindow()
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === settingsWindow {
            if settingsWindow?.route.guide != nil { defaults.set(true, forKey: WelcomePlan.flag) }
            settingsWindow = nil
        }
    }

    @objc private func showPegs() {
        showSettings()
        settingsWindow?.route.guide = nil
        settingsWindow?.route.page = .pegs
    }

    @objc private func showShortcuts() {
        showSettings()
        settingsWindow?.route.guide = nil
        settingsWindow?.route.page = .keys
    }

    @objc private func translateSelection() { hooks.translator.start(input: false) }
    @objc private func translateInput() { hooks.translator.start(input: true) }
    @objc private func stopAwake() { hooks.awake.stop() }
    @objc private func resumeAwake() { hooks.awake.start(hooks.awake.minutes) }
    @objc private func changeDisplay() { hooks.awake.changeDisplay() }
    @objc private func startAwake(_ sender: NSMenuItem) { hooks.awake.start(sender.tag) }

    private func awakeMenu() -> NSMenuItem {
        let awake = hooks.awake
        let root = NSMenuItem(title: awake.active ? "防休眠 · " + awake.remaining : "防休眠", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.addItem(withTitle: awake.active ? "关闭防休眠" : "开启防休眠", action: awake.active ? #selector(stopAwake) : #selector(resumeAwake), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: awake.active ? "重新计时" : "选择时长并开启"))
        for minutes in Awake.choices {
            let item = menu.addItem(withTitle: Awake.title(minutes), action: #selector(startAwake(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            item.state = minutes == awake.minutes ? .on : .off
        }
        menu.addItem(.separator())
        let display = menu.addItem(withTitle: "保持屏幕常亮", action: #selector(changeDisplay), keyEquivalent: "")
        display.target = self
        display.state = awake.display ? .on : .off
        root.submenu = menu
        return root
    }

    @objc private func openQR() { hooks.launch(.qr) }
    @objc private func openJSON() { hooks.launch(.json) }
    @objc private func openDiff() { hooks.launch(.diff) }
    @objc private func openScratch() { hooks.scratch.open() }
    @objc private func openShelf() { hooks.shelf.open() }
    @objc private func takeColor() { hooks.screenshot.start(.pickColor) }
    @objc private func collectColors() { hooks.screenshot.start(.pickSeries) }
    @objc private func openColors() { hooks.screenshot.colors.open() }
    @objc private func takeText() { hooks.screenshot.start(.ocr) }
    @objc private func reviewText() { hooks.screenshot.start(.ocrReview) }
    @objc private func liveInk() { hooks.screenshot.start(.liveInk) }
    @objc private func takeShot() { hooks.screenshot.start(.screenshot) }
    @objc private func openShotBoard() { hooks.canvas.open() }
    @objc private func clipboard() { hooks.history.open() }
    @objc private func pasteNext() { hooks.history.pasteNext() }
    @objc private func resumeClips() { hooks.history.store.record(true) }
    @objc private func pauseClips() { hooks.history.store.record(false) }

    @objc private func quickTodo() { hooks.quickAdd() }

    @objc private func showAccess() { AccessibilityAccess.show() }

    private func dockMenuBar() -> NSMenu {
        let bar = NSMenu()
        let app = NSMenu(title: "Peggy")
        app.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 Peggy", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h").target = NSApp
        app.addItem(withTitle: "退出 Peggy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = app
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        let windows = NSMenu(title: "窗口")
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windows.addItem(.separator())
        windows.delegate = self
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = windows
        return bar
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        while menu.numberOfItems > 3 { menu.removeItem(at: 3) }
        let list = WindowList.menu()
        for item in list.items {
            list.removeItem(item)
            menu.addItem(item)
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = WindowList.menu()
        menu.addItem(.separator())
        menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: "").target = self
        return menu
    }

    private func openMenu() {
        menuOpen = true
        defer { menuOpen = false; updateCursor() }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            return item
        }
        _ = add(current?.expanded == true ? "收起洞洞板" : "展开洞洞板", #selector(toggle))
        let windows = WindowList.menu()
        menu.addItem(withTitle: windows.title, action: nil, keyEquivalent: "").submenu = windows
        menu.addItem(.separator())
        if hooks.enabled(.qr) {
            _ = add("二维码…", #selector(openQR))
        }
        if hooks.enabled(.json) { _ = add("JSON 工具…", #selector(openJSON)) }
        if hooks.enabled(.diff) { _ = add("文本对比…", #selector(openDiff)) }
        if hooks.enabled(.scratch) {
            _ = add("草稿纸…", #selector(openScratch))
        }
        if hooks.enabled(.awake) {
            menu.addItem(awakeMenu())
        }
        if hooks.enabled(.shelf) {
            _ = add("文件中转…", #selector(openShelf))
        }
        if hooks.enabled(.liveInk) {
            _ = add("屏幕标注", #selector(liveInk))
        }
        if hooks.enabled(.screenshot) {
            _ = add("截图…", #selector(takeShot))
        }
        if hooks.enabled(.pickColor) {
            _ = add("取色…", #selector(takeColor))
            _ = add("连续取色…", #selector(collectColors))
            _ = add("我的色板…", #selector(openColors))
        }
        if hooks.enabled(.ocr) {
            _ = add("取字并查看…", #selector(takeText))
            _ = add("交互取字…", #selector(reviewText))
        }
        if hooks.enabled(.translation) {
            _ = add("划词翻译", #selector(translateSelection))
            _ = add("输入翻译…", #selector(translateInput))
        }
        if hooks.enabled(.canvas) {
            _ = add("摊开画板", #selector(openShotBoard))
        }
        if hooks.enabled(.todo) {
            _ = add("快速添加待办…", #selector(quickTodo))
        }
        if hooks.enabled(.clipboard) {
            _ = add("剪贴板历史…", #selector(clipboard))
            if hooks.history.store.policy.recording {
                _ = add("暂停剪贴板记录", #selector(pauseClips))
            } else if !hooks.history.store.items.isEmpty {
                _ = add("恢复剪贴板记录", #selector(resumeClips))
            }
            if !hooks.history.store.queue.isEmpty { _ = add("粘贴下一条", #selector(pasteNext)) }
        }
        menu.addItem(.separator())
        _ = add("挂件管理…", #selector(showPegs))
        _ = add("设置…", #selector(showSettings))
        _ = add(hotKeys.issues.isEmpty ? "全局快捷键…" : "全局快捷键…（有冲突）", #selector(showShortcuts))
        _ = add(AccessibilityAccess.menuTitle, #selector(showAccess))
        if settings.paused { menu.addItem(.sectionHeader(title: settings.reason)) }
        if settings.manualUntil != nil {
            add("恢复边缘唤起", #selector(pause(_:))).tag = 0
        } else {
            let choices = NSMenu()
            for (title, duration) in [("15 分钟", 900), ("1 小时", 3600), ("直到手动恢复", -1)] {
                let item = choices.addItem(withTitle: title, action: #selector(pause(_:)), keyEquivalent: "")
                item.target = self
                item.tag = duration
            }
            menu.addItem(withTitle: "暂停边缘唤起", action: nil, keyEquivalent: "").submenu = choices
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "停靠位置"))
        for edge in [nil] + Edge.allCases.map(Optional.some) {
            let item = add(edge?.title ?? "自动 · 外侧边缘", #selector(changeEdge(_:)))
            item.representedObject = edge?.rawValue
            item.state = settings.edge == edge ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Peggy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

@main
enum Launcher {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == "--ocr-worker" {
            do { try OCRWorker.perform() } catch { exit(1) }
            return
        }
        let app = NSApplication.shared
        let delegate = PeggyApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
