import XCTest
import PeggyCore

final class ShotGeometryTests: XCTestCase {
    let geometry = ShotGeometry(bounds: CGRect(x: 0, y: 0, width: 800, height: 600), pixels: CGSize(width: 1600, height: 1200))

    func testCropConvertsOriginAndReverseDrag() {
        let r = CGRect(x: 400, y: 550, width: -320, height: -170)
        XCTAssertEqual(geometry.crop(r), CGRect(x: 160, y: 100, width: 640, height: 340))
        XCTAssertEqual(geometry.crop(CGRect(x: -20, y: -50, width: 50, height: 100)), CGRect(x: 0, y: 1100, width: 60, height: 100))
        XCTAssertEqual(geometry.crop(.zero), .zero)
    }

    func testPixelRoundTripOnScaledAndOffsetCanvas() {
        let g = ShotGeometry(bounds: CGRect(x: 45, y: 10, width: 700, height: 480), pixels: CGSize(width: 1280, height: 877))
        let r = CGRect(x: 1, y: 12, width: 961, height: 383)
        XCTAssertEqual(g.crop(g.rect(for: r)), r)
        XCTAssertEqual(g.crop(g.bounds).size, g.pixels)
    }

    func testResizeAndMove() throws {
        let r = CGRect(x: 20, y: 100, width: 80, height: 60)
        let next = try XCTUnwrap(geometry.resized(r, width: 301, height: 99))
        XCTAssertEqual(next.maxY, r.maxY)
        XCTAssertEqual(geometry.crop(next).size, CGSize(width: 301, height: 99))
        XCTAssertNil(geometry.resized(r, width: 2000, height: 1))
        XCTAssertNil(geometry.resized(r, width: 1, height: 321))
        XCTAssertEqual(geometry.moved(r, dx: -200, dy: 900), CGRect(x: 0, y: 540, width: 80, height: 60))
    }

    func testToolbarFitsAtBothEdges() {
        for y: CGFloat in [0, 440] {
            let r = CGRect(x: 0, y: y, width: 28, height: 160)
            let bar = geometry.toolbar(for: r, size: CGSize(width: 520, height: 42), visible: geometry.bounds)
            XCTAssertTrue(geometry.bounds.contains(bar))
            XCTAssertFalse(r.intersects(bar))
        }
    }
}
