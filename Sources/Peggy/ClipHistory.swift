import SwiftUI
import PeggyCore

enum ClipTab: String, CaseIterable {
    case all = "全部", text = "文本", image = "图片", files = "文件", favorites = "收藏", queue = "队列"
    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .text: "text.alignleft"
        case .image: "photo"
        case .files: "doc"
        case .favorites: "star"
        case .queue: "square.stack"
        }
    }
}

@MainActor
private struct PasteTarget {
    let pid: pid_t
    let name: String
    let focus: AXUIElement

    static func capture() -> Self? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid(), let name = app.localizedName else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.12)
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
            return result
        }
        guard let value = attribute(ax, kAXFocusedUIElementAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        guard let role = attribute(element, kAXRoleAttribute) as? String,
              [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              attribute(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              attribute(element, kAXEnabledAttribute) as? Bool == true else { return nil }
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &writable) == .success,
              writable.boolValue else { return nil }
        return Self(pid: app.processIdentifier, name: name, focus: element)
    }

    func matches() -> Bool {
        guard let other = Self.capture() else { return false }
        return other.pid == pid && CFEqual(other.focus, focus)
    }

    func sendPaste() -> Bool {
        guard matches(), let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }
}

final class ClipPanel: NSPanel {
    static let minimum = CGSize(width: 560, height: 380)
    private let corners = PanelCorners()
    override func orderOut(_ sender: Any?) {
        PopupPlacement.clipboard.save(self)
        super.orderOut(sender)
    }
    var keyHandler: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil && event.keyCode == 13 && keyHandler?(event) == true { return true }
        if handleEditingKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if attachedSheet == nil, corners.handle(event, in: self, minimum: minSize) { return }
        if attachedSheet == nil, event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true,
           keyHandler?(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
final class ClipHistory: ObservableObject {
    var shelve: (([NSPasteboardWriting]) -> Void)?
    var sendImage: (CGImage, ImageAction) -> Void = { _, _ in }
    var sendText: (String, TextAction) -> Void = { _, _ in }
    let store: ClipStore
    private(set) var panel: ClipPanel?
    var listFocused = false
    @Published var query = "" { didSet { selected = nil; listFocused = false } }
    @Published var tab = ClipTab.all { didSet { selected = nil; group = ""; preview = false } }
    @Published var selected: UUID?
    @Published var preview = false
    @Published var settings = false
    @Published var group = ""
    @Published var grouping: Clip?
    @Published var groupName = ""
    @Published var confirmingClear = false
    @Published private(set) var revision = 0
    @Published private var snapshot: [UUID] = []
    private var target: PasteTarget?
    private var outside: Any?
    var pasteName: String? { store.policy.pasteInHistory ? target?.name : nil }
    var groups: [String] { Set(store.items.map(\.group).filter { !$0.isEmpty }).sorted() }

    init(_ store: ClipStore) { self.store = store }

    var results: [Clip] {
        let index = Dictionary(uniqueKeysWithValues: store.items.map { ($0.id, $0) })
        let ids = tab == .queue ? store.queue : snapshot
        return ids.compactMap { index[$0] }.filter { item in
            guard item.matches(query) else { return false }
            switch tab {
            case .text: return item.isText
            case .image: return item.kind == .image
            case .files: return item.kind == .files
            case .favorites: return item.favorite && (group.isEmpty || item.group == group)
            default: return true
            }
        }
    }

    func refresh() {
        snapshot = store.ordered.map(\.id)
        revision = store.revision
        selected = nil
        preview = false
    }

    func refreshIfEmpty() {
        if snapshot.isEmpty { refresh() }
    }

    func open() {
        if let panel { panel.recallPeggyWindow(); return }
        store.refreshAccess()
        store.capturePending()
        store.prune()
        query = ""
        tab = .all
        settings = false
        grouping = nil
        confirmingClear = false
        refresh()
        target = store.isLive && (store.policy.pasteInHistory || !store.queue.isEmpty) ? PasteTarget.capture() : nil
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        let window = ClipPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .resizable],
                               backing: .buffered, defer: false)
        panel = window
        window.level = .floating
        window.peggyLabel = "剪贴板历史"
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.keyHandler = { [weak self] in self?.key($0) ?? false }
        let host = PopupHost(rootView: ClipHistoryView(history: self, store: store))
        host.sizingOptions = [.minSize]
        window.contentView = host
        PopupPlacement.clipboard.restore(window, on: screen, size: CGSize(width: 680, height: 500),
                                         minimum: ClipPanel.minimum)
        window.makeKeyAndOrderFront(nil)
        if store.isLive {
            outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                if self?.panel?.attachedSheet == nil { self?.close() }
            }
        }
    }

    func close() {
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        if let panel { HoverHint.shared.dismiss(in: panel) }
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        target = nil
        snapshot = []
        grouping = nil
        groupName = ""
        query = ""
    }

    func assignGroup() {
        guard let item = grouping else { return }
        let name = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        store.update(item.id) { $0.favorite = true; $0.group = name }
        grouping = nil
    }

    private(set) var copyToast: NSPanel?
    private var toastTimeout: Task<Void, Never>?

    private func showCopied(on screen: NSScreen?) {
        guard let area = screen?.visibleFrame else { return }
        toastTimeout?.cancel()
        let toast = copyToast ?? CaptureHelperPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
        if copyToast == nil {
            toast.isOpaque = false
            toast.backgroundColor = .clear
            toast.ignoresMouseEvents = true
            toast.hidesOnDeactivate = false
            toast.level = .popUpMenu
            toast.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            toast.contentView = NSHostingView(rootView: HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.peggyAccent)
                Text("已复制").font(.system(size: 13, weight: .medium))
            }.padding(.horizontal, 15).padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule()).fixedSize())
            copyToast = toast
        }
        let size = toast.contentView!.fittingSize
        toast.setFrame(CGRect(x: (area.midX - size.width / 2).rounded(), y: area.minY + 56,
                              width: size.width, height: size.height), display: true)
        toast.orderFrontRegardless()
        toastTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1100)) } catch { return }
            self?.copyToast?.orderOut(nil)
            self?.copyToast = nil
        }
    }

    func choose(_ item: Clip, board: Bool = false, copyOnly: Bool = false, plain: Bool = false) {
        let paste = board ? store.policy.pasteOnBoard : store.policy.pasteInHistory
        let destination = !copyOnly && paste && store.isLive ? (board ? PasteTarget.capture() : target) : nil
        if let destination, !destination.matches() { store.message("输入位置已变化，请重新选择或仅复制"); return }
        guard store.copy(item, plain: plain) else { return }
        let screen = (!board ? panel?.screen : nil)
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if !board { close() }
        if destination == nil {
            showCopied(on: screen)
        } else if let destination, !destination.sendPaste() {
            store.message("已复制，输入位置已变化，请手动粘贴")
        } else if board { store.message("已发送粘贴") }
    }

    func pasteNext() {
        guard let item = store.next else { store.message("队列为空"); return }
        guard store.isLive, let destination = panel == nil ? PasteTarget.capture() : target,
              destination.matches() else { store.message("未找到可靠的输入位置，队列已保留"); return }
        guard store.copy(item) else { return }
        if panel != nil { close() }
        guard destination.sendPaste() else { store.message("未粘贴，队列已保留"); return }
        store.enqueue(item.id)
        store.message(store.queue.isEmpty ? "队列已完成" : "队列还剩 \(store.queue.count) 条")
    }

    private func key(_ event: NSEvent) -> Bool {
        let code = event.keyCode
        if code == 13 && event.modifierFlags.intersection([.command,.shift,.control,.option]) == .command { close(); return true }
        if code == 53 {
            if confirmingClear { confirmingClear = false }
            else if grouping != nil { grouping = nil }
            else if settings { settings = false }
            else if preview { preview = false }
            else { close() }
            return true
        }
        guard !settings, grouping == nil else { return false }
        guard [8, 125, 126, 36, 76, 49].contains(code) else { return false }
        let rows = results
        let index = rows.firstIndex { $0.id == selected } ?? 0
        guard rows.indices.contains(index) else { return false }
        let item = rows[index]
        if event.modifierFlags.contains(.command) {
            if code == 8 && (panel?.firstResponder as? NSTextView)?.selectedRange().length ?? 0 == 0 {
                choose(item, copyOnly: true)
                return true
            }
            return false
        }
        guard event.modifierFlags.intersection([.shift, .control, .option]).isEmpty else { return false }
        switch code {
        case 125, 126:
            listFocused = true
            panel?.makeFirstResponder(nil)
            selected = rows[max(0, min(rows.count - 1, index + (code == 125 ? 1 : -1)))].id
        case 36, 76: choose(item)
        case 49 where listFocused || !(panel?.firstResponder is NSTextView): preview.toggle()
        default: return false
        }
        return true
    }
}
