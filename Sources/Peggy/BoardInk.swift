import SwiftUI
import PeggyCore

enum InkTool: String, Codable, CaseIterable {
    case select = "v", arrow = "a", pen = "p", rectangle = "r", text = "t", number = "n"
    var info: (String, String) {
        switch self {
        case .select: ("cursorarrow", "选择 / 移动")
        case .arrow: ("arrow.up.right", "箭头")
        case .pen: ("pencil.tip", "画笔")
        case .rectangle: ("rectangle", "矩形")
        case .text: ("t.square", "文字")
        case .number: ("1.circle", "序号")
        }
    }
}

// Earlier boards store localized names. Keep their original system colors and
// encode new choices as sRGB hex strings in the same JSON field.
enum InkColor: Codable, Equatable {
    case red, orange, blue, gray, custom(Swatch)
    var color: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .blue: .systemBlue
        case .gray: .darkGray
        case .custom(let value): value.color
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        switch value {
        case "红色": self = .red
        case "橙色": self = .orange
        case "蓝色": self = .blue
        case "深灰": self = .gray
        default:
            guard let rgb = Swatch.hex(value) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ink color")
            }
            self = .custom(rgb)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        let value = switch self {
        case .red: "红色"
        case .orange: "橙色"
        case .blue: "蓝色"
        case .gray: "深灰"
        case .custom(let rgb): rgb.value(.hex)
        }
        try container.encode(value)
    }
}

@MainActor
final class InkStyle: ObservableObject {
    let palette: InkPalette
    @Published var tool: InkTool = .select
    @Published var color: InkColor
    @Published var highlight = false
    @Published private var sizes: [InkSize: CGFloat] = [:]
    @Published var editing: BoardInk?
    var displayedColor: Swatch { editing.map { .from($0.color.color) } ?? palette.current }
    var displayedWidth: CGFloat {
        guard let editing else { return width }
        return editing.tool == .text ? (editing.fontSize - 12) / 3 : editing.width
    }
    var kind: InkSize {
        if let editing { return editing.tool == .text ? .text : editing.highlight ? .highlight : .line }
        if tool == .text { return .text }
        return tool == .pen && highlight ? .highlight : .line
    }
    var width: CGFloat {
        get { sizes[kind] ?? 3 }
        set { sizes[kind] = newValue }
    }

    init(defaults: UserDefaults) {
        palette = InkPalette(defaults)
        color = .custom(palette.current)
    }

    func choose(_ swatch: Swatch) {
        palette.choose(swatch)
        color = .custom(swatch)
    }
}

struct InkToolbar: View {
    @ObservedObject var style: InkStyle
    let board: ShotBoard
    @State private var colorsOpen = false
    @State private var sizesOpen = false

    private func toolButton(_ tool: InkTool, highlighter: Bool = false) -> some View {
        let active = style.tool == tool && (tool != .pen || style.highlight == highlighter)
        return Button {
            board.document?.choose(tool)
            if highlighter { style.highlight = true }
        } label: {
            Image(systemName: highlighter ? "highlighter" : tool.info.0)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(active ? Color.white : .primary)
                .background(active ? Color.peggyFill : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.actionHint(highlighter ? "荧光笔" : tool.info.1 + "  " + tool.rawValue.uppercased())
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(InkTool.allCases, id: \.self) { tool in
                toolButton(tool)
                if tool == .pen { toolButton(.pen, highlighter: true) }
            }
            Divider()
            Button { colorsOpen.toggle() } label: {
                Circle().fill(Color(nsColor: style.displayedColor.color)).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(.black.opacity(0.24)))
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }.actionHint("选择标注颜色 · " + style.displayedColor.value(.hex))
                .popover(isPresented: $colorsOpen, arrowEdge: .top) {
                    InkPicker(current: style.displayedColor, recent: style.palette.recent) { swatch in
                        style.choose(swatch)
                        board.document?.updateTextStyle(color: style.color)
                        colorsOpen = false
                    }
                }
            Button { sizesOpen.toggle() } label: {
                Image(systemName: "lineweight").font(.system(size: 15, weight: .medium))
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }.actionHint(style.kind.rawValue + " · " + style.kind.label(style.displayedWidth))
                .popover(isPresented: $sizesOpen, arrowEdge: .top) {
                    WidthPicker(kind: style.kind, current: style.displayedWidth) { width in
                        if style.editing != nil {
                            board.document?.updateSelected(width: width)
                            sizesOpen = false
                            return
                        }
                        style.width = width
                        if style.kind == .text { board.document?.updateTextStyle(size: InkSize.text.points(width)) }
                        sizesOpen = false
                    }
                }
            Divider()
            Button { board.document?.undoLayout() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 26, height: 26) }.actionHint("撤销  ⌘Z")
            Button { board.document?.undoLayout(redo: true) } label: { Image(systemName: "arrow.uturn.forward").frame(width: 26, height: 26) }.actionHint("重做  ⇧⌘Z")
            Button { board.document?.eraseInk() } label: { Image(systemName: "eraser").frame(width: 26, height: 26) }.actionHint("擦除全部标注，保留图片")
        }
        .buttonStyle(.plain).frame(height: 32).padding(.horizontal, 10).padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
        .padding(.vertical, 7)
    }
}

