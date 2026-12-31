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

extension TextDiffTests {
    func testJSONSourceHighlights() throws {
        let left = "\u{feff} {\r\n" + #" "😀": "中 文", "data": [1, 1, "a\nb"], "old" : null }"#
        let right = #"{"data":[1,2,"a\nb"],"😀":"新","add":true}"#
        let diff = try TextDiff(left, right, json: true)
        XCTAssertEqual(diff.groups.count, diff.jsonChanges.count)
        XCTAssertEqual(diff.jsonChanges.compactMap { $0.left.map((left as NSString).substring(with:)) }.sorted(),
                       ["1", #""中 文""#, #""old" : null"#].sorted())
        XCTAssertEqual(diff.jsonChanges.compactMap { $0.right.map((right as NSString).substring(with:)) }.sorted(),
                       ["2", #""新""#, #""add":true"#].sorted())
        let entry = try XCTUnwrap(diff.jsonChanges.first { $0.path == "$.data[1]" })
        XCTAssertEqual(entry.left?.location, (left as NSString).range(of: "1, \"").location)
    }

    func testEscapedJSONKeysAndRoot() throws {
        let source = #"{"\u4e2d.a": [true, {"a":0}]}"#
        let diff = try TextDiff(source, #"{"中.a":[true,{"a":3}]}"#, json: true)
        XCTAssertEqual(diff.jsonChanges.count, 1)
        let range = try XCTUnwrap(diff.jsonChanges.first?.left)
        XCTAssertEqual((source as NSString).substring(with: range), "0")
        XCTAssertEqual(try TextDiff("  10 ", "2", json: true).jsonChanges.first?.left, NSRange(location: 2, length: 2))
    }
}

extension TextDiffTests {
    func testFormatPairPreservesTokensAndOrdersNestedFields() throws {
        let a = #"{"rows":[{"b":1,"a":0}],"z":true}"#
        let b = #"{"new":1,"z":false,"rows":[{"a":1.0000000000000001,"\u0062":"a\/b"},2,1]}"#
        let pair = try JSONTree.formatPair(a, b)
        XCTAssertEqual(try JSONOperation.compact.apply(pair.0), a)
        XCTAssertEqual(try JSONOperation.compact.apply(pair.1),
                       #"{"rows":[{"\u0062":"a\/b","a":1.0000000000000001},2,1],"z":false,"new":1}"#)
        XCTAssertTrue(try TextDiff(pair.1, b, json: true).groups.isEmpty)
        XCTAssertEqual(try JSONTree.formatPair(pair.0, pair.1).1, pair.1)
        XCTAssertEqual(try JSONTree.formatPair("", b).1, try JSONOperation.format.apply(b))
        XCTAssertThrowsError(try JSONTree.formatPair(a, "{"))
        XCTAssertThrowsError(try JSONTree.formatPair(#"{"x":1,"x":2}"#, b))
    }
}
