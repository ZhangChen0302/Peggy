import CoreGraphics
import Foundation

public enum Edge: String, CaseIterable {
    case right, left, top, bottom

    // AppKit can report the topmost cursor position exactly at maxY.
    private func includes(_ point: CGPoint, in frame: CGRect) -> Bool {
        point.x >= frame.minX && point.x <= frame.maxX &&
        point.y >= frame.minY && point.y <= frame.maxY
    }

    public func hit(_ point: CGPoint, on screen: CGRect, among screens: [CGRect]) -> Bool {
        guard includes(point, in: screen) else { return false }
        var beyond = point
        switch self {
        case .right, .left:
            let right = self == .right
            guard abs(point.x - (right ? screen.maxX : screen.minX)) <= 2 else { return false }
            beyond.x = right ? screen.maxX + 0.5 : screen.minX - 0.5
        case .top, .bottom:
            let top = self == .top
            guard abs(point.y - (top ? screen.maxY : screen.minY)) <= 2 else { return false }
            beyond.y = top ? screen.maxY + 0.5 : screen.minY - 0.5
        }
        return !screens.contains { includes(beyond, in: $0) }
    }

    static let panelInset: CGFloat = 10

    public func frame(in visible: CGRect, size: CGSize, trigger: CGPoint? = nil) -> CGRect {
        let area = visible.insetBy(dx: Self.panelInset, dy: Self.panelInset)
        let w = min(size.width, area.width), h = min(size.height, area.height)
        // Anchor only along the edge. Menu invocations keep the centered default.
        let alignedX = min(max(((trigger?.x ?? area.midX) - w / 2).rounded(), area.minX), area.maxX - w)
        let alignedY = min(max(((trigger?.y ?? area.midY) - h / 2).rounded(), area.minY), area.maxY - h)
        let x = self == .left ? area.minX : self == .right ? area.maxX - w : alignedX
        let y = self == .bottom ? area.minY : self == .top ? area.maxY - h : alignedY
        return CGRect(x: x, y: y, width: w, height: h)
    }

    // Include the approach corridor, even if a menu bar or Dock separates the panel from the edge.
    public func retains(_ point: CGPoint, panel: CGRect, screen: CGRect) -> Bool {
        guard includes(point, in: screen) else { return false }
        var projected = point
        switch self {
        case .right: projected.x = min(point.x, panel.maxX)
        case .left: projected.x = max(point.x, panel.minX)
        case .top: projected.y = min(point.y, panel.maxY)
        case .bottom: projected.y = max(point.y, panel.minY)
        }
        return panel.insetBy(dx: -5, dy: -5).contains(projected) || hit(point, on: screen, among: [])
    }
}

extension Edge {
    public static func automatic(on screen: CGRect, among screens: [CGRect]) -> Self {
        let order: [Self] = [.right, .left, .top, .bottom]
        let centers = [CGPoint(x: screen.maxX - 1, y: screen.midY), CGPoint(x: screen.minX, y: screen.midY),
                       CGPoint(x: screen.midX, y: screen.maxY - 1), CGPoint(x: screen.midX, y: screen.minY)]
        return zip(order, centers).first { $0.hit($1, on: screen, among: screens) }?.0 ?? .right
    }
}