/// A nil reference is a document point. Otherwise coordinates are fractions
/// of the whole image, including any part currently outside the viewport.
struct InkSpace: Codable, Equatable {
    let file: String
    let size: CGSize
    func local(_ p: CGPoint, in card: BoardCard) -> CGPoint {
        let r = card.imageRect(size)
        return CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height)
    }
}

struct BoardInk: Codable, Equatable {
    var id = UUID()
    let tool: InkTool
    var color: InkColor
    var width: CGFloat
    let highlight: Bool
    var space: InkSpace?
    var target: InkSpace?
    var points: [CGPoint]
    var text = ""
    var textSize: CGFloat?
    var fontSize: CGFloat { textSize ?? (12 + width * 2) }
    var layer: String? { tool == .arrow && target?.file != space?.file ? nil : space?.file }
    func survives(_ names: Set<String>) -> Bool {
        [space, target].compactMap { $0 }.allSatisfy { names.contains($0.file) }
    }

    func project(_ cards: [BoardCard]) -> InkShape? {
        var visible = points
        var flags = [CGPoint]()
        var clip: CGRect?
        if let space, layer != nil {
            guard let card = cards.first(where: { $0.name == space.file }) else { return nil }
            let r = card.imageRect(space.size)
            clip = card.viewport.intersection(r)
            visible = points.map { CGPoint(x: r.minX + $0.x * r.width, y: r.minY + $0.y * r.height) }
        } else if tool == .arrow {
            for i in points.indices {
                guard let binding = i == 1 ? target : space else { continue }
                guard let card = cards.first(where: { $0.name == binding.file }) else { return nil }
                let r = card.imageRect(binding.size)
                let p = CGPoint(x: r.minX + points[i].x * r.width, y: r.minY + points[i].y * r.height)
                let box = card.viewport.intersection(r)
                let q = CGPoint(x: max(box.minX, min(p.x, box.maxX)), y: max(box.minY, min(p.y, box.maxY)))
                if q != p { flags.append(q) }
                visible[i] = q
            }
        }
        guard let start = visible.first, let end = visible.last else { return nil }
        let path = NSBezierPath()
        path.lineWidth = highlight ? InkSize.highlight.points(width) : width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: color.color]
        switch tool {
        case .rectangle:
            path.appendRect(CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized)
        case .arrow:
            path.move(to: start)
            path.line(to: end)
            let a = atan2(end.y - start.y, end.x - start.x)
            let length = min(9 + width * 2, hypot(end.x - start.x, end.y - start.y) * 0.5)
            for angle in [a - 0.45, a + 0.45] {
                path.move(to: end)
                path.line(to: CGPoint(x: end.x - length * cos(angle), y: end.y - length * sin(angle)))
            }
        case .pen:
            path.move(to: start)
            for i in visible.indices.dropFirst() {
                let prev = visible[i - 1], p = visible[i]
                path.curve(to: CGPoint(x: (prev.x + p.x) / 2, y: (prev.y + p.y) / 2), controlPoint1: prev, controlPoint2: prev)
            }
            path.line(to: end)
        case .number:
            path.appendOval(in: MarkEditing.badge(text, at: start, width: width))
        case .text:
            path.appendRect(CGRect(origin: start, size: (text as NSString).size(withAttributes: attributes)))
        case .select: return nil
        }
        return InkShape(ink: self, handles: tool == .arrow ? [start, end] : tool == .rectangle ? MarkEditing.corners(path.bounds) : [], path: path, clip: clip, flags: flags, attributes: attributes)
    }
}

struct InkShape {
    let ink: BoardInk
    let handles: [CGPoint]
    let path: NSBezierPath
    let clip: CGRect?
    let flags: [CGPoint]
    let attributes: [NSAttributedString.Key: Any]

    func contains(_ point: CGPoint) -> Bool {
        if let clip, !clip.contains(point) { return false }
        if ink.tool == .text || ink.tool == .number { return path.bounds.contains(point) }
        return path.cgPath.copy(strokingWithWidth: path.lineWidth + 10, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
    }
    func draw(selected: Bool, scale: CGFloat = 1) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if let clip { NSBezierPath(rect: clip).addClip() }
        if ink.tool == .number {
            MarkEditing.number(ink.text, rect: path.bounds, color: ink.color.color, width: ink.width)
        } else if ink.tool == .text {
            (ink.text as NSString).draw(at: path.bounds.origin, withAttributes: attributes)
        } else {
            ink.color.color.withAlphaComponent(ink.highlight ? 0.35 : 1).setStroke()
            path.stroke()
        }
        for p in flags {
            let pin = NSBezierPath(ovalIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
            NSColor.white.setFill()
            pin.fill()
            pin.lineWidth = 2
            pin.stroke()
        }
        if selected {
            MarkEditing.selection(path.bounds, handles: handles, scale: scale)
        }
    }
}
