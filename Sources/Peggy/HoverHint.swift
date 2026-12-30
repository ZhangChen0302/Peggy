import SwiftUI

// One non-interactive label per app, including non-key floating panels.
@MainActor
final class HoverHint {
    static let shared = HoverHint()
    private weak var owner: NSView?
    private var pending: Task<Void, Never>?
    private var panel: NSPanel?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    var visible: Bool { panel?.isVisible == true }

    func enter(_ view: NSView, text: String) {
        dismiss()
        owner = view
        NSCursor.pointingHand.set()
        guard !text.isEmpty else { return }
        guard let host = view.window else { dismiss(); return }
        for event in [NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification,
                      NSWindow.didMoveNotification, NSWindow.willStartLiveResizeNotification,
                      NSWindow.didResignKeyNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: event, object: host, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            })
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { event in
            self.dismiss()
            return event
        }
        pending = Task { [weak view] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let point = NSEvent.mouseLocation
            guard let view, let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor,
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? window.screen,
                  view.visibleRect.contains(view.convert(window.convertPoint(fromScreen: point), from: nil))
            else { dismiss(); return }
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 12)
            label.lineBreakMode = .byTruncatingTail
            let width = min(370, ceil(label.intrinsicContentSize.width) + 18)
            let area = screen.visibleFrame.insetBy(dx: 4, dy: 4)
            let x = max(area.minX, min(point.x + 8, area.maxX - width))
            let y = point.y - 46 < area.minY ? point.y + 16 : point.y - 46
            let box = NSRect(x: x, y: y, width: width, height: 26)
            let tip = CaptureHelperPanel(contentRect: box, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            tip.isOpaque = false
            tip.backgroundColor = .clear
            tip.ignoresMouseEvents = true
            tip.hidesOnDeactivate = false
            tip.animationBehavior = .none
            tip.level = .init(rawValue: window.level.rawValue + 1)
            let body = NSVisualEffectView(frame: NSRect(origin: .zero, size: box.size))
            body.material = .toolTip
            body.state = .active
            body.wantsLayer = true
            body.layer?.cornerRadius = 7
            body.layer?.masksToBounds = true
            label.frame = NSRect(x: 9, y: 5, width: width - 18, height: 16)
            body.addSubview(label)
            tip.contentView = body
            window.addChildWindow(tip, ordered: .above)
            panel = tip
            tip.orderFrontRegardless()
        }
    }

    func leave(_ view: NSView) {
        if owner === view { dismiss() }
    }

    func dismiss(in window: NSWindow) {
        if owner?.window === window { dismiss() }
    }

    private func dismiss() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        pending?.cancel()
        pending = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let panel { panel.parent?.removeChildWindow(panel); panel.orderOut(nil); self.panel = nil }
        if owner != nil && NSCursor.current == .pointingHand { NSCursor.arrow.set() }
        owner = nil
    }
}

final class HintRegion: NSView {
    var text = ""
    var enabled = true { didSet { if !enabled { HoverHint.shared.leave(self) } } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .cursorUpdate], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func cursorUpdate(with event: NSEvent) { if enabled { NSCursor.pointingHand.set() } }
    override func mouseEntered(with event: NSEvent) { if enabled { HoverHint.shared.enter(self, text: text) } }
    override func mouseExited(with event: NSEvent) { HoverHint.shared.leave(self) }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        HoverHint.shared.leave(self)
        super.viewWillMove(toWindow: newWindow)
    }
    override func viewDidHide() { HoverHint.shared.leave(self); super.viewDidHide() }
}

private struct ButtonHint: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> HintRegion { HintRegion(frame: .zero) }
    func updateNSView(_ view: HintRegion, context: Context) {
        view.text = text
        view.enabled = context.environment.isEnabled
    }
}

extension View {
    func actionHint(_ text: String) -> some View {
        overlay(ButtonHint(text: text).allowsHitTesting(false)).accessibilityHint(Text(text))
    }
}

class HintButton: NSButton {
    private let region = HintRegion(frame: .zero)
    var hint: String = "" {
        didSet {
            region.text = hint
            setAccessibilityHelp(hint)
            if region.superview == nil {
                region.frame = bounds
                region.autoresizingMask = [.width, .height]
                addSubview(region)
            }
        }
    }
    override var isEnabled: Bool { didSet { region.enabled = isEnabled } }
}
