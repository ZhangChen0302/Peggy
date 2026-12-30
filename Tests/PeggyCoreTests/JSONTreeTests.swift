import XCTest
import PeggyCore

final class JSONTreeTests: XCTestCase {
    let sample = #"{"items":[{"id":1,"name":"雨"},{"id":2,"name":"晴"}],"a.b":{"id":null},"id":12345678901234567890}"#
    func testMapSearch() throws {
        let tree = try JSONTree(#"{"tools":["\u753b板","OCR"],"nested":{"id":null},"active":true}"#)
        XCTAssertEqual(try tree.mapMatches("画板"), [2])
        XCTAssertEqual(try tree.mapMatches("ocr"), [3])
        XCTAssertEqual(try tree.mapMatches("TOOL"), [1])
        XCTAssertEqual(try tree.mapMatches("null"), [5])
        XCTAssertEqual(try tree.mapMatches("true"), [6])
        XCTAssertEqual(try tree.mapMatches("$.tools[::-1]"), [3,2])
        XCTAssertEqual(tree.reveals(2, through: [0,1,4]), [4])
        XCTAssertThrowsError(try tree.mapMatches("$["))
    }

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
        for q in ["", "items", "$.", "$[", "$..", "$[?(@.x ==)]", "$[1", "$.a]", "$[]"] {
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

extension JSONTreeTests {
    func testSlice() throws {
        let tree = try JSONTree("[0,1,2,3,4]")
        for (q,expected) in [("$[1:4]",["1","2","3"]),("$[-2:]",["3","4"]),("$[::2]",["0","2","4"]),
                             ("$[::-1]",["4","3","2","1","0"]),("$[4:0:-2]",["4","2"]),("$[-1]",["4"]),
                             ("$[8:]",[]),("$[1:1]",[]),("$[-100:2]",["0","1"])] {
            XCTAssertEqual(try tree.query(q).map(tree.value),expected,q)
        }
        XCTAssertThrowsError(try tree.query("$[::0]"))
        XCTAssertEqual(try tree.query("$[?(@ >= 2 && @ < 4)]").map(tree.value), ["2","3"])
    }

    func testConditions() throws {
        let tree = try JSONTree(#"{"rows":[{"id":1,"ok":false,"info":{"name":"甲"}},{"id":2,"ok":true},{"id":3,"ok":null},{"id":4}]}"#)
        func ids(_ expr: String) throws -> [String] {
            try tree.query("$.rows[?(" + expr + ")].id").map(tree.value)
        }
        XCTAssertEqual(try ids("@.ok"),["1","2","3"])
        XCTAssertEqual(try ids("!@.ok || @.ok == null"),["3","4"])
        XCTAssertEqual(try ids("@.ok == false && @.info['name'] == '甲'"),["1"])
        XCTAssertEqual(try ids("@.id >= 1.5 && @.ok == true"),["2"])
        XCTAssertEqual(try ids("@.id == '2'"),[])
        XCTAssertEqual(try ids("(@.id == 1 || @.id > 2) && @.ok != null"),["1"])
        XCTAssertEqual(try tree.query("$.rows[::-1].id").map(tree.value),["4","3","2","1"])
        XCTAssertThrowsError(try ids("@.id = 1"))
        XCTAssertThrowsError(try ids("@.id >"))
    }
}

extension JSONTreeTests {
    func testNodeEdit() throws {
        let raw = #" { "a b" : "a b", "n": 12345678901234567890, "more" : [false, null] } "#
        let tree = try JSONTree(raw)
        var field = tree.edit(1)
        field.key = "n"
        XCTAssertThrowsError(try tree.applying(field, to: raw))
        field.key = "中文"
        field.text = "引号\"\n\\"
        XCTAssertEqual(try tree.applying(field, to: raw), #" { "中文" : "引号\"\n\\", "n": 12345678901234567890, "more" : [false, null] } "#)
        var n = tree.edit(2)
        for bad in ["01","NaN","1,2","true","3."] {
            n.text = bad
            XCTAssertThrowsError(try tree.applying(n, to: raw))
        }
        n.text = "-1.23e+8"
        XCTAssertTrue(try tree.applying(n, to: raw).contains("-1.23e+8"))
        var flag = tree.edit(4)
        flag.text = "true"
        XCTAssertTrue(try tree.applying(flag, to: raw).contains("[true, null]"))
        var empty = tree.edit(5)
        empty.kind = .string
        empty.text = "false"
        XCTAssertTrue(try tree.applying(empty, to: raw).contains(#"[false, "false"]"#))
        var obj = tree.edit(3)
        obj.key = "items"
        XCTAssertTrue(try tree.applying(obj, to: raw).contains(#""items" : [false, null]"#))
    }
}
