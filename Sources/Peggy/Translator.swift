import SwiftUI

@MainActor
final class Translator: NSObject, NSWindowDelegate {
    let defaults: UserDefaults
    private let testing = ProcessInfo.processInfo.arguments.contains("--smoke-test")
    private var monitor: Any?
    private var selectionTask: Task<Void, Never>?
    private var icon: NSPanel?
    private var expiry: Task<Void, Never>?
    private(set) var preferences: NSWindow?
    private var panels: [ReadPanel] = []
    var last: ReadPanel? { panels.last }
    var service: ChatTranslation {
        ChatTranslation(address: defaults.string(forKey: "translation.url") ?? "",
                        model: defaults.string(forKey: "translation.model") ?? "")
    }
    var mode: ReadingMode {
        get { ReadingMode(rawValue: defaults.string(forKey: "translation.mode") ?? "") ?? .ask }
        set { defaults.set(newValue.rawValue, forKey: "translation.mode") }
    }
    var compareAI: Bool { defaults.bool(forKey: "translation.compareAI") }
    var hasDeepL: Bool { defaults.bool(forKey: "translation.deepL") }
    var copyFallback: Bool { !defaults.bool(forKey: "translation.noCopy") }
    var showIcon: Bool { defaults.bool(forKey: "translation.icon") }
    private let store: () -> ClipStore?
    init(defaults: UserDefaults, store: @escaping () -> ClipStore?) {
        self.defaults = defaults
        self.store = store
    }

