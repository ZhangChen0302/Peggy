import XCTest
@testable import PeggyCore

final class WindowPlacementTests: XCTestCase {
    let saved = WindowPlacement(frame: CGRect(x: -1450, y: 300, width: 900, height: 600),
                                display: 2, area: CGRect(x: -1600, y: 0, width: 1600, height: 950))
    func testRearrangedDisplay() throws {
        let decoded = try JSONDecoder().decode(WindowPlacement.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(decoded.display, 2)
        XCTAssertEqual(decoded.restored(in: CGRect(x: 1200, y: 100, width: 1600, height: 950), center: false),
                       CGRect(x: 1350, y: 400, width: 900, height: 600))
    }
    func testUnplugAndResize() {
        let area = CGRect(x: 0, y: 50, width: 780, height: 700)
        XCTAssertEqual(saved.restored(in: area, center: true), CGRect(x: 0, y: 100, width: 780, height: 600))
        XCTAssertEqual(WindowPlacement.fit(CGRect(x: -1500, y: 800, width: 600, height: 400), in: area),
                       CGRect(x: 0, y: 350, width: 600, height: 400))
    }
    func testAcrossSeamAndClippedControls() {
        let left = CGRect(x: -1200, y: 0, width: 1200, height: 900)
        let right = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = CGRect(x: -120, y: 120, width: 600, height: 480)
        XCTAssertNil(WindowPlacement.recoveryArea(for: frame, areas: [left, right], pointer: .zero))
        XCTAssertEqual(WindowPlacement.recoveryArea(for: frame, areas: [right], pointer: .zero), right)
        XCTAssertEqual(WindowPlacement.recoveryArea(for: frame, areas: [left.offsetBy(dx: 0, dy: -400), right], pointer: .zero), right)
    }

    func testLostDisplayUsesPointer() {
        let left = CGRect(x: -1000, y: 0, width: 1000, height: 900)
        let right = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let lost = CGRect(x: 3000, y: 100, width: 600, height: 400)
        XCTAssertEqual(WindowPlacement.recoveryArea(for: lost, areas: [right, left], pointer: CGPoint(x: -300, y: 150)), left)
        XCTAssertNil(WindowPlacement.recoveryArea(for: lost, areas: [], pointer: .zero))
    }

    func testContentDeterminesHeight() {
        XCTAssertEqual(saved.restored(in: CGRect(x: 0, y: 0, width: 1200, height: 800), center: false,
                                      fixedSize: CGSize(width: 484, height: 334)),
                       CGRect(x: 150, y: 416, width: 484, height: 334))
    }
}
