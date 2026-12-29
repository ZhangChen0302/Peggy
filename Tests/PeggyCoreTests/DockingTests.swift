import CoreGraphics
import XCTest
@testable import PeggyCore

final class DockingTests: XCTestCase {
    let main = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let left = CGRect(x: -1470, y: 285, width: 1470, height: 956)

    func testSeamAndExposedSegment() {
        let screens = [left, main]
        XCTAssertFalse(Edge.right.hit(CGPoint(x: -1, y: 650), on: left, among: screens))
        XCTAssertFalse(Edge.left.hit(CGPoint(x: 0, y: 650), on: main, among: screens))
        XCTAssertTrue(Edge.left.hit(CGPoint(x: 0, y: 250), on: main, among: screens))
        XCTAssertTrue(Edge.right.hit(CGPoint(x: -1, y: 650), on: left, among: [left]))
    }

    func testEdgesAndCorners() {
        for (edge, point) in zip(Edge.allCases, [CGPoint(x: 1919, y: 540), CGPoint(x: 0, y: 540),
                                                 CGPoint(x: 960, y: 1079), CGPoint(x: 960, y: 0)]) {
            XCTAssertTrue(edge.hit(point, on: main, among: [main]))
            XCTAssertFalse(edge.hit(CGPoint(x: 960, y: 540), on: main, among: [main]))
            let panel = edge.frame(in: main.insetBy(dx: 0, dy: 40), size: CGSize(width: 340, height: 310))
            XCTAssertTrue(main.contains(panel))
            XCTAssertTrue(edge.retains(point, panel: panel, screen: main))
            XCTAssertFalse(edge.retains(CGPoint(x: 960, y: 540), panel: panel, screen: main))
        }
    }

    func testEntireSelectedSideIncludingBothCorners() {
        for y in 0...1080 {
            XCTAssertTrue(Edge.left.hit(CGPoint(x: 0, y: y), on: main, among: [main]))
            XCTAssertTrue(Edge.right.hit(CGPoint(x: 1919, y: y), on: main, among: [main]))
        }
        for x in 0...1920 {
            XCTAssertTrue(Edge.top.hit(CGPoint(x: x, y: 1080), on: main, among: [main]))
            XCTAssertTrue(Edge.bottom.hit(CGPoint(x: x, y: 0), on: main, among: [main]))
        }
    }

    func testOnlyExposedPartOfOffsetSeamResponds() {
        let screens = [left, main]
        XCTAssertTrue(Edge.right.hit(CGPoint(x: -1, y: 1200), on: left, among: screens))
        XCTAssertFalse(Edge.right.hit(CGPoint(x: -1, y: 1079), on: left, among: screens))
        XCTAssertFalse(Edge.left.hit(CGPoint(x: 0, y: 286), on: main, among: screens))
        XCTAssertTrue(Edge.left.hit(CGPoint(x: 0, y: 1), on: main, among: screens))
        XCTAssertFalse(Edge.left.hit(CGPoint(x: 3, y: 1), on: main, among: screens))
        XCTAssertFalse(Edge.left.hit(CGPoint(x: 0, y: -1), on: main, among: screens))
    }

    func testStackedScreensAndClipping() {
        let above = main.offsetBy(dx: 0, dy: 1080)
        XCTAssertFalse(Edge.top.hit(CGPoint(x: 960, y: 1079), on: main, among: [main, above]))
        let panel = Edge.left.frame(in: left, size: CGSize(width: 2000, height: 2000))
        XCTAssertTrue(left.contains(panel))
    }

    func testTriggerAlignsOnlyAlongEdge() {
        let size = CGSize(width: 364, height: 212)
        let point = CGPoint(x: -1110, y: 872)
        for edge in Edge.allCases {
            let anchored = edge.frame(in: left, size: size, trigger: point)
            let centered = edge.frame(in: left, size: size)
            switch edge {
            case .left, .right:
                XCTAssertEqual(anchored.midY, point.y)
                XCTAssertEqual(anchored.minX, centered.minX)
                XCTAssertEqual(centered.midY, left.midY)
            case .top, .bottom:
                XCTAssertEqual(anchored.midX, point.x)
                XCTAssertEqual(anchored.minY, centered.minY)
                XCTAssertEqual(centered.midX, left.midX)
            }
        }
    }

    func testCornerTriggersRespectDockAndMenuBar() {
        let visible = CGRect(x: 60, y: 42, width: 1860, height: 1008)
        let safe = visible.insetBy(dx: 10, dy: 10)
        for edge in Edge.allCases {
            for height in [212, 300, 388] {
                let size = CGSize(width: 364, height: height)
                let low = edge.frame(in: visible, size: size, trigger: .zero)
                let high = edge.frame(in: visible, size: size, trigger: CGPoint(x: 1920, y: 1080))
                XCTAssertTrue(safe.contains(low) && safe.contains(high))
                if edge == .left || edge == .right {
                    XCTAssertEqual(low.minY, safe.minY)
                    XCTAssertEqual(high.maxY, safe.maxY)
                } else {
                    XCTAssertEqual(low.minX, safe.minX)
                    XCTAssertEqual(high.maxX, safe.maxX)
                }
            }
        }
    }

    func testAutomaticDocking() {
        XCTAssertEqual(Edge.automatic(on: left, among: [left, main]), .left)
        XCTAssertEqual(Edge.automatic(on: main, among: [left, main]), .right)
        let right = main.offsetBy(dx: 1920, dy: 0)
        XCTAssertEqual(Edge.automatic(on: main, among: [left, main, right]), .top)
    }
}
