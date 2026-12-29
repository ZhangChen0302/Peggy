import Foundation

public struct CardAlignment {
    public struct Line {
        public let start, end: CGPoint
    }
    public let delta: CGPoint
    public let lines: [Line]

    public init(_ frame: CGRect, others: [CGRect], scale: CGFloat) {
        let tolerance = 5 / scale
        func nearest(vertical: Bool) -> (CGFloat, CGFloat, CGRect)? {
            func anchors(_ r: CGRect) -> [CGFloat] {
                vertical ? [r.minX, r.maxX, r.midX] : [r.minY, r.maxY, r.midY]
            }
            let source = anchors(frame)
            var best: (CGFloat, CGFloat, CGRect)?
            for other in others {
                for (i, target) in anchors(other).enumerated() {
                    // Pair edges with edges, and centers only with centers.
                    for j in source.indices where (i == 2) == (j == 2) {
                        let d = target - source[j]
                        guard abs(d) <= tolerance, (vertical ? frame.minX : frame.minY) + d >= 10,
                              best == nil || abs(d) < abs(best!.0) else { continue }
                        best = (d, target, other)
                    }
                }
            }
            return best
        }
        let x = nearest(vertical: true), y = nearest(vertical: false)
        delta = CGPoint(x: x?.0 ?? 0, y: y?.0 ?? 0)
        let aligned = frame.offsetBy(dx: delta.x, dy: delta.y)
        var result: [Line] = []
        if let (_, position, other) = x {
            let span = aligned.union(other)
            result.append(Line(start: CGPoint(x: position, y: span.minY), end: CGPoint(x: position, y: span.maxY)))
        }
        if let (_, position, other) = y {
            let span = aligned.union(other)
            result.append(Line(start: CGPoint(x: span.minX, y: position), end: CGPoint(x: span.maxX, y: position)))
        }
        lines = result
    }
}
