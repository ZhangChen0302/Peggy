import XCTest
import PeggyCore

final class TextDiffTests: XCTestCase {
    func testAlignment() throws {
        let d = try TextDiff("a\nb\nc\nd\ne", "b\n改\nd\ne\nf")
        XCTAssertEqual(d.groups, [0,2,5])
        XCTAssertEqual([d.deleted,d.modified,d.added],[1,1,1])
        XCTAssertEqual(d.rows.compactMap(\.left), Array(0..<5))
        XCTAssertEqual(d.rows.compactMap(\.right), Array(0..<5))
    }
    func testUnicode() throws {
        let d = try TextDiff("名字👩‍💻甲","名字👩‍💻乙")
        XCTAssertEqual(d.rows.first?.inserted,[3])
        XCTAssertEqual(d.rows.first?.removed,[3])
    }
    func testWhitespaceAndEndings() throws {
        XCTAssertTrue(try TextDiff(" a\r\n\tb","a\nb ",trim:true).groups.isEmpty)
        XCTAssertEqual(try TextDiff("x","x\n").added,1)
        XCTAssertEqual(try TextDiff("","a\n\nb").added,3)
        XCTAssertTrue(try TextDiff("","").rows.isEmpty)
    }
    func testLimits() throws {
        let text = String(repeating:"a\n",count:3000)
        XCTAssertThrowsError(try TextDiff(text,String(repeating:"b\n",count:3000)))
        XCTAssertEqual(try TextDiff(text,text+"x").modified,1)
    }
}
