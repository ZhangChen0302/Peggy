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

extension TextDiffTests {
    func testFoldedHighlightAndFilter() throws {
        let d = try TextDiff("Hello\n ABC1\nend\nlast", "HELLO\nabc2 \nend\nnew", trim: true, ignoreCase: true)
        XCTAssertEqual(d.differences.map(\.id), [1,3])
        XCTAssertEqual(d.differences.first?.removed, [4])
        XCTAssertEqual(d.differences.first?.inserted, [3])
        XCTAssertEqual(d.original.first, "Hello")
    }

    func testObjectOrderAndCase() throws {
        let a = #"{"name":"PEGGY","data":{"number":1}}"#
        let b = #"{ "data": {"number":1.0}, "name":"Peggy" }"#
        XCTAssertEqual(try TextDiff(a,b,json:true).modified, 1)
        XCTAssertTrue(try TextDiff(a,b,ignoreCase:true,json:true).differences.isEmpty)
        let keys = try TextDiff(#"{"A":1}"#, #"{"a":1}"#, ignoreCase:true,json:true)
        XCTAssertEqual([keys.deleted,keys.added],[1,1])
    }

    func testTypesPathsAndArrays() throws {
        let d = try TextDiff(#"{"a.b":null,"x":[1,true],"z":[]}"#, #"{"x":[true,1],"z":{},"a":{"b":null}}"#, json:true)
        XCTAssertEqual([d.deleted,d.added,d.modified],[1,1,3])
        XCTAssertTrue(d.original.contains(#"$["a.b"] = null"#))
        XCTAssertTrue(d.revised.contains("$.a.b = null"))
        XCTAssertTrue(d.revised.contains("$.x[0] = true"))
        XCTAssertEqual(d.groups.count,5)
        XCTAssertEqual(try TextDiff("1",#""1""#,json:true).modified,1)
    }

    func testInvalidSide() {
        XCTAssertThrowsError(try TextDiff("{}", "{", json:true)) { error in
            guard case TextDiff.Failure.invalidJSON(false) = error else { return XCTFail() }
        }
    }
}

extension TextDiffTests {
    func testExactJSONNumbers() throws {
        for (a,b) in [("1.0000000000000001","1.0"),("0.30000000000000001","0.3"),
                      ("12345678901234567890123456789012345678901","12345678901234567890123456789012345678902")] {
            let diff = try TextDiff(a,b,json:true)
            XCTAssertEqual(diff.modified,1)
            XCTAssertEqual(diff.original,["$ = " + a])
            let tree = try JSONTree("[\(a),\(b)]")
            XCTAssertEqual(try tree.query("$[?(@ == \(b))]"), [2])
        }
        XCTAssertTrue(try TextDiff("[-0,1.20e+2,-0.001]", "[0,120,-1e-3]", json:true).differences.isEmpty)
        let tree = try JSONTree("[-2,-1,0,0.02,0.1,0.10000000000000001]")
        XCTAssertEqual(try tree.query("$[?(@ < 0.10000000000000001)]"),[1,2,3,4,5])
        XCTAssertEqual(try tree.query("$[?(@ < -1)]"),[1])
    }

    func testDuplicateFieldsAndBOM() throws {
        let dup = #"{"x":[{"id":1,"\u0069d":2}]}"#
        XCTAssertThrowsError(try TextDiff("{}", dup, json:true))
        XCTAssertThrowsError(try TextDiff(dup, "{}", json:true))
        let tree = try JSONTree("\u{feff}{\"id\":3}")
        XCTAssertEqual(try tree.query("$.id").map(tree.value), ["3"])
        XCTAssertEqual(try JSONOperation.compact.apply("\u{feff}[\"\u{feff}\"]"), "[\"\u{feff}\"]")
    }
}
