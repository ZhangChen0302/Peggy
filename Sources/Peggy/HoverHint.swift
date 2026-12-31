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
            let body = HintBubble(text: text, area: screen.visibleFrame.insetBy(dx: 4, dy: 4))
            let tip = body.makePanel(at: point, above: window.level)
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

/// Use the same text container for measuring and drawing, including fallback
/// fonts for key symbols and unbroken file paths.
final class HintBubble: NSVisualEffectView {
    private let area: CGRect
    let label = NSTextView(frame: .zero)

    init(text: String, area: CGRect) {
        self.area = area
        super.init(frame: .zero)
        material = .toolTip
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.masksToBounds = true

        label.isEditable = false
        label.isSelectable = false
        label.drawsBackground = false
        label.isVerticallyResizable = false
        label.textContainerInset = .zero
        let container = label.textContainer!
        let layout = label.layoutManager!
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byWordWrapping
        label.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor
        ]))
        let available = max(1, floor(area.width) - 20)
        func measure(_ width: CGFloat) -> CGSize {
            container.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
            layout.ensureLayout(for: container)
            return layout.usedRect(for: container).size
        }
        var limit = min(350, available)
        var used = measure(limit)
        if used.height + 10 > area.height && limit < available {
            limit = available
            used = measure(limit)
        }
        let width = min(limit, ceil(used.width) + 2)
        let height = max(16, ceil(used.height))
        frame.size = CGSize(width: width + 20, height: min(height + 10, area.height))
        label.frame = CGRect(x: 10, y: 5, width: width, height: height)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func makePanel(at point: CGPoint, above level: NSWindow.Level) -> NSPanel {
        let box = placement(at: point)
        let tip = NSPanel(contentRect: box, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        tip.isOpaque = false
        tip.backgroundColor = .clear
        tip.ignoresMouseEvents = true
        tip.hidesOnDeactivate = false
        tip.animationBehavior = .none
        tip.level = .init(rawValue: level.rawValue + 1)
        tip.contentView = self
        return tip
    }

    func placement(at point: CGPoint) -> CGRect {
        let x = min(max(area.minX, point.x + 8), area.maxX - frame.width)
        let below = point.y - 20 - frame.height
        let y = below >= area.minY ? below : min(point.y + 16, area.maxY - frame.height)
        return CGRect(origin: CGPoint(x: x, y: max(area.minY, y)), size: frame.size)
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
