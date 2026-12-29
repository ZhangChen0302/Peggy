import Foundation

/// Top-left document coordinates. Offsets are fractions of the viewport so a
/// resize keeps the same point in the source image under the viewport center.
public struct BoardCard: Codable, Equatable {
    public let name: String
    public var title = ""
    public private(set) var frame: CGRect
    public private(set) var zoom: CGFloat = 1
    public private(set) var offset = CGPoint.zero
    public static let header: CGFloat = 38

    public init(_ name: String, frame: CGRect) {
        self.name = name
        self.frame = frame
    }

    public var viewport: CGRect {
        CGRect(x: frame.minX + 6, y: frame.minY + Self.header, width: frame.width - 12,
               height: frame.height - Self.header - 6)
    }

    public func imageRect(_ source: CGSize) -> CGRect {
        let box = viewport
        let scale = min(box.width / source.width, box.height / source.height) * zoom
        let w = source.width * scale, h = source.height * scale
        return CGRect(x: box.midX + offset.x * box.width - w / 2,
                      y: box.midY + offset.y * box.height - h / 2, width: w, height: h)
    }

    private mutating func clamp(_ source: CGSize) {
        let r = imageRect(source), box = viewport
        let x = max(0, (r.width / box.width - 1) / 2), y = max(0, (r.height / box.height - 1) / 2)
        offset.x = min(x, max(-x, offset.x))
        offset.y = min(y, max(-y, offset.y))
    }

    public mutating func reset() { zoom = 1; offset = .zero }

    public mutating func magnify(_ factor: CGFloat, at point: CGPoint, source: CGSize) {
        let before = imageRect(source)
        let next = min(12, max(1, zoom * factor))
        if next == 1 { reset(); return }
        let delta = 1 - next / zoom
        offset.x += (point.x - before.midX) * delta / viewport.width
        offset.y += (point.y - before.midY) * delta / viewport.height
        zoom = next
        clamp(source)
    }

    public mutating func pan(_ delta: CGPoint, source: CGSize) {
        offset.x += delta.x / viewport.width
        offset.y += delta.y / viewport.height
        clamp(source)
    }

    public mutating func move(_ delta: CGPoint) {
        frame.origin.x = max(10, frame.minX + delta.x)
        frame.origin.y = max(10, frame.minY + delta.y)
    }

    // Scale the viewport, keeping title and border in screen points.
    mutating func matchDimension(_ length: CGFloat, width: Bool) {
        let box = viewport
        let factor = width ? (length - 12) / box.width : (length - Self.header - 6) / box.height
        frame.size = CGSize(width: width ? length : 12 + box.width * factor,
                            height: width ? Self.header + 6 + box.height * factor : length)
    }

    public var corners: [CGPoint] {
        [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
         CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY)]
    }

    public mutating func resize(_ corner: Int, delta: CGPoint, source: CGSize) {
        let anchor = corners[3 - corner]
        let x = corner % 2 == 0 ? -frame.width : frame.width
        let y = corner < 2 ? -frame.height : frame.height
        let proposed = 1 + (x * delta.x + y * delta.y) / (x * x + y * y)
        var cap = 4096 / max(frame.width, frame.height)
        if x < 0 { cap = min(cap, (anchor.x - 10) / frame.width) }
        if y < 0 { cap = min(cap, (anchor.y - 10) / frame.height) }
        let scale = min(cap, max(220 / frame.width, 146 / frame.height, proposed))
        frame = CGRect(x: x < 0 ? anchor.x + x * scale : anchor.x,
                       y: y < 0 ? anchor.y + y * scale : anchor.y,
                       width: frame.width * scale, height: frame.height * scale)
        clamp(source)
    }

    public static func place(_ name: String, among cards: [Self], width: CGFloat, stacked: Bool = false) -> Self {
        let cols = stacked || width < 550 ? 1 : 2
        let w = min(stacked ? 940 : 760, max(240, (width - 40 - CGFloat(cols - 1) * 20) / CGFloat(cols)))
        let h = max(180, (w * 0.60).rounded() + header)
        var box = CGRect(x: 20, y: 20, width: w, height: h)
        while true {
            var bottom = CGFloat.infinity
            for column in 0..<cols {
                box.origin.x = 20 + CGFloat(column) * (w + 20)
                let hits = cards.filter { $0.frame.intersects(box.insetBy(dx: -9, dy: -9)) }
                if hits.isEmpty { return Self(name, frame: box) }
                bottom = min(bottom, hits.map { $0.frame.maxY }.max()!)
            }
            box.origin.y = bottom + 20
        }
    }
}
