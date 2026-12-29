import XCTest
import PeggyCore

final class ScratchTextTests: XCTestCase {
    func testJSON() {
        let raw = #"{"z":123456789012345678901,"a":["a \" } ,",{},[]],"z":1e-3}"#
        let formatted = ScratchText.json(raw, pretty: true)
        XCTAssertEqual(formatted.flatMap { ScratchText.json($0, pretty: false) }, raw)
        XCTAssertEqual(ScratchText.json("[1,2]", pretty: true), "[\n  1,\n  2\n]")
        XCTAssertNil(ScratchText.json("{bad}", pretty: true))
    }
    func testTime() {
        let utc = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(ScratchText.date("1700000000", zone: utc), "2023-11-14 22:13:20.000 +00:00")
        XCTAssertEqual(ScratchText.date("1700000000123", zone: utc), "2023-11-14 22:13:20.123 +00:00")
        XCTAssertNil(ScratchText.date("123"))
    }
}
