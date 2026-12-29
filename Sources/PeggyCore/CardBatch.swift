import Foundation

public enum CardBatch: String, CaseIterable {
    case left = "左对齐", centerX = "水平居中", right = "右对齐"
    case top = "顶对齐", centerY = "垂直居中", bottom = "底对齐"
    case row = "横向等距排列", column = "纵向等距排列"
    case equalWidth = "统一宽度", equalHeight = "统一高度"
    case front = "移到最前", back = "移到最后", reset = "重置图片视野"

    public func apply(to source: [BoardCard], selected: Set<String>, gap: CGFloat = 20) -> [BoardCard] {
        var cards = source
        let indices = cards.indices.filter { selected.contains(cards[$0].name) }
        guard !indices.isEmpty else { return cards }
        let bounds = indices.reduce(CGRect.null) { $0.union(cards[$1].frame) }
        switch self {
        case .front, .back:
            let group = indices.map { cards[$0] }
            let rest = cards.filter { !selected.contains($0.name) }
            return self == .front ? rest + group : group + rest
        case .equalWidth, .equalHeight:
            let width = self == .equalWidth
            let target = indices.map { width ? cards[$0].frame.width : cards[$0].frame.height }.max() ?? 0
            for i in indices { cards[i].matchDimension(target, width: width) }
        case .row, .column:
            let row = self == .row
            let sorted = indices.sorted {
                let a = cards[$0].frame, b = cards[$1].frame
                return row ? a.midX < b.midX : a.midY < b.midY
            }
            var point = bounds.origin
            for i in sorted {
                let frame = cards[i].frame
                cards[i].move(CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
                if row { point.x += frame.width + gap } else { point.y += frame.height + gap }
            }
        default:
            for i in indices {
                let frame = cards[i].frame
                var delta = CGPoint.zero
                switch self {
                case .left: delta.x = bounds.minX - frame.minX
                case .right: delta.x = bounds.maxX - frame.maxX
                case .centerX: delta.x = bounds.midX - frame.midX
                case .top: delta.y = bounds.minY - frame.minY
                case .bottom: delta.y = bounds.maxY - frame.maxY
                case .centerY: delta.y = bounds.midY - frame.midY
                case .reset: cards[i].reset()
                default: break
                }
                cards[i].move(delta)
            }
        }
        return cards
    }
}
