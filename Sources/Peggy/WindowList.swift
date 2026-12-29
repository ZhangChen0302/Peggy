import AppKit

// Only user-facing windows opt in. Never derive labels from file names or user text.
extension NSWindow {
    var peggyLabel: String? {
        get {
            guard let id = identifier?.rawValue, id.hasPrefix("Peggy.window.") else { return nil }
            return String(id.dropFirst("Peggy.window.".count))
        }
        set { identifier = newValue.map { NSUserInterfaceItemIdentifier("Peggy.window." + $0) } }
    }

    @objc func recallPeggyWindow() {
        guard peggyLabel != nil else { return }
        if NSApp.isHidden { NSApp.unhide(nil) }
        if !styleMask.contains(.nonactivatingPanel) { NSApp.activate() }
        if isMiniaturized { deminiaturize(nil) }
        ensureReachable()
        if self is OCRResultPanel && toolAccessory?.pinned != true { level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1) }
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
        attachedSheet?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
enum WindowList {
    static var current: [NSWindow] {
        let order = NSApp.orderedWindows
        return NSApp.windows.filter {
            $0.peggyLabel != nil && ($0.isVisible || $0.isMiniaturized || $0 is OCRResultPanel)
        }.sorted { a, b in
            let left = order.firstIndex(of: a) ?? Int.max
            let right = order.firstIndex(of: b) ?? Int.max
            return left == right ? a.windowNumber > b.windowNumber : left < right
        }
    }

    static func menu() -> NSMenu {
        let menu = NSMenu(title: "已打开的窗口")
        menu.autoenablesItems = false
        let windows = current
        if windows.isEmpty {
            menu.addItem(withTitle: "暂无打开的窗口", action: nil, keyEquivalent: "").isEnabled = false
        }
        for window in windows {
            guard let label = window.peggyLabel else { continue }
            let group = windows.filter { $0.peggyLabel == label }.sorted { $0.windowNumber < $1.windowNumber }
            let number = group.count > 1 ? " · " + String((group.firstIndex(of: window) ?? 0) + 1) : ""
            let name = label + number + (window.isMiniaturized ? "（已最小化）" : "")
            let item = menu.addItem(withTitle: name, action: #selector(NSWindow.recallPeggyWindow), keyEquivalent: "")
            item.target = window
            if window.isKeyWindow { item.state = .on }
        }
        return menu
    }

    static func show() {
        menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}
