import AppKit

/// UTF-16 offsets match NSTextStorage even when keys contain emoji.
/// Run only on validated JSON. The first container on each line owns its control.
struct JSONFolds {
    var rows: [Int: Range<Int>] = [:]
    var openings: [Int: Int] = [:]
    var counts: [Int: Int] = [:]

    init(_ source: String) {
        var stack: [(Int, Int)] = []
        var quoted = false, escaped = false, line = 0
        var starts = [0]
        var previous: UInt16 = 0
        for (i, unit) in source.utf16.enumerated() {
            defer { previous = unit }
            if quoted {
                if escaped { escaped = false }
                else if unit == 92 { escaped = true }
                else if unit == 34 { quoted = false }
                continue
            }
            switch unit {
            case 34: quoted = true
            case 10, 13:
                line = i + 1
                if unit == 10 && previous == 13 { starts[starts.count - 1] = line }
                else { starts.append(line) }
            case 123, 91: stack.append((starts.count - 1, i))
            case 125, 93:
                guard let (first, opening) = stack.popLast(), first + 2 < starts.count else { continue }
                // Keep both delimiter lines intact, including their original line breaks.
                openings[starts[first]] = opening
                rows[starts[first]] = starts[first + 1]..<line
                counts[starts[first]] = starts.count - first - 2
            default: break
            }
        }
    }
}

final class FoldLayout: NSObject, NSLayoutManagerDelegate {
    var index = JSONFolds("")
    var collapsed = Set<Int>()
    private var hidden = IndexSet()

    static func drawChevron(closed: Bool, x: CGFloat, y: CGFloat) {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: x - (closed ? 2 : 3.5), y: y - (closed ? 3.5 : 2)))
        path.line(to: CGPoint(x: x + (closed ? 2 : 0), y: y + (closed ? 0 : 2)))
        path.line(to: CGPoint(x: x + (closed ? -2 : 3.5), y: y + (closed ? 3.5 : -2)))
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        (closed ? NSColor.controlAccentColor : NSColor.secondaryLabelColor).setStroke()
        path.stroke()
    }

    // TextKit includes hidden glyphs at the start of the closing line fragment.
    func visibleStart(_ offset: Int) -> Int {
        guard hidden.contains(offset) else { return offset }
        return hidden.rangeView(of: offset..<Int.max).first?.upperBound ?? offset
    }

    func update(_ layout: NSLayoutManager, reset: Bool = false) {
        if reset { collapsed.removeAll() }
        hidden = IndexSet()
        for key in collapsed {
            if let range = index.rows[key] { hidden.insert(integersIn: range) }
        }
        let all = NSRange(location: 0, length: layout.textStorage?.length ?? 0)
        layout.invalidateGlyphs(forCharacterRange: all, changeInLength: 0, actualCharacterRange: nil)
        layout.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
    }

    func layoutManager(_ manager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange) -> Int {
        guard !hidden.isEmpty, range.length > 0,
              hidden.intersects(integersIn: characterIndexes[0]..<(characterIndexes[range.length - 1] + 1)) else { return 0 }
        var props = Array(UnsafeBufferPointer(start: properties, count: range.length))

        for i in props.indices where hidden.contains(characterIndexes[i]) {
            props[i] = .null
        }
        manager.setGlyphs(glyphs, properties: props, characterIndexes: characterIndexes, font: font, forGlyphRange: range)
        return range.length
    }
}