    private var enabled: Bool { !(defaults.stringArray(forKey: "disabledPegs.v1") ?? []).contains("translation") }
    func setEnabled(_ on: Bool) {
        if !on {
            selectionTask?.cancel()
            for panel in panels { panel.close() }
            closeSettings()
        }
        configureIcon()
    }
    func configureIcon() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        hideIcon()
        guard enabled, !testing, showIcon else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return }
            if event.type == .leftMouseUp {
                if self.dragged || event.clickCount > 1 { self.read(probe: true) }
            } else {
                self.down = NSEvent.mouseLocation
                self.hideIcon()
                self.selectionTask?.cancel()
            }
        }
    }
    private var down = CGPoint.zero
    private var dragged: Bool {
        hypot(NSEvent.mouseLocation.x - down.x, NSEvent.mouseLocation.y - down.y) > 4
    }
    private func hideIcon() {
        expiry?.cancel()
        icon?.orderOut(nil)
        icon = nil
    }
    func start(input: Bool) {
        guard enabled else { return }
        selectionTask?.cancel()
        hideIcon()
        if input || testing { present(TextSelection(), at: NSEvent.mouseLocation) }
        else { read(probe: false) }
    }
    private func read(probe: Bool) {
        selectionTask?.cancel()
        let p = NSEvent.mouseLocation
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else {
            if !probe { present(TextSelection(), at: p) }
            return
        }
        let pid = app.processIdentifier
        let electron = app.bundleIdentifier == "com.stablyai.orca" || app.bundleURL.map {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
        } == true
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        selectionTask = Task { [weak self] in
            if probe { try? await Task.sleep(for: .milliseconds(140)) }
            guard !Task.isCancelled else { return }
            var selected = await Task.detached(priority: .userInitiated) {
                TextSelection.read(pid: pid, screenTop: top, probe: probe, electron: electron)
            }.value
            guard !Task.isCancelled, let self, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            if probe {
                guard self.showIcon, selected.hint == nil || (selected.canCopy && self.copyFallback && electron) else { return }
                if !electron, let rect = selected.rect, !rect.insetBy(dx: -30, dy: -30).contains(p) { return }
                self.offer(at: p, pid: pid)
            } else {
                if selected.canCopy, self.copyFallback, electron, let store = self.store(),
                   let source = app.bundleIdentifier,
                   let text = await SelectionCopy.read(pid: pid, store: store, source: source) {
                    selected = TextSelection(text: text, confirm: true)
                }
                guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                self.present(selected, at: p)
            }
        }
    }
    private func offer(at p: CGPoint, pid: pid_t) {
        hideIcon()
        let panel = CaptureHelperPanel(contentRect: CGRect(x: 0, y: 0, width: 34, height: 34),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: Button { [weak self] in
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { self?.hideIcon(); return }
            self?.start(input: false)
        } label: {
            Image(systemName: "character.bubble").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(Color.indigo.gradient, in: Circle())
        }.buttonStyle(.plain).actionHint("翻译选中文字"))
        panel.setFrame(Self.position(size: CGSize(width: 34, height: 34), at: p, rect: nil), display: false)
        icon = panel
        panel.orderFrontRegardless()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.hideIcon()
        }
    }
    static func position(size: CGSize, at p: CGPoint, rect: CGRect?) -> CGRect {
        let point = rect.map { CGPoint(x: $0.midX, y: $0.midY) } ?? p
        let area = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame.insetBy(dx: 8, dy: 8) ?? .zero
        let anchor = rect ?? CGRect(origin: point, size: .zero)
        let y = anchor.minY - size.height - 10
        return CGRect(x: max(area.minX, min(area.maxX - size.width, anchor.minX + 8)),
                      y: max(area.minY, min(area.maxY - size.height, y < area.minY ? anchor.maxY + 10 : y)),
                      width: min(size.width, area.width), height: min(size.height, area.height))
    }

    func present(_ selection: TextSelection, at p: CGPoint) {
        guard enabled else { return }
        for panel in panels where !panel.model.pinned { panel.close() }
        let model = ReadModel(owner: self, selection: selection, testing: testing)
        let panel = ReadPanel(model)
        model.panel = panel
        panel.delegate = self
        panel.peggyLabel = "翻译"
        panels.append(panel)
        var location = p
        var rect = selection.rect
        if let pinned = panels.dropLast().last(where: { $0.model.pinned }),
           pinned.frame.intersects(Self.position(size: panel.preferredSize, at: p, rect: rect)) {
            let right = pinned.frame.maxX + 4
            let width = panel.preferredSize.width
            location.x = right + width + 16 <= (pinned.screen?.visibleFrame.maxX ?? 0) ? right : pinned.frame.minX - width - 20
            location.y = pinned.frame.maxY + 10
            rect = nil
        }
        panel.place(location, rect: rect)
        let host = PopupHost(rootView: ReadCard(model: model))
        host.sizingOptions = [.minSize]
        panel.contentView = host
        panel.resize()
        panel.makeKeyAndOrderFront(nil)
    }

    func closeSettings() { preferences?.close() }
    func apply(_ next: ChatTranslation, icon: Bool, full: Bool) {
        defaults.set(next.address, forKey: "translation.url")
        defaults.set(next.model, forKey: "translation.model")
        defaults.set(icon, forKey: "translation.icon")
        defaults.set(full, forKey: "translation.full")
        for panel in panels {
            panel.model.changeService(next)
        }
        configureIcon()
        closeSettings()
    }

    func settings() {
        if preferences == nil {
            let window = TranslationWindow(contentRect: CGRect(x: 0, y: 0, width: 484, height: service.valid ? 676 : 334),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "翻译设置"
            window.peggyLabel = "翻译设置"
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: ReadSettings(owner: self))
            host.sizingOptions = [.minSize]
            window.contentView = host
            window.delegate = self
            window.prepareTool(.translationSettings)
            preferences = window
        }
        preferences?.recallPeggyWindow()
    }
    func windowDidEndLiveResize(_ notification: Notification) {
        (notification.object as? ReadPanel)?.rememberSize()
    }
    func windowWillClose(_ notification: Notification) {
        if let panel = notification.object as? ReadPanel {
            panel.dismissal?.cancel()
            panel.model.stop()
            panels.removeAll { $0 === panel }
            panel.contentView = nil
        } else { preferences = nil }
    }
    func windowDidResignKey(_ notification: Notification) {
        guard let panel = notification.object as? ReadPanel, !panel.model.pinned,
              panel.attachedSheet == nil, panel.model.query != nil, !panel.model.editing, preferences == nil else { return }
        // Focus can briefly leave a nonactivating panel during a menu or Space transition.
        guard !panel.model.busy else { return }
        panel.dismissal?.cancel()
        panel.dismissal = Task { [weak panel, weak self] in
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            guard let self, let panel, !panel.isKeyWindow, panel.isVisible,
                  !panel.model.pinned, !panel.model.busy, !panel.model.editing,
                  panel.attachedSheet == nil, self.preferences == nil else { return }
            panel.close()
        }
    }
}

