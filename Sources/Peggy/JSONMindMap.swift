import AppKit
import PeggyCore

@MainActor struct JSONMindMap {
    let cards: [Card]
    let paper: NSColor
    let size: CGSize

    struct Card {
        let id: Int
        let toggle: String?
        var handle: CGRect { CGRect(x: frame.maxX - 10, y: frame.midY - 10, width: 20, height: 20) }
        let parent: Int?
        let level: Int
        let tint: NSColor
        let title: NSAttributedString
        let detail: NSAttributedString
        let titleHeight: CGFloat
        let detailHeight: CGFloat
        let shortened: Bool
        var frame: CGRect
    }

    static let batch = 40
    static let allItems = -1

    static func layout(_ tree: JSONTree, dark: Bool, folded: Set<Int>, starts: [Int: Int] = [:]) -> JSONMindMap? {
        func color(_ rgb: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(rgb >> 16)/255, green: CGFloat(rgb >> 8 & 255)/255,
                    blue: CGFloat(rgb & 255)/255, alpha: 1)
        }
        let palette = (dark ? [0x83baff,0x69ddc0,0xbfa6ff,0xff9993,0xfac477,0x65d6ec]
                            : [0x3876ce,0x098675,0x8060ca,0xd45964,0xb97018,0x1886ab]).map(color)
        let paper = color(dark ? 0x141b29 : 0xf8f9fc)
        let ink = color(dark ? 0xf3f6ff : 0x1c2b43)
        func label(_ text: String, _ font: NSFont, _ tint: NSColor) -> NSAttributedString {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byCharWrapping
            let prefix = text.prefix(1024)
            let line = prefix.components(separatedBy: .newlines).joined(separator: " ")
            return NSAttributedString(string: line + (prefix.endIndex == text.endIndex ? "" : "…"),
                                      attributes: [.font: font, .foregroundColor: tint, .paragraphStyle: style])
        }
        var cards = [Card]()
        var widths = [CGFloat]()
        var cursor: CGFloat = 28
        // Reserve a vertical slot for each visible leaf. Parents span their child centers.
        func visit(_ id: Int, parent: Int?, tint: NSColor) -> CGFloat? {
            let node = tree.nodes[id]
            let root = parent == nil
            let name = node.key ?? node.index.map { "[\($0)]" } ?? "JSON"
            let count = node.children.count
            let all = starts[id] == allItems
            let start = all ? 0 : starts[id] ?? 0
            let end = all ? count : min(count, start + batch)
            var info = node.container.map { $0 == "{" ? "{ \(count) }" : "[ \(count) ]" } ?? tree.value(id)
            if !all && count > batch && !folded.contains(id) { info += "  ·  \(start+1)–\(end)" }
            let title = label(name.isEmpty ? "\"\"" : name, .systemFont(ofSize: root ? 19 : 15, weight: .semibold), root ? .white : ink)
            let detail = label(info, .monospacedSystemFont(ofSize: 13, weight: .medium), root ? .white : tint)
            let width = min(400, max(96, ceil(max(title.size().width, detail.size().width)) + 36))
            func measured(_ text: NSAttributedString) -> CGFloat {
                ceil(text.boundingRect(with: CGSize(width: width-32, height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
            }
            let th = measured(title), dh = measured(detail)
            let height = max(root ? 68 : 56, th + dh + 20)
            let shortened = name.prefix(1024).endIndex != name.endIndex || info.prefix(1024).endIndex != info.endIndex
            if widths.count == node.depth { widths.append(0) }
            widths[node.depth] = max(widths[node.depth], width)
            let index = cards.count
            cards.append(Card(id: id, toggle: count == 0 ? nil : folded.contains(id) ? "+" : "−", parent: parent, level: node.depth, tint: tint, title: title, detail: detail,
                              titleHeight: th, detailHeight: dh, shortened: shortened,
                              frame: CGRect(x: 0, y: 0, width: width, height: height)))
            let top = cursor
            let center: CGFloat
            if count == 0 || folded.contains(id) {
                center = cursor + height/2
                cursor += height + 20
            } else {
                var first: CGFloat?
                var last: CGFloat = 0
                for i in start..<end {
                    let child = node.children[i]
                    guard let y = visit(child, parent: index, tint: root ? palette[i % palette.count] : tint) else { return nil }
                    if first == nil { first = y }
                    last = y
                }
                center = max(top + height/2, ((first ?? last) + last)/2)
                cursor = max(cursor, center + height/2 + 20)
            }
            cards[index].frame.origin.y = center - cards[index].frame.height/2
            return center
        }
        guard visit(0, parent: nil, tint: color(0xe86b29)) != nil else { return nil }
        var x: CGFloat = 36
        for (level, width) in widths.enumerated() {
            for i in cards.indices where cards[i].level == level { cards[i].frame.origin.x = x }
            x += width + 72
        }
        let w = Int(x), h = Int(cursor + 20)
        return JSONMindMap(cards: cards, paper: paper, size: CGSize(width: w, height: h))
    }

    // Positions are relative to the automatic layout. Children inherit their parent's shift.
    func positioned(_ shifts: [Int: CGPoint]) -> JSONMindMap {
        guard !shifts.isEmpty else { return self }
        var moved = cards
        var bounds = CGRect.null
        for (index, card) in cards.enumerated() {
            var d = shifts[card.id] ?? .zero
            if let parent = card.parent {
                d.x += moved[parent].frame.minX - cards[parent].frame.minX
                d.y += moved[parent].frame.minY - cards[parent].frame.minY
            }
            moved[index].frame = card.frame.offsetBy(dx: d.x, dy: d.y)
            bounds = bounds.union(moved[index].frame)
        }
        let area = bounds.insetBy(dx: -36, dy: -34).integral
        for i in moved.indices {
            moved[i].frame = moved[i].frame.offsetBy(dx: -area.minX, dy: -area.minY)
        }
        return JSONMindMap(cards: moved, paper: paper, size: area.size)
    }

    private func endpoints(_ a: CGRect, _ b: CGRect) -> (CGPoint, CGPoint) {
        if a.maxX <= b.minX || b.maxX <= a.minX {
            return (CGPoint(x: a.midX < b.midX ? a.maxX : a.minX, y: a.midY),
                    CGPoint(x: a.midX < b.midX ? b.minX : b.maxX, y: b.midY))
        }
        return (CGPoint(x: a.midX, y: a.midY < b.midY ? a.maxY : a.minY),
                CGPoint(x: b.midX, y: a.midY < b.midY ? b.minY : b.maxY))
    }

    func image() -> CGImage? {
        let w = Int(size.width), h = Int(size.height)
        guard w <= 8192, h <= 8192, w*h <= 6_000_000,
              let ctx = CGContext(data: nil, width: 2*w, height: 2*h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h*2))
        ctx.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        paper.setFill()
        CGRect(origin: .zero, size: size).fill()
        draw()
        return ctx.makeImage()
    }

    func draw(interactive: Bool = false, selected: Int? = nil, highlights: Set<Int> = [], visible: CGRect = .infinite) {
        for card in cards {
            guard let parent = card.parent else { continue }
            let a = cards[parent].frame, b = card.frame
            guard visible.intersects(a.union(b)) else { continue }
            let (start, end) = endpoints(a, b)
            let edge = NSBezierPath()
            edge.move(to: start)
            if start.y == a.midY {
                let mid = (start.x + end.x)/2
                edge.curve(to: end, controlPoint1: CGPoint(x: mid, y: start.y), controlPoint2: CGPoint(x: mid, y: end.y))
            } else {
                let mid = (start.y + end.y)/2
                edge.curve(to: end, controlPoint1: CGPoint(x: start.x, y: mid), controlPoint2: CGPoint(x: end.x, y: mid))
            }
            edge.lineWidth = 2
            card.tint.withAlphaComponent(0.65).setStroke()
            edge.stroke()
        }
        let order = selected.map { id in cards.filter { $0.id != id } + cards.filter { $0.id == id } } ?? cards
        for card in order {
            let r = card.frame
            guard visible.intersects(r.insetBy(dx: -12, dy: -4)) else { continue }
            let path = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
            let root = card.parent == nil
            if highlights.contains(card.id) {
                let halo = NSBezierPath(roundedRect: r.insetBy(dx: -5, dy: -5), xRadius: 16, yRadius: 16)
                NSColor.systemOrange.withAlphaComponent(card.id == selected ? 0.95 : 0.45).setStroke()
                halo.lineWidth = card.id == selected ? 3 : 1.5
                halo.stroke()
            }
            paper.setFill()
            path.fill()
            (root ? card.tint : card.tint.withAlphaComponent(0.09)).setFill()
            path.fill()
            if card.id == selected {
                path.lineWidth = 3
                card.tint.setStroke()
            } else { card.tint.withAlphaComponent(0.42).setStroke() }
            path.stroke()
            if let parent = card.parent {
                let end = endpoints(cards[parent].frame, r).1
                card.tint.setFill()
                NSBezierPath(ovalIn: CGRect(x: end.x-3, y: end.y-3, width: 6, height: 6)).fill()
            }
            let top = r.midY - (card.titleHeight + card.detailHeight + 4)/2
            let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            card.title.draw(with: CGRect(x: r.minX+16, y: top, width: r.width-32, height: card.titleHeight+1), options: options)
            card.detail.draw(with: CGRect(x: r.minX+16, y: top+card.titleHeight+4, width: r.width-32, height: card.detailHeight+1), options: options)
            if interactive, let toggle = card.toggle {
                let ring = NSBezierPath(ovalIn: card.handle)
                paper.setFill()
                ring.fill()
                card.tint.setStroke()
                ring.stroke()
                let sign = NSAttributedString(string: toggle, attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: card.tint])
                sign.draw(at: CGPoint(x: card.handle.midX - sign.size().width/2, y: r.midY - sign.size().height/2))
            }
        }
    }
}
