import SwiftUI
import PeggyCore

extension NSScreen {
    var peggyDisplayID: UInt32 {
        (deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

enum ToolKind: String {
    case board, json, diff, scratch, shelf, colors, qr, ocr, settings, translationSettings, preview, longShot
}

@MainActor
final class ToolAccessory: NSTitlebarAccessoryViewController {
    private weak var host: NSWindow?
    private var key = ""
    private static let testing = ProcessInfo.processInfo.arguments.contains("--smoke-test")
    private static let defaults = testing ? UserDefaults(suiteName: "local.peggy.smoke.windows")! : .standard
    private(set) var pinned = false
    private let button = HintButton()

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 38, height: 22))
        button.frame = NSRect(x: 0, y: 0, width: 30, height: 22)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(toggle)
        button.bezelStyle = .accessoryBarAction
        view.addSubview(button)
        updateButton()
    }

    func attach(to window: NSWindow, kind: ToolKind, preferred: NSScreen?, cascade: CGFloat) {
        host = window
        key = "placement.v1." + kind.rawValue
        layoutAttribute = .right
        window.addTitlebarAccessoryViewController(self)
        NotificationCenter.default.addObserver(self, selector: #selector(updateButton), name: Appearance.changed, object: nil)
        let center = NotificationCenter.default
        for event in [NSWindow.willCloseNotification, NSWindow.didEndLiveResizeNotification, NSWindow.willMiniaturizeNotification] {
            center.addObserver(self, selector: #selector(save(_:)), name: event, object: window)
        }
        center.addObserver(self, selector: #selector(save(_:)), name: NSApplication.willTerminateNotification, object: nil)
        let saved = Self.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WindowPlacement.self, from: $0) }
        let previous = NSScreen.screens.first { $0.peggyDisplayID == saved?.display }
        let pointer = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let screen = preferred ?? previous ?? pointer ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        var rect = window.frame
        if let saved {
            rect = saved.restored(in: area, center: kind == .ocr || previous == nil,
                                  fixedSize: window.styleMask.contains(.resizable) ? nil : window.frame.size)
        } else if kind == .scratch && !Self.testing && window.setFrameUsingName("PeggyDrafts") {
            window.ensureReachable()
            return
        } else {
            rect.origin = CGPoint(x: area.midX - rect.width / 2, y: area.midY - rect.height / 2)
        }
        window.setFrame(WindowPlacement.fit(rect.offsetBy(dx: cascade, dy: -cascade), in: area), display: false)
    }

    @objc private func save(_ event: Notification) {
        guard let host else { return }
        defer {
            if event.name == NSWindow.willCloseNotification {
                pinned = false
                host.level = .normal
                updateButton()
            }
        }
        guard !host.styleMask.contains(.fullScreen), !host.isMiniaturized,
              event.name != NSApplication.willTerminateNotification || host.isVisible,
              let screen = host.screen else { return }
        let location = WindowPlacement(frame: host.frame, display: screen.peggyDisplayID, area: screen.visibleFrame)
        if let data = try? JSONEncoder().encode(location) { Self.defaults.set(data, forKey: key) }
    }

    @objc func toggle() {
        pinned.toggle()
        host?.level = pinned ? .floating : .normal
        updateButton()
    }

    @objc private func updateButton() {
        let label = pinned ? "取消置顶" : "置顶此窗口"
        button.image = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: label)
        button.contentTintColor = pinned ? NSColor(Color.peggyAccent) : .secondaryLabelColor
        button.hint = label
        button.setAccessibilityLabel(label)
    }
}

extension NSWindow {
    var toolAccessory: ToolAccessory? {
        titlebarAccessoryViewControllers.compactMap { $0 as? ToolAccessory }.first
    }

    func prepareTool(_ kind: ToolKind, screen: NSScreen? = nil, cascade: CGFloat = 0) {
        styleMask.insert(.miniaturizable)
        ToolAccessory().attach(to: self, kind: kind, preferred: screen, cascade: cascade)
    }

    func ensureReachable() {
        guard !isMiniaturized, !styleMask.contains(.fullScreen) else { return }
        let areas = NSScreen.screens.map(\.visibleFrame)
        let pointer = NSEvent.mouseLocation
        guard let area = WindowPlacement.recoveryArea(for: frame, areas: areas, pointer: pointer) else { return }
        var rect = frame
        if !area.intersects(rect) {
            rect.origin = CGPoint(x: area.midX - rect.width / 2, y: area.midY - rect.height / 2)
        }
        if styleMask.contains(.resizable) { rect = WindowPlacement.fit(rect, in: area) }
        else {
            rect.origin.x = max(area.minX, min(area.maxX - rect.width, rect.minX))
            rect.origin.y = min(area.maxY - rect.height, max(area.minY, rect.minY))
        }
        if rect != frame { setFrame(rect, display: true) }
    }

    // Accessory mode has no Edit menu. Keep menu commands away from sheets and IME composition.
    func handleEditingKey(_ event: NSEvent) -> Bool {
        guard attachedSheet == nil, let editor = firstResponder as? NSTextView,
              !editor.hasMarkedText() else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == [.command, .shift], event.keyCode == 6, let undo = editor.undoManager {
            undo.redo()
            return true
        }
        guard flags == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": editor.selectAll(nil)
        case "c" where editor.selectedRange().length > 0: editor.copy(nil)
        case "v" where editor.isEditable: editor.paste(nil)
        case "x" where editor.isEditable: editor.cut(nil)
        case "z" where editor.isEditable: editor.undoManager?.undo()
        default: return false
        }
        return true
    }

    func handleToolKey(_ event: NSEvent) -> Bool {
        guard peggyLabel != nil, attachedSheet == nil,
              event.modifierFlags.intersection([.command,.shift,.control,.option]) == .command else { return false }
        switch event.keyCode {
        case 13: performClose(nil)
        case 46 where styleMask.contains(.miniaturizable): miniaturize(nil)
        default: return false
        }
        return true
    }
}

struct PanelDragArea: NSViewRepresentable {
    final class Handle: NSView {
        private var anchor: CGPoint?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) { anchor = event.locationInWindow }
        override func mouseDragged(with event: NSEvent) {
            guard let window, let anchor else { return }
            let cursor = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(CGPoint(x: cursor.x - anchor.x, y: cursor.y - anchor.y))
        }
        override func mouseUp(with event: NSEvent) {
            guard anchor != nil else { return }
            anchor = nil
            window?.ensureReachable()
        }
    }
    func makeNSView(context: Context) -> Handle {
        let view = Handle()
        view.toolTip = "拖动窗口"
        return view
    }
    func updateNSView(_ view: Handle, context: Context) {}
}
