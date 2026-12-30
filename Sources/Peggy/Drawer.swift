import AppKit
import SwiftUI
import Combine
import PeggyCore

private final class BoardHost<Content: View>: PopupHost<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class FloatingPanel: NSPanel, CaptureHelper {
    private let corners = PanelCorners()
    var editing = false
    var newGesture: (() -> Void)?
    var handleKey: ((NSEvent) -> Bool)?
    var acceptsInput = false
    override func orderOut(_ sender: Any?) {
        if styleMask.contains(.resizable) { PopupPlacement.todo.save(self) }
        HoverHint.shared.dismiss(in: self)
        super.orderOut(sender)
    }
    override var canBecomeKey: Bool { editing || acceptsInput }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if peggyLabel != nil && handleKey?(event) == true { return true }
        if handleEditingKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if styleMask.contains(.resizable), corners.handle(event, in: self, minimum: minSize) { return }
        if editing, event.type == .leftMouseDown {
            // The grid's nested scroll view may consume the activating click
            // before SwiftUI sees the start of the gesture.
            if !isKeyWindow { makeKey() }
            newGesture?()
        }
        let handlesLayout = editing && !(firstResponder is NSTextView)
        if handlesLayout || peggyLabel != nil, event.type == .keyDown, handleKey?(event) == true { return }
        super.sendEvent(event)
    }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class Drawer {
    private(set) var screen: NSScreen
    private(set) var edge: PeggyCore.Edge
    let hooks: Hooks
    private(set) var neighbors: [CGRect]
    private let pin = PinState()
    let editor = BoardEditor()
    private var edits: AnyCancellable?
    var pinned: Bool { pin.value }
    var settings: () -> Void = {}
    var showDelay = 150
    var hideDelay = 400
    private(set) var panel: FloatingPanel?
    private(set) var expanded = false
    private(set) var bar: FloatingPanel?
    private(set) var widgetPanel: FloatingPanel?
    private(set) var previewHook: Hook?
    var previewingWidget: Bool { previewHook != nil }
    private var previewDelay: Task<Void, Never>?
    private var barOrigin: CGPoint?
    private var barDismissal: Task<Void, Never>?
    private var mode = BoardMode.board
    private var vertical: Bool { edge == .left || edge == .right }
    private var barFrame: CGRect {
        let size = QuickBar.size(count: hooks.quickItems.count, vertical: vertical, visible: screen.visibleFrame.size)
        return edge.frame(in: screen.visibleFrame, size: size, trigger: barOrigin)
    }
    private var eviction: Task<Void, Never>?
    private var pending: Task<Void, Never>?
    private var hiding: Task<Void, Never>?
    private var blocked = false
    private var generation = 0
    private(set) var trigger: CGPoint?
    private var destination = CGRect.zero
    private var tracking = false
    private var awaitingArrival = false
    var mouse: () -> CGPoint = { NSEvent.mouseLocation }

    init(screen: NSScreen, edge: PeggyCore.Edge, hooks: Hooks, neighbors: [CGRect]) {
        self.screen = screen
        self.edge = edge
        self.hooks = hooks
        self.neighbors = neighbors
        pin.screenSize = screen.visibleFrame.size
        pin.libraryOnRight = edge == .left
        edits = editor.$edit.map { $0?.draft }.removeDuplicates()
            .combineLatest(editor.$libraryOpen.removeDuplicates()).dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.resize() }
            }
    }

    var retentionPriority: Int {
        if editor.active { return 5 }
        if widgetPanel != nil && !previewingWidget { return 4 }
        if panel?.acceptsInput == true { return 3 }
        if pinned { return 2 }
        return expanded ? 1 : 0
    }

    // Keep SwiftUI edit state and the key panel alive across Dock and display changes.
    func relocate(to display: NSScreen, edge next: PeggyCore.Edge, frames: [CGRect]) {
        pending?.cancel()
        pending = nil
        hiding?.cancel()
        hiding = nil
        let changed = edge != next || screen.frame != display.frame
        if changed {
            dismissBar()
            trigger = nil
        }
        screen = display
        neighbors = frames
        edge = next
        pin.screenSize = display.visibleFrame.size
        pin.libraryOnRight = next == .left
        resize()
        if changed && mode == .persistent && !expanded { showBar(at: nil) }
        widgetPanel?.ensureReachable()
    }

    func applyMode(_ next: BoardMode) {
        guard next != mode else { return }
        mode = next
        pending?.cancel()
        pending = nil
        dismissBar()
        if !expanded && mode == .persistent { showBar(at: nil) }
    }

    private func showBar(at point: CGPoint?) {
        guard !expanded, bar == nil else { return }
        barOrigin = point
        let view = QuickBar(hooks: hooks, vertical: vertical,
            hoverWidget: { [weak self] in self?.hoverWidget($0, hook: $1) },
            openClipboard: { [weak self] in self?.openClipboard() },
            todoOpen: { [weak self] in self?.openTodo() }, expand: { [weak self] in
            self?.show(manual: true, trigger: point)
        }, settings: { [weak self] in self?.settings() })
        let window = makeWindow(view)
        bar = window
        let frame = barFrame
        let animate = point != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(animate ? offset(frame) : frame, display: false)
        window.alphaValue = animate ? 0 : 1
        window.orderFrontRegardless()
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().setFrame(frame, display: true)
                window.animator().alphaValue = 1
            }
        }
    }

    private func openClipboard() {
        guard hooks.enabled(.clipboard) else { return }
        if previewingWidget { closeWidget() }
        hooks.history.open()
    }

    func hoverWidget(_ inside: Bool, hook: Hook = .todo) {
        if !inside, let previewHook, previewHook != hook { return }
        previewDelay?.cancel()
        guard widgetPanel == nil || previewingWidget else { return }
        previewDelay = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(inside ? 240 : 210)) } catch { return }
            guard let self, self.bar != nil else { return }
            if inside && self.hooks.allows(hook.id) && self.previewHook != hook {
                if hook.isClipboard && self.hooks.history.panel != nil { return }
                self.presentWidget(preview: hook)
            }
            if !inside && self.previewingWidget { self.closeWidget() }
        }
    }

    func openTodo() {
        guard hooks.enabled(.todo) else { return }
        if let active = WindowList.current.first(where: { $0.peggyLabel == "快速待办" }) {
            active.recallPeggyWindow()
            return
        }
        if let widgetPanel, !previewingWidget {
            widgetPanel.recallPeggyWindow()
            return
        }
        presentWidget(preview: nil)
    }

    private func presentWidget(preview hook: Hook?) {
        closeWidget()
        pending?.cancel()
        pending = nil
        barDismissal?.cancel()
        barDismissal = nil
        hiding?.cancel()
        hiding = nil
        previewHook = hook
        let preview = hook != nil
        let window: FloatingPanel
        if hook?.isClipboard == true {
            let root = ClipTile(store: hooks.history.store, history: hooks.history, size: .large,
                                preview: true, open: { [weak self] in self?.openClipboard() })
                .onHover { [weak self] in self?.hoverWidget($0, hook: .clipboard) }
            window = makeWindow(root)
        } else {
            let root = TodoView(store: hooks.todos, size: .large, quick: !preview, preview: preview,
                                expand: { [weak self] in self?.openTodo() },
                                close: { [weak self] in self?.closeWidget() })
                .onHover { [weak self] inside in
                    if preview { self?.hoverWidget(inside) }
                }
            window = makeWindow(root)
        }
        widgetPanel = window
        if !preview {
            window.peggyLabel = "快速待办"
            window.handleKey = { [weak self] event in
                guard event.keyCode == 13, event.modifierFlags.intersection([.command,.shift,.control,.option]) == .command else { return false }
                self?.closeWidget()
                return true
            }
        }
        window.acceptsInput = !preview
        let area = screen.visibleFrame.insetBy(dx: 10, dy: 10)
        let size = preview ? CGSize(width: 320, height: 230) : CGSize(width: 340, height: 340)
        let anchor = bar?.frame ?? (expanded ? destination : nil)
        var frame = CGRect(x: area.midX - size.width/2, y: area.midY - size.height/2, width: size.width, height: size.height)
        if let anchor {
            frame.origin = CGPoint(x: anchor.midX - size.width/2, y: anchor.midY - size.height/2)
            switch edge {
            case .left: frame.origin.x = anchor.maxX + 8
            case .right: frame.origin.x = anchor.minX - size.width - 8
            case .top: frame.origin.y = anchor.minY - size.height - 8
            case .bottom: frame.origin.y = anchor.maxY + 8
            }
        }
        frame.origin.x = max(area.minX, min(frame.minX.rounded(), area.maxX - size.width))
        frame.origin.y = max(area.minY, min(frame.minY.rounded(), area.maxY - size.height))
        if preview {
            window.setFrame(frame, display: true)
            window.orderFrontRegardless()
        } else {
            window.styleMask.insert(.resizable)
            PopupPlacement.todo.restore(window, on: screen, size: size, minimum: CGSize(width: 320, height: 280), initial: frame)
            window.makeKeyAndOrderFront(nil)
        }
    }

    func closeWidget() {
        previewDelay?.cancel()
        previewDelay = nil
        guard let window = widgetPanel else { return }
        window.orderOut(nil)
        widgetPanel = nil
        previewHook = nil
        if expanded || bar != nil { moved(mouse(), enabled: true) }
    }

    private var todoHint: FloatingPanel?

    func showTodoHint(_ message: String?) {
        todoHint?.orderOut(nil)
        todoHint = nil
        guard let message, widgetPanel == nil,
              !(expanded && !editor.active && hooks.items.contains(where: { $0.isTodo })) else { return }
        let hint = makeWindow(Text(message).font(.system(size: 13, weight: .medium)))
        hint.ignoresMouseEvents = true
        let area = screen.visibleFrame
        hint.setFrame(CGRect(x: area.midX - 133, y: area.minY + 54, width: 266, height: 42), display: true)
        hint.orderFrontRegardless()
        todoHint = hint
    }

    func showClipHint(_ message: String?) {
        guard let message else { clipHint?.orderOut(nil); clipHint = nil; return }
        let hint = makeWindow(Text(message).font(.system(size: 13, weight: .medium)))
        clipHint?.orderOut(nil)
        hint.ignoresMouseEvents = true
        let area = screen.visibleFrame
        hint.setFrame(CGRect(x: area.midX - 158, y: area.minY + 54, width: 316, height: 42), display: true)
        hint.orderFrontRegardless()
        clipHint = hint
    }
    private var clipHint: FloatingPanel?

    private func focusTodo(_ focus: Bool) {
        guard !editor.active, expanded, let panel else { return }
        panel.acceptsInput = focus
        if focus {
            hiding?.cancel()
            hiding = nil
            panel.makeKey()
        } else {
            if panel.isKeyWindow { panel.resignKey() }
            moved(mouse(), enabled: false)
        }
    }

    private func dismissBar() {
        previewDelay?.cancel()
        if previewingWidget { closeWidget() }
        barDismissal?.cancel()
        barDismissal = nil
        bar?.orderOut(nil)
        bar = nil
    }

    private func trackBar(_ point: CGPoint, enabled: Bool, window: NSPanel) {
        guard mode == .quick else { return }
        guard enabled else { dismissBar(); return }
        if edge.retains(point, panel: window.frame, screen: screen.frame) {
            barDismissal?.cancel()
            barDismissal = nil
        } else if barDismissal == nil {
            barDismissal = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(self?.hideDelay ?? 400)) }
                catch { return }
                guard let self, let bar = self.bar else { return }
                self.barDismissal = nil
                if !self.edge.retains(self.mouse(), panel: bar.frame, screen: self.screen.frame) {
                    self.dismissBar()
                }
            }
        }
    }

    func moved(_ point: CGPoint, enabled: Bool) {
        if widgetPanel != nil { return }
        if expanded {
            guard panel?.acceptsInput != true, !tracking, !editor.active, !pinned else { return }
            if edge.retains(point, panel: destination, screen: screen.frame) {
                awaitingArrival = false
                hiding?.cancel()
                hiding = nil
            } else if hiding == nil {
                hiding = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(self?.awaitingArrival == true ? max(1600, self?.hideDelay ?? 400) : (self?.hideDelay ?? 400))) }
                    catch { return }
                    guard let self else { return }
                    self.hiding = nil
                    if !self.pinned && !self.tracking && !self.editor.active && !self.edge.retains(self.mouse(), panel: self.destination, screen: self.screen.frame) {
                        self.hide()
                    }
                }
            }
            return
        }
        if let bar { trackBar(point, enabled: enabled, window: bar); return }
        guard mode != .persistent else { return }
        let hit = enabled && edge.hit(point, on: screen.frame, among: neighbors)
        if !hit {
            blocked = false
            pending?.cancel()
            pending = nil
            return
        }
        guard !blocked, pending == nil else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(self?.showDelay ?? 150)) } catch { return }
            guard let self else { return }
            self.pending = nil
            let point = self.mouse()
            if self.edge.hit(point, on: self.screen.frame, among: self.neighbors) {
                if self.mode == .quick { self.showBar(at: point) }
                else { self.show(trigger: point) }
            }
        }
    }

    // Mask the backdrop itself as well as the hosted SwiftUI content.
    // Stretch only the center pixel so the four arcs survive height changes.
    private static let backdropMask: NSImage = {
        let radius = BoardView.cornerRadius
        let side = 2 * radius + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        return mask
    }()

    private func makePanel() -> FloatingPanel {
        let root = BoardView(hooks: hooks, pin: pin,
            todoFocus: { [weak self] in self?.focusTodo($0) },
            togglePin: { [weak self] in if let self { self.setPinned(!self.pinned) } },
            editor: editor,
            begin: { [weak self] in self?.beginEditing() },
            finish: { [weak self] in self?.finishEditing(save: $0) },
            choose: { [weak self] in self?.choose(at: $0) },
            settings: { [weak self] in self?.settings() },
            close: { [weak self] in self?.hide() })
        return makeWindow(root)
    }

    private func makeWindow<Content: View>(_ root: Content) -> FloatingPanel {
        let window = FloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        window.level = .floating
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.animationBehavior = .none
        window.newGesture = { [weak self] in self?.editor.cancelledDrag = false }
        window.handleKey = { [weak self] in self?.handleKey($0) ?? false }
        let host = BoardHost(rootView: root)
        host.sizingOptions = []
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = Self.backdropMask
        glass.addSubview(host)
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        window.contentView = glass
        return window
    }

    func setPinned(_ value: Bool) {
        pin.value = value
        panel?.contentView?.needsLayout = true
        hiding?.cancel()
        hiding = nil
        if !value { moved(mouse(), enabled: false) }
    }

    func resize() {
        if let bar { bar.setFrame(barFrame, display: true) }
        let metrics = BoardMetrics(editor.edit?.draft ?? hooks.layout, screen: screen.visibleFrame.size,
                                   editing: editor.active, library: editor.libraryOpen)
        destination = edge.frame(in: screen.visibleFrame, size: metrics.panelSize, trigger: trigger)
        if expanded { panel?.setFrame(destination, display: true) }
    }

    private func offset(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: edge == .left ? -24 : edge == .right ? 24 : 0,
                             dy: edge == .top ? 24 : edge == .bottom ? -24 : 0)
    }

    func show(manual: Bool = false, trigger: CGPoint? = nil) {
        guard !expanded else { return }
        dismissBar()
        pending?.cancel()
        pending = nil
        eviction?.cancel()
        eviction = nil
        generation += 1
        let window = panel ?? makePanel()
        panel = window
        self.trigger = trigger
        resize()
        expanded = true
        awaitingArrival = manual
        if !window.isVisible {
            window.setFrame(offset(destination), display: false)
            window.alphaValue = 0
            window.orderFrontRegardless()
        }
        animate(window, opening: true)
        if manual { moved(mouse(), enabled: false) }
    }

    func hide(immediate: Bool = false) {
        if immediate { closeWidget(); dismissBar() }
        panel?.acceptsInput = false
        if editor.active { finishEditing(save: false) }
        pending?.cancel()
        pending = nil
        hiding?.cancel()
        hiding = nil
        eviction?.cancel()
        eviction = nil
        blocked = edge.hit(mouse(), on: screen.frame, among: neighbors)
        pin.value = false
        expanded = false
        generation += 1
        guard let panel else { return }
        if immediate { panel.orderOut(nil); panel.contentView = nil; self.panel = nil }
        else { animate(panel, opening: false) }
    }

    private func animate(_ window: NSPanel, opening: Bool) {
        let token = generation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : (opening ? 0.16 : 0.12)
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(opening ? destination : offset(destination), display: true)
            window.animator().alphaValue = opening ? 1 : 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if opening {
                    // A layout edit may have changed the destination while AppKit
                    // was animating to the frame captured at the start of the slide.
                    if self.panel?.frame != self.destination {
                        self.panel?.setFrame(self.destination, display: true)
                    }
                    return
                }
                self.panel?.orderOut(nil)
                if self.mode == .persistent { self.showBar(at: nil) }
                if self.hooks.items.contains(where: \.isTodo) {
                    self.panel = nil
                    return
                }
                // Reuse the view for quick returns without retaining it indefinitely.
                self.eviction = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    guard let self, self.generation == token else { return }
                    self.panel = nil
                    self.eviction = nil
                }
            }
        }
    }

    func beginEditing() {
        guard expanded, hooks.begin(editor.id) else { return }
        hiding?.cancel()
        hiding = nil
        panel?.acceptsInput = false
        editor.cancelledDrag = false
        editor.edit = LayoutEdit(hooks.layout)
        panel?.editing = true
        panel?.makeKey()
    }

    func finishEditing(save: Bool) {
        guard let draft = editor.edit?.draft else { return }
        hooks.finish(editor.id, saving: save ? draft : nil)
        editor.reset()
        editor.libraryOpen = false
        editor.edit = nil
        if panel?.isKeyWindow == true { panel?.resignKey() }
        panel?.editing = false
        moved(mouse(), enabled: false)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            if editor.source != nil || editor.resizing != nil {
                editor.cancelledDrag = true
                editor.reset()
            } else if editor.selected != nil { editor.reset() }
            else if editor.libraryOpen { editor.libraryOpen = false; editor.reset() }
            else { finishEditing(save: false) }
            return true
        }
        guard editor.source == nil && editor.resizing == nil else { return false }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "z" {
            if event.modifierFlags.contains(.shift) { editor.redo() } else { editor.undo() }
            return true
        }
        if event.keyCode == 51, let index = editor.selected {
            editor.remove(index)
            return true
        }
        return false
    }

    private func choose(at index: Int?) {
        if ProcessInfo.processInfo.arguments.contains("--smoke-test") {
            print("FAIL unexpected system file picker")
            exit(1)
        }
        tracking = true
        defer { tracking = false; moved(mouse(), enabled: false) }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.prompt = "添加挂钩"
        if picker.runModal() == .OK {
            editor.add(picker.urls, at: index)
        }
        if editor.active { panel?.makeKey() }
    }
}
