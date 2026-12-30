import AppKit
import PeggyCore

enum ShotTool: String, CaseIterable {
    case passthrough = "操作下层窗口 · V", select = "选择和移动 · E", rectangle = "矩形", arrow = "箭头", pen = "画笔", text = "文字", mosaic = "马赛克", number = "序号 · N"
    var symbol: String {
        switch self {
        case .passthrough: "cursorarrow"
        case .select: "cursorarrow.click"
        case .number: "1.circle"
        case .rectangle: "rectangle"
        case .arrow: "arrow.up.right"
        case .pen: "pencil.tip"
        case .text: "t.square"
        case .mosaic: "checkerboard.rectangle"
        }
    }
}

struct ShotMark {
    var tool: ShotTool
    var start: CGPoint
    var end: CGPoint
    var color: NSColor
    var width: CGFloat
    var path: [CGPoint] = []
    var text = ""
    var mosaic: CGImage?
    var frame: CGRect { CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized }
    var font: NSFont { .systemFont(ofSize: InkSize.text.points(width), weight: .semibold) }
    private var label: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }
    var textFrame: CGRect { frameForLabel(label) }
    private func frameForLabel(_ label: NSAttributedString) -> CGRect {
        let size = label.size()
        return CGRect(x: start.x, y: start.y - ceil(size.height), width: ceil(size.width) + 2, height: ceil(size.height))
    }

    func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(width)
        switch tool {
        case .select, .passthrough: break
        case .number: MarkEditing.number(text, rect: outline, color: color, width: width)
        case .rectangle: context.stroke(frame)
        case .arrow:
            let a = atan2(end.y - start.y, end.x - start.x)
            let length = min(hypot(end.x - start.x, end.y - start.y) * 0.65, 9 + 3 * width)
            let base = CGPoint(x: end.x - length * cos(a), y: end.y - length * sin(a))
            context.move(to: start)
            context.addLine(to: base)
            context.strokePath()
            context.move(to: end)
            for sign: CGFloat in [-1, 1] {
                context.addLine(to: CGPoint(x: base.x + sign * length * sin(a) * 0.39,
                                            y: base.y - sign * length * cos(a) * 0.39))
            }
            context.closePath()
            context.fillPath()
        case .pen:
            context.move(to: start)
            for point in path { context.addLine(to: point) }
            context.addLine(to: end)
            context.strokePath()
        case .text:
            let line = label
            line.draw(at: frameForLabel(line).origin)
        case .mosaic:
            if let mosaic {
                context.interpolationQuality = .none
                context.draw(mosaic, in: frame)
            } else {
                context.setFillColor(NSColor.darkGray.cgColor)
                context.fill(frame)
            }
        }
    }
}

struct ShotFrame {
    let image: CGImage
    let geometry: ShotGeometry

    init(image: CGImage, bounds: CGRect) {
        self.image = image
        geometry = ShotGeometry(bounds: bounds, pixels: CGSize(width: image.width, height: image.height))
    }

    private func bitmap(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // Store only the small grid of block colors. No annotation retains a full screen copy.
    func pixelate(_ rect: CGRect, block: CGFloat) -> CGImage? {
        let pixels = geometry.crop(rect)
        guard !pixels.isEmpty, let region = image.cropping(to: pixels) else { return nil }
        let w = max(1, Int(rect.width / block)), h = max(1, Int(rect.height / block))
        guard let ctx = bitmap(w, h) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(region, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    func render(_ rect: CGRect, marks: [ShotMark]) -> CGImage? {
        let pixels = geometry.crop(rect)
        guard !pixels.isEmpty, let region = image.cropping(to: pixels),
              let ctx = bitmap(region.width, region.height) else { return nil }
        // Redraw even unmarked crops so pinned images never retain the full source.
        ctx.draw(region, in: CGRect(origin: .zero, size: pixels.size))
        let aligned = geometry.rect(for: pixels)
        ctx.scaleBy(x: geometry.scaleX, y: geometry.scaleY)
        ctx.translateBy(x: -aligned.minX, y: -aligned.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for mark in marks { mark.draw(in: ctx) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}

extension CGImage {
    var shotPNG: Data? { NSBitmapImageRep(cgImage: self).representation(using: .png, properties: [:]) }
}
