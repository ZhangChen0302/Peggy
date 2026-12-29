import XCTest
@testable import PeggyCore

final class CardAlignmentTests: XCTestCase {
    let other = CGRect(x: 100, y: 100, width: 200, height: 100)
    func testAdjacentAndTop() {
        let result = CardAlignment(CGRect(x: 303, y: 96, width: 150, height: 80), others: [other], scale: 1)
        XCTAssertEqual(result.delta, CGPoint(x: -3, y: 4))
        XCTAssertEqual(result.lines.count, 2)
        XCTAssertEqual(result.lines.last?.end, CGPoint(x: 450, y: 100))
    }
    func testCenters() {
        let result = CardAlignment(CGRect(x: 129, y: 113, width: 150, height: 80), others: [other], scale: 1)
        XCTAssertEqual(result.delta, CGPoint(x: -4, y: -3))
    }
    func testZoomAndNearest() {
        let frame = CGRect(x: 304, y: 310, width: 100, height: 50)
        XCTAssertTrue(CardAlignment(frame, others: [other], scale: 2).lines.isEmpty)
        XCTAssertEqual(CardAlignment(frame, others: [other, other.offsetBy(dx: 5, dy: 0)], scale: 0.5).delta.x, 1)
    }
}
