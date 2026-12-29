import Foundation

/// Store the offset from the usable top-left corner, independent of global screen origins.
public struct WindowPlacement: Codable {
    public let display: UInt32
    private let offset: CGPoint
    private let size: CGSize

    public init(frame: CGRect, display: UInt32, area: CGRect) {
        self.display = display
        offset = CGPoint(x: frame.minX - area.minX, y: area.maxY - frame.maxY)
        size = frame.size
    }

    public func restored(in area: CGRect, center: Bool, fixedSize: CGSize? = nil) -> CGRect {
        var frame = CGRect(origin: .zero, size: fixedSize ?? size)
        frame.origin.x = center ? area.midX - frame.width / 2 : area.minX + offset.x
        frame.origin.y = center ? area.midY - frame.height / 2 : area.maxY - offset.y - frame.height
        return Self.fit(frame, in: area)
    }

    public static func recoveryArea(for frame: CGRect, areas: [CGRect], pointer: CGPoint) -> CGRect? {
        let displays = areas.filter { !$0.isEmpty }
        // A window across a seam is fine if the entire title strip can be reached.
        let title = CGRect(x: frame.minX, y: frame.maxY - 32, width: frame.width, height: 32)
        if displays.contains(where: { $0.contains(frame) }) { return nil }
        let slices = displays.map { $0.intersection(title) }
            .filter { !$0.isNull && $0.height == title.height }.sorted { $0.minX < $1.minX }
        var end = title.minX
        for slice in slices where slice.minX <= end { end = max(end, slice.maxX) }
        if end >= title.maxX && displays.contains(where: { $0.height >= frame.height && $0.width >= frame.width }) {
            return nil
        }
        func overlap(_ area: CGRect) -> CGFloat {
            let part = area.intersection(frame)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let best = displays.max(by: { overlap($0) < overlap($1) }) else { return nil }
        return overlap(best) > 0 ? best : displays.first { $0.contains(pointer) } ?? best
    }

    public static func fit(_ frame: CGRect, in area: CGRect) -> CGRect {
        let w = min(frame.width, area.width), h = min(frame.height, area.height)
        return CGRect(x: max(area.minX, min(area.maxX - w, frame.minX)),
                      y: max(area.minY, min(area.maxY - h, frame.minY)), width: w, height: h)
    }
}
