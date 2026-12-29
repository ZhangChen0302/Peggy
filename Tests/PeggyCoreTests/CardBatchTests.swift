import XCTest
@testable import PeggyCore

final class CardBatchTests: XCTestCase {
    let cards = [
        BoardCard("a", frame: CGRect(x: 160, y: 100, width: 260, height: 160)),
        BoardCard("b", frame: CGRect(x: 30, y: 350, width: 380, height: 270)),
        BoardCard("c", frame: CGRect(x: 610, y: 60, width: 310, height: 180))
    ]
    let group: Set<String> = ["a", "c"]

    func testAllAxes() {
        for (action, axis) in [(CardBatch.left, \CGRect.minX), (.centerX, \.midX), (.right, \.maxX),
                               (.top, \.minY), (.centerY, \.midY), (.bottom, \.maxY)] {
            let next = action.apply(to: cards, selected: group)
            XCTAssertEqual(next[0].frame[keyPath: axis], next[2].frame[keyPath: axis])
            XCTAssertEqual(next[1], cards[1])
            XCTAssertEqual(next.map { $0.frame.size }, cards.map { $0.frame.size })
        }
    }
    func testRowsAndColumns() {
        let row = CardBatch.row.apply(to: cards, selected: group)
        XCTAssertEqual(row[2].frame.minX - row[0].frame.maxX, 20)
        XCTAssertEqual(row[2].frame.minY, row[0].frame.minY)
        let col = CardBatch.column.apply(to: cards, selected: group)
        XCTAssertEqual(col[0].frame.minY - col[2].frame.maxY, 20)
        XCTAssertEqual(col[0].frame.minX, col[2].frame.minX)
        XCTAssertEqual(col[1], cards[1])
    }
    func testMatchViewportAndCustomGap() {
        for action in [CardBatch.equalWidth, .equalHeight] {
            let matched = action.apply(to: cards, selected: group)
            XCTAssertEqual(matched[1], cards[1])
            for i in [0, 2] {
                let a = cards[i].viewport, b = matched[i].viewport
                XCTAssertEqual(a.width / a.height, b.width / b.height, accuracy: 0.0001)
                XCTAssertEqual(cards[i].frame.origin, matched[i].frame.origin)
            }
        }
        let column = CardBatch.column.apply(to: cards, selected: group, gap: 42)
        XCTAssertEqual(column[0].frame.minY - column[2].frame.maxY, 42)
    }
    func testLayersPreserveOrder() {
        XCTAssertEqual(CardBatch.front.apply(to: cards, selected: group).map(\.name), ["b","a","c"])
        XCTAssertEqual(CardBatch.back.apply(to: cards, selected: group).map(\.name), ["a","c","b"])
    }
}
