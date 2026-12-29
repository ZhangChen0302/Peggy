import CoreGraphics

public struct BoardMetrics: Equatable {
    public let width: CGFloat
    public let pitch: CGFloat
    public let line: CGFloat = 88
    public let height: CGFloat
    public let panelSize: CGSize

    public init<Item>(_ layout: SlotLayout<Item>, screen: CGSize, editing: Bool, library: Bool) {
        let libraryWidth: CGFloat = library ? 240 : 0
        let margins = 2 * Edge.panelInset
        width = min(30 + CGFloat(layout.columns) * 83.5, screen.width - margins - libraryWidth)
        pitch = (width - 30) / CGFloat(layout.columns)

        // Include sparse and multi-row tiles. A manual row count reserves space
        // but never forces the board to scroll before it reaches the screen edge.
        let controls: CGFloat = 124
        let minimum = library ? 3 : (editing && layout.minimumRows > 0 ? 2 : 0)
        let rows = max(minimum, layout.rows(editing: editing))
        let available = max(0, screen.height - margins - controls)
        height = min(max(CGFloat(rows) * line, library ? 372 : 0), available)
        panelSize = CGSize(width: width + libraryWidth, height: controls + height)
    }
}
