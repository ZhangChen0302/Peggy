import CoreGraphics

/// Selection and marks stay in AppKit coordinates. Crops use the image's top-left origin.
public struct ShotGeometry {
    public let bounds: CGRect
    public let pixels: CGSize
    public var scaleX: CGFloat { pixels.width / bounds.width }
    public var scaleY: CGFloat { pixels.height / bounds.height }

    public init(bounds: CGRect, pixels: CGSize) {
        self.bounds = bounds
        self.pixels = pixels
    }

    public func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(bounds.maxX, max(bounds.minX, p.x)), y: min(bounds.maxY, max(bounds.minY, p.y)))
    }

    public func crop(_ rect: CGRect) -> CGRect {
        let r = rect.standardized.intersection(bounds)
        guard !r.isNull && !r.isEmpty else { return .zero }
        let x = ((r.minX - bounds.minX) * scaleX).rounded()
        let y = ((bounds.maxY - r.maxY) * scaleY).rounded()
        return CGRect(x: x, y: y,
                      width: ((r.maxX - bounds.minX) * scaleX).rounded() - x,
                      height: ((bounds.maxY - r.minY) * scaleY).rounded() - y)
    }

    public func rect(for crop: CGRect) -> CGRect {
        CGRect(x: bounds.minX + crop.minX / scaleX, y: bounds.maxY - crop.maxY / scaleY,
               width: crop.width / scaleX, height: crop.height / scaleY)
    }

    public func resized(_ rect: CGRect, width: Int, height: Int) -> CGRect? {
        var next = crop(rect)
        next.size = CGSize(width: width, height: height)
        guard width > 0, height > 0, CGRect(origin: .zero, size: pixels).contains(next) else { return nil }
        return self.rect(for: next)
    }

    public func moved(_ rect: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
        let r = rect.offsetBy(dx: min(bounds.maxX - rect.maxX, max(bounds.minX - rect.minX, dx)),
                              dy: min(bounds.maxY - rect.maxY, max(bounds.minY - rect.minY, dy)))
        return self.rect(for: crop(r))
    }

    public func toolbar(for selection: CGRect, size: CGSize, visible: CGRect) -> CGRect {
        let area = visible.insetBy(dx: 8, dy: 8)
        let low = selection.minY - size.height - 10
        let high = selection.maxY + 10
        let y = low >= area.minY ? low : high + size.height <= area.maxY ? high : selection.minY + 10
        return CGRect(x: max(area.minX, min(selection.maxX - size.width, area.maxX - size.width)),
                      y: max(area.minY, min(y, area.maxY - size.height)), width: size.width, height: size.height)
    }
}
