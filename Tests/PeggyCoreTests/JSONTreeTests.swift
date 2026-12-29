import XCTest
import PeggyCore

final class JSONTreeTests: XCTestCase {
    let sample = #"{"items":[{"id":1,"name":"雨"},{"id":2,"name":"晴"}],"a.b":{"id":null},"id":12345678901234567890}"#
    func testQuery() throws {
        let tree = try JSONTree(sample)
        XCTAssertEqual(try tree.query("$.items[*].name").map(tree.value), [#""雨""#,#""晴""#])
        XCTAssertEqual(try tree.query("$..id").map(tree.value), ["1","2","null","12345678901234567890"])
        XCTAssertEqual(try tree.query("$['a.b'].id").map(tree.value), ["null"])
        XCTAssertEqual(try tree.query("$.items[1].id").map(tree.value), ["2"])
        XCTAssertTrue(try tree.query("$.missing").isEmpty)
        XCTAssertEqual(tree.fields("ID").count, 4)
        XCTAssertEqual(tree.visible(collapsed: [0]), [0])
        XCTAssertEqual(tree.visible(collapsed: [1]).count, 5)
        for node in tree.nodes { XCTAssertEqual(try tree.query(node.path), [node.id]) }
    }
    func testInvalid() throws {
        let tree = try JSONTree(sample)
        for q in ["$", "$.*", "$..*", "$..[\"id\"]"] { XCTAssertFalse(try tree.query(q).isEmpty) }
        for q in ["", "items", "$.", "$[", "$..", "$[?(@.x)]", "$[1", "$.a]", "$[]"] {
            XCTAssertThrowsError(try tree.query(q), q)
        }
        XCTAssertThrowsError(try JSONTree("{"))
    }
    func testSpecialKeys() throws {
        let tree = try JSONTree(#"[{"a\"b":true,"":[],"😃":"a,b","x":1,"x":2}]"#)
        XCTAssertEqual(try tree.query("$[0].x").map(tree.value), ["1","2"])
        for node in tree.nodes { XCTAssertTrue(try tree.query(node.path).contains(node.id)) }
    }
}
