import AppKit

enum MarkEditing {
    static func constrain(_ point: CGPoint, from origin: CGPoint, square: Bool) -> CGPoint {
        let x = point.x - origin.x, y = point.y - origin.y
        if !square {
            return abs(x) >= abs(y) ? CGPoint(x: point.x, y: origin.y) : CGPoint(x: origin.x, y: point.y)
        }
        let d = max(abs(x), abs(y))
        return CGPoint(x: origin.x + (x < 0 ? -d : d), y: origin.y + (y < 0 ? -d : d))
    }

    // Opposite corners are at mirrored indices, even after crossing an axis.
    static func corners(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
         CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    static func selection(_ rect: CGRect, handles: [CGPoint], scale: CGFloat = 1) {
        let color = NSColor.controlAccentColor
        color.setStroke()
        if handles.isEmpty {
            let path = NSBezierPath(rect: rect.insetBy(dx: -4 / scale, dy: -4 / scale))
            path.setLineDash([4 / scale, 3 / scale], count: 2, phase: 0)
            path.lineWidth = 1 / scale
            path.stroke()
        }
        for p in handles {
            let dot = NSBezierPath(ovalIn: CGRect(origin: p, size: .zero).insetBy(dx: -4 / scale, dy: -4 / scale))
            NSColor.white.setFill()
            dot.fill()
            dot.lineWidth = 2 / scale
            dot.stroke()
        }
    }

    static func badge(_ text: String, at p: CGPoint, width: CGFloat) -> CGRect {
        let d = max(22 + 3 * width, CGFloat(text.count) * (10 + width) + 8)
        return CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
    }
    static func number(_ text: String, rect: CGRect, color: NSColor, width: CGFloat) {
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
        let rgb = color.usingColorSpace(.sRGB) ?? .black
        let light = rgb.redComponent * 0.299 + rgb.greenComponent * 0.587 + rgb.blueComponent * 0.114 > 0.62
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 13 + width, weight: .bold),
            .foregroundColor: light ? NSColor.black : NSColor.white]
        let label = NSAttributedString(string: text, attributes: attrs)
        let size = label.size()
        label.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }
}

extension ShotMark {
    var grips: [CGPoint] {
        switch tool {
        case .rectangle, .mosaic: MarkEditing.corners(frame)
        case .arrow: [start, end]
        default: []
        }
    }
    var outline: CGRect {
        if tool == .text { return textFrame }
        if tool == .number { return MarkEditing.badge(text, at: start, width: width) }
        return path.reduce(frame) { $0.union(CGRect(origin: $1, size: .zero)) }
    }
    func hit(_ p: CGPoint) -> Bool {
        switch tool {
        case .text, .number, .mosaic: return outline.contains(p)
        case .rectangle:
            let pad = 5 + width / 2
            return frame.insetBy(dx: -pad, dy: -pad).contains(p) && !frame.insetBy(dx: pad, dy: pad).contains(p)
        default:
            let line = CGMutablePath()
            line.move(to: start)
            for point in path { line.addLine(to: point) }
            line.addLine(to: end)
            return line.copy(strokingWithWidth: width + 10, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p)
        }
    }
}

extension Swatch {
    static func from(_ color: NSColor) -> Swatch {
        let rgb = color.usingColorSpace(.sRGB) ?? .black
        func byte(_ n: CGFloat) -> Int { min(255, max(0, Int((n * 255).rounded()))) }
        return Swatch(r: byte(rgb.redComponent), g: byte(rgb.greenComponent), b: byte(rgb.blueComponent))
    }
}
