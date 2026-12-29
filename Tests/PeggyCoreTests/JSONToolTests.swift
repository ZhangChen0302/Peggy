import XCTest
import PeggyCore

final class JSONToolTests: XCTestCase {
    func testLiterals() throws {
        let raw = #"{"z":12345678901234567890,"a":"a, b\"c","z":[{},[],true,null,2.00e3]}"#
        let pretty = try JSONOperation.format.apply(raw, indent: 4)
        XCTAssertTrue(pretty.contains("\n    \"z\": "))
        XCTAssertEqual(try JSONOperation.compact.apply(pretty), raw)
        XCTAssertEqual(try JSONOperation.format.apply(" true "), "true")
    }

    func testEscapes() throws {
        let raw = " {\n\"中文\":\"🚀\\t\"\n} "
        for quotes in [true,false] {
            let escaped = try JSONOperation.escape.apply(raw, quotes: quotes)
            XCTAssertEqual(try JSONOperation.unescape.apply(escaped), raw)
        }
        XCTAssertEqual(try JSONOperation.unescape.apply(#"\u4e2d\u6587"#), "中文")
        XCTAssertThrowsError(try JSONOperation.unescape.apply(#"\q"#))
    }

    func testInvalid() {
        for s in ["[1,]", "{", "null true", "abc", "{\"x\": }"] {
            XCTAssertThrowsError(try JSONOperation.format.apply(s))
        }
        XCTAssertThrowsError(try JSONOperation.compact.apply(String(repeating:" ",count:2_000_001)))
    }
}
