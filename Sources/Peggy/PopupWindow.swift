import SwiftUI
import PeggyCore

private enum PanelCorner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
    var left: Bool { self == .topLeft || self == .bottomLeft }
    var top: Bool { self == .topLeft || self == .topRight }

    // Window coordinates. Stay inside the padding around the title and footer controls.
    func zones(_ size: CGSize) -> [CGRect] {
        [(28.0, 15.0), (15.0, 28.0), (18.0, 18.0)].map { w, h in
            CGRect(x: left ? 0 : size.width - w, y: top ? size.height - h : 0, width: w, height: h)
        }
    }
    @MainActor var cursor: NSCursor {
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition = top ? (left ? .topLeft : .topRight) : (left ? .bottomLeft : .bottomRight)
            return .frameResize(position: position, directions: [.inward, .outward])
        }
        return .crosshair
    }
}

class PopupHost<Content: View>: NSHostingView<Content> {
    override func resetCursorRects() {
        super.resetCursorRects()
        guard window?.styleMask.contains(.resizable) == true else { return }
        for corner in PanelCorner.allCases {
            for rect in corner.zones(bounds.size) {
                addCursorRect(convert(rect, from: nil), cursor: corner.cursor)
            }
        }
    }
}

@MainActor
final class PanelCorners {
    private var cornerDrag: (corner: PanelCorner, start: CGPoint, original: CGRect)?
    var active: Bool { cornerDrag != nil }
    func handle(_ event: NSEvent, in panel: NSPanel, minimum: CGSize, finished: () -> Void = {}) -> Bool {
        let frame = panel.frame
        if event.type == .leftMouseDown,
           let corner = PanelCorner.allCases.first(where: { $0.zones(frame.size).contains { $0.contains(event.locationInWindow) } }) {
            cornerDrag = (corner, panel.convertPoint(toScreen: event.locationInWindow), frame)
            corner.cursor.set()
            return true
        }
        if let (corner, start, original) = cornerDrag {
            if event.type == .leftMouseDragged {
                // Keep the opposite corner fixed even as the window origin moves.
                let point = panel.convertPoint(toScreen: event.locationInWindow)
                let w = max(minimum.width, original.width + (corner.left ? -1 : 1) * (point.x - start.x))
                let h = max(minimum.height, original.height + (corner.top ? 1 : -1) * (point.y - start.y))
                let rect = CGRect(x: corner.left ? original.maxX - w : original.minX,
                                  y: corner.top ? original.minY : original.maxY - h, width: w, height: h)
                panel.setFrame(rect, display: true)
                corner.cursor.set()
                return true
            }
            if event.type == .leftMouseUp {
                cornerDrag = nil
                if frame != original { finished() }
                if let contentView = panel.contentView { panel.invalidateCursorRects(for: contentView) }
                return true
            }
        }
        return false
    }
}

@MainActor
enum PopupPlacement: String {
    case clipboard, todo

    private static let defaults = ProcessInfo.processInfo.arguments.contains("--smoke-test")
        ? UserDefaults(suiteName: "local.peggy.smoke.windows")! : .standard

    private func key(_ screen: NSScreen) -> String {
        "popup.v1.\(rawValue).\(screen.peggyDisplayID)"
    }

    func restore(_ window: NSWindow, on screen: NSScreen, size: CGSize, minimum: CGSize, initial: CGRect? = nil) {
        let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let saved = Self.defaults.data(forKey: key(screen)).flatMap { try? JSONDecoder().decode(WindowPlacement.self, from: $0) }
        let centered = CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
                              width: size.width, height: size.height)
        var frame = saved?.restored(in: area, center: false) ?? initial ?? centered
        window.minSize = CGSize(width: min(minimum.width, area.width), height: min(minimum.height, area.height))
        frame.size.width = max(window.minSize.width, frame.width)
        frame.size.height = max(window.minSize.height, frame.height)
        window.setFrame(WindowPlacement.fit(frame, in: area), display: true)
    }

    func save(_ window: NSWindow) {
        guard let screen = window.screen, window.isVisible else { return }
        let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let value = WindowPlacement(frame: window.frame, display: screen.peggyDisplayID, area: area)
        if let data = try? JSONEncoder().encode(value) { Self.defaults.set(data, forKey: key(screen)) }
    }
}
