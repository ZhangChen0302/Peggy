import XCTest
@testable import PeggyCore

final class BoardCardTests: XCTestCase {
    let image = CGSize(width: 1200, height: 800)
    let card = BoardCard("a", frame: CGRect(x: 400, y: 400, width: 612, height: 444))
    func testZoomAnchorAndPan() {
        var a = card
        let point = CGPoint(x: 550, y: 560)
        a.magnify(2, at: point, source: image)
        XCTAssertEqual(a.frame, card.frame)
        XCTAssertEqual((point.x - a.imageRect(image).minX) / 2, point.x - a.viewport.minX, accuracy: 0.01)
        XCTAssertEqual((point.y - a.imageRect(image).minY) / 2, point.y - a.viewport.minY, accuracy: 0.01)
        a.pan(CGPoint(x: -5000, y: 6000), source: image)
        XCTAssertEqual(a.imageRect(image).maxX, a.viewport.maxX, accuracy: 0.01)
        XCTAssertEqual(a.imageRect(image).minY, a.viewport.minY, accuracy: 0.01)
        a.reset()
        XCTAssertEqual(a, card)
    }
    func testFourCorners() {
        for i in 0..<4 {
            var a = card
            a.magnify(3, at: a.viewport.origin, source: image)
            a.resize(i, delta: CGPoint(x: 90, y: 60), source: image)
            XCTAssertEqual(a.zoom, 3)
            XCTAssertEqual(a.frame.width / a.frame.height, card.frame.width / card.frame.height, accuracy: 0.0001)
            XCTAssertEqual(a.corners[3-i].x, card.corners[3-i].x, accuracy: 0.001)
            XCTAssertEqual(a.corners[3-i].y, card.corners[3-i].y, accuracy: 0.001)
        }
    }
    func testPlacement() throws {
        var a = BoardCard.place("a", among: [], width: 1000)
        let b = BoardCard.place("b", among: [a], width: 1000)
        XCTAssertEqual(a.frame.minY, b.frame.minY)
        a.move(CGPoint(x: 120, y: 80))
        let c = BoardCard.place("c", among: [a,b], width: 1000)
        XCTAssertFalse(c.frame.intersects(a.frame) || c.frame.intersects(b.frame))
        XCTAssertEqual(try JSONDecoder().decode([BoardCard].self, from: JSONEncoder().encode([a,b,c])), [a,b,c])
    }
}