final class ReadPanel: TranslationWindow {
    var dismissal: Task<Void, Never>?
    override func becomeKey() {
        dismissal?.cancel()
        super.becomeKey()
    }
    let model: ReadModel
    static let minimum = CGSize(width: 360, height: 206)
    private var anchor = CGPoint.zero
    private var selection: CGRect?
    override var canBecomeKey: Bool { true }
    init(_ model: ReadModel) {
        self.model = model
        super.init(contentRect: CGRect(x: 0, y: 0, width: 382, height: 252),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        for expanded in [false, true] {
            if let raw = model.owner?.defaults.string(forKey: Self.sizeKey(expanded)) {
                let size = NSSizeFromString(raw)
                if size.width >= Self.minimum.width && size.height >= Self.minimum.height { sizes[expanded] = size }
            }
        }
        isReleasedWhenClosed = false
        animationBehavior = .none
        backgroundColor = .clear
        isOpaque = false
        isMovableByWindowBackground = true
        hasShadow = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }
    func place(_ p: CGPoint, rect: CGRect?) { anchor = p; selection = rect }
    private var draggedTopLeft: CGPoint?
    private var grabOffset: CGPoint?
    func beginDrag(at point: CGPoint) {
        grabOffset = CGPoint(x: point.x, y: frame.height - point.y)
    }
    func moveDrag(to point: CGPoint) {
        guard let offset = grabOffset else { return }
        let pointer = convertPoint(toScreen: point)
        let top = CGPoint(x: pointer.x - offset.x, y: pointer.y + offset.y)
        draggedTopLeft = top
        setFrameTopLeftPoint(top)
    }
    func endDrag() {
        grabOffset = nil
        resize()
    }
    private var contentHeight: CGFloat = 162
    func fit(_ height: CGFloat) {
        guard abs(height - contentHeight) > 1 else { return }
        contentHeight = height
        resize()
    }
    private var sizes: [Bool: CGSize] = [:]
    static func sizeKey(_ expanded: Bool) -> String {
        expanded ? "translation.expandedSize" : "translation.compactSize"
    }
    func rememberSize() {
        draggedTopLeft = CGPoint(x: frame.minX, y: frame.maxY)
        sizes[model.expanded] = frame.size
        model.owner?.defaults.set(NSStringFromSize(frame.size), forKey: Self.sizeKey(model.expanded))
    }
    func resetSize() {
        sizes[model.expanded] = nil
        model.owner?.defaults.removeObject(forKey: Self.sizeKey(model.expanded))
        resize()
    }
    var preferredSize: CGSize {
        if let size = sizes[model.expanded] { return size }
        let height = model.editing ? 252 : min(model.expanded ? 520 : 290, max(206, ceil(contentHeight) + 104))
        return CGSize(width: model.expanded ? 474 : 382, height: height)
    }
    func resize() {
        guard grabOffset == nil, !corners.active, !inLiveResize else { return }
        let size = preferredSize
        if let point = draggedTopLeft, let area = screen?.visibleFrame {
            let width = min(size.width, area.width)
            let height = min(size.height, area.height)
            let x = min(max(point.x, area.minX), area.maxX - width)
            let y = min(max(point.y - height, area.minY), area.maxY - height)
            setFrame(CGRect(x: x, y: y, width: width, height: height), display: true)
        } else {
            setFrame(Translator.position(size: size, at: anchor, rect: selection), display: true)
        }
    }
    private let corners = PanelCorners()
    override func sendEvent(_ event: NSEvent) {
        if corners.handle(event, in: self, minimum: Self.minimum, finished: rememberSize) { return }
        if event.type == .keyDown && event.keyCode == 53 && (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if !model.pinned { close() } else { model.pinned = false }
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class ReadModel: ObservableObject {
    weak var owner: Translator?
    weak var panel: ReadPanel?
    let testing: Bool
    @Published var input: String
    @Published var hint: String?
    @Published var editing: Bool
    @Published var expanded: Bool { didSet { panel?.resize() } }
    @Published var pinned = false
    @Published var target: ReadingLanguage = .auto
    @Published var query: ReadingQuery?
    @Published var result: String?
    @Published var failure: String?
    @Published var onlineError: String?
    @Published var requesting = false
    @Published var service: ChatTranslation
    private var task: Task<Void, Never>?
    private var requestID = UUID()
    @Published var engine: ReadingEngine?
    @Published private(set) var answers: [ReadingEngine: String] = [:]
    private var webTask: Task<Void, Never>?
    var busy: Bool { requesting || (engine == .apple && query != nil && result == nil && failure == nil) }

    init(owner: Translator, selection: TextSelection, testing: Bool) {
        self.owner = owner
        self.testing = testing
        input = selection.text
        hint = selection.hint ?? (selection.confirm ? "已通过临时复制取词，请确认后按回车。" : nil)
        editing = selection.text.isEmpty || selection.confirm
        service = owner.service
        expanded = selection.text.count > 90 || owner.defaults.bool(forKey: "translation.full")
        if !editing { submit() }
    }
    func stop() {
        webTask?.cancel()
        webTask = nil
        engine = nil
        task?.cancel()
        task = nil
        requestID = UUID()
        requesting = false
        query = nil
    }
    func submit(using override: ReadingEngine? = nil) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 12000 else {
            hint = "请输入 1 至 12,000 字。"
            return
        }
        let next = ReadingQuery(text, target: target)
        let switching = override != nil && query?.text == text && query?.target == next.target
        if !switching {
            answers.removeAll()
            onlineError = nil
        }
        if override == .ai { onlineError = nil }
        stop()
        editing = false
        panel?.resize()
        hint = nil
        result = nil
        failure = nil
        query = next
        let selected: ReadingEngine?
        switch owner?.mode ?? .ask {
        case .ask: selected = override
        case .youdao: selected = override ?? (ReadingEngine.recommended(next) == .dictionary ? .dictionary : nil)
        case .deepL: selected = override ?? .deepL
        case .ai: selected = override ?? .ai
        case .apple: selected = override ?? .apple
        }
        engine = selected
        guard let selected else { return }
        if !switching && owner?.compareAI == true && selected != .ai && service.valid {
            expanded = true
            compare(next)
        }
        if let cached = answers[selected] {
            result = cached
            return
        }
        if selected == .apple {
            if next.source == next.target.identifier { result = text }
            return
        }
        guard !testing else { return }
        let client = service
        let useKey = owner?.hasDeepL == true
        webTask = Task { [weak self] in
            do {
                let value: String
                if selected == .ai || selected == .explain {
                    value = try await client.translate(next, explain: selected == .explain)
                } else {
                    value = try await selected.translate(next, useKey: useKey)
                }
                self?.accept(next.id, output: value, error: nil)
            } catch {
                self?.accept(next.id, output: nil, error: error.localizedDescription)
            }
        }
    }
    func accept(_ id: UUID, output: String?, error: String?) {
        guard id == query?.id else { return }
        if let engine, let output { answers[engine] = output }
        result = output
        failure = error
    }
    func changeService(_ next: ChatTranslation) {
        guard next.address != service.address || next.model != service.model else { return }
        task?.cancel()
        requestID = UUID()
        requesting = false
        onlineError = nil
        answers[.ai] = nil
        answers[.explain] = nil
        if engine == .ai || engine == .explain {
            stop()
            editing = true
        }
        service = next
    }

    private func compare(_ query: ReadingQuery) {
        requesting = true
        let token = requestID
        let client = service
        guard !testing else { return }
        task = Task { [weak self] in
            do {
                let answer = try await client.translate(query, explain: false)
                guard self?.requestID == token else { return }
                self?.answers[.ai] = answer
            } catch {
                guard self?.requestID == token else { return }
                self?.onlineError = error.localizedDescription
            }
            self?.requesting = false
        }
    }
}
