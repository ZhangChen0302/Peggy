import XCTest
import PeggyCore

final class BoardMetricsTests: XCTestCase {
    private func measure(_ layout: SlotLayout<Int>, height: CGFloat = 900, editing: Bool = false,
                         library: Bool = false) -> BoardMetrics {
        BoardMetrics(layout, screen: CGSize(width: 1440, height: height), editing: editing, library: library)
    }

    func testAutomaticGrowsPastThreeRowsAndShrinksAfterRemoval() {
        var board = SlotLayout<Int>([])
        XCTAssertEqual(measure(board).panelSize.height, 124)
        board.insert(Array(1...17))
        XCTAssertEqual(measure(board).height, 5 * 88)
        board.remove(at: 16)
        XCTAssertEqual(measure(board).height, 4 * 88)
    }

    func testManualRowsAreOnlyAMinimum() {
        var board = SlotLayout<Int>([], minimumRows: 2)
        board.insert(Array(1...25))
        XCTAssertEqual(measure(board).height, 7 * 88)
        XCTAssertEqual(measure(board, editing: true).height, 8 * 88)
        for index in (1...24).reversed() { board.remove(at: index) }
        XCTAssertEqual(measure(board).height, 2 * 88)
    }

    func testLastTileAndExactScreenLimit() {
        var slots = [Int?](repeating: nil, count: 17)
        slots[16] = 1
        let board = SlotLayout(slots, sizes: [16: .large])
        XCTAssertEqual(measure(board, height: 672).height, 528)
        XCTAssertEqual(measure(board, height: 671).height, 527)
        XCTAssertEqual(measure(board, height: 900).height, 528)
        let visible = CGRect(x: -1440, y: 35, width: 1440, height: 650)
        let size = measure(board, height: visible.height).panelSize
        for edge in PeggyCore.Edge.allCases {
            let frame = edge.frame(in: visible, size: size, trigger: .zero)
            XCTAssertEqual(frame.minY, visible.minY + 10)
            XCTAssertEqual(frame.maxY, visible.maxY - 10)
        }
    }

    func testRoomForLibraryAndEditing() {
        let empty = SlotLayout<Int>([])
        XCTAssertEqual(measure(empty, editing: true, library: true).panelSize.height, 496)
        XCTAssertEqual(measure(SlotLayout<Int>([], minimumRows: 1), editing: true).panelSize.height, 300)
    }
}
