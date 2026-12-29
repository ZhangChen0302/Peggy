import XCTest
import PeggyCore

final class LayoutTests: XCTestCase {
    func testCustomSizesPersistAlongsideLegacySizes() throws {
        let data = Data(#"["single","wide","tall","long","square","large","3x2","8x7"]"#.utf8)
        let sizes = try JSONDecoder().decode([TileSize].self, from: data)
        XCTAssertEqual(sizes, [.single, .wide, .tall, .long, .square, .large,
                               TileSize(columns: 3, rows: 2), TileSize(columns: 8, rows: 7)])
        XCTAssertEqual(try JSONEncoder().encode(sizes), data)
        for bad in ["0x2", "9x2", "1x-1", "3x99999999"] {
            XCTAssertThrowsError(try JSONDecoder().decode(TileSize.self, from: JSONEncoder().encode(bad)))
        }
    }

    func testCustomTileFitsRightEdgeAndNarrowerBoard() {
        var layout = SlotLayout(["A", nil, nil, nil, nil, "B"], columns: 6)
        let big = TileSize(columns: 5, rows: 4)
        XCTAssertEqual(layout.resizeFitting(at: 5, to: big), 1)
        XCTAssertEqual(layout.owner(at: 23), 1)
        layout.setBoard(columns: 4, minimumRows: 0)
        let index = layout.slots.firstIndex(of: "B")!
        XCTAssertEqual(layout.size(at: index), TileSize(columns: 4, rows: 4))
        XCTAssertEqual(layout[0], "A")
        layout.insert(["C"], size: big)
        XCTAssertEqual(layout.size(at: layout.slots.firstIndex(of: "C")!).columns, 4)
        XCTAssertEqual(layout, SlotLayout(layout.slots, sizes: layout.sizes))
    }

    func testEmptySlotAndSwap() {
        var layout = SlotLayout(["A", "B", "C"])
        layout.move(from: 0, to: 6)
        XCTAssertEqual(layout.slots, [nil,"B","C",nil,nil,nil,"A"])
        layout.move(from: 1, to: 6)
        XCTAssertEqual(layout.slots, [nil,"A","C",nil,nil,nil,"B"])
        layout.remove(at: 6)
        XCTAssertEqual(layout.slots, [nil,"A","C"])
        XCTAssertEqual(layout.rows(editing: true), 2)
    }

    func testInvalidDropsDoNothing() {
        var layout = SlotLayout(["A",nil,"C"])
        for (source,target) in [(0,8),(0,-1),(1,2),(-1,1),(99,0),(0,0)] {
            layout.move(from: source, to: target)
        }
        XCTAssertEqual(layout.slots, ["A",nil,"C"])
    }

    func testEmptyBoardAndPreferredPlacement() {
        var layout = SlotLayout<String>([])
        XCTAssertEqual(layout.rows(editing: true), 1)
        layout.insert(["A","A","B"], at: 3)
        XCTAssertEqual(layout.slots, ["B",nil,nil,"A"])
        layout.insert(["C"], at: 0)
        XCTAssertEqual(layout.slots, ["B","C",nil,"A"])
    }

    func testAtomicUndoAndRedo() {
        let original = SlotLayout(["A","B"])
        var edit = LayoutEdit(original)
        edit.apply { $0.move(from: 0, to: 1) }
        edit.undo()
        XCTAssertEqual(edit.draft, original)
        XCTAssertFalse(edit.canUndo)
        edit.redo()
        XCTAssertEqual(edit.draft.slots, ["B","A"])
        edit.undo()
        edit.apply { $0.remove(at: 0) }
        XCTAssertFalse(edit.canRedo)
        XCTAssertEqual(original.slots, ["A","B"])
    }

    func testSizeRestorationAndCoveredCells() {
        var layout = SlotLayout(["A",nil,"B"], sizes: [0: .square, 2: .wide])
        XCTAssertEqual(layout.slots, ["A",nil,"B",nil,nil,nil])
        XCTAssertEqual(layout.rows(editing: false), 2)
        XCTAssertEqual(layout.owner(at: 5), 0)
        XCTAssertEqual(layout.size(at: 3), .wide)
        XCTAssertNil(layout.owner(at: 6))
        XCTAssertEqual(layout, SlotLayout(layout.slots, sizes: layout.sizes))
        layout.insert(["C"], at: 4)
        XCTAssertEqual(layout[6], "C")
        layout.remove(at: 5)
        XCTAssertEqual(layout.slots, [nil,nil,"B",nil,nil,nil,"C"])
        XCTAssertEqual(layout.sizes, [2: .wide])
    }

    func testEqualFootprintSwapAndOverlappingMove() {
        var layout = SlotLayout(["A",nil,"B"], sizes: [0: .wide, 2: .wide])
        layout.move(from: 0, to: 2)
        XCTAssertEqual(layout.slots, ["B",nil,"A",nil])
        layout.remove(at: 0)
        layout.move(from: 2, to: 1)
        XCTAssertEqual(layout.slots, [nil,"A",nil])
        XCTAssertEqual(layout.sizes, [1: .wide])
        XCTAssertEqual(layout.owner(at: 2), 1)
        XCTAssertNil(layout.owner(at: 3))
    }

    func testResizeYieldsOnlyDirectConflictsAndUndoesAtomically() {
        let layout = SlotLayout(["A",nil,"B",nil,nil,nil,nil,nil,"C"], sizes: [0: .square, 2: .square])
        var edit = LayoutEdit(layout)
        edit.apply { $0.resize(at: 0, to: .large) }
        let expanded = edit.draft
        XCTAssertEqual(expanded.size(at: 7), .large)
        XCTAssertEqual(expanded[8], "C")
        XCTAssertEqual(expanded[10], "B")
        XCTAssertEqual(expanded.size(at: 15), .square)
        edit.undo()
        XCTAssertEqual(edit.draft, layout)
        edit.redo()
        XCTAssertEqual(edit.draft, expanded)
        edit.apply { $0.resize(at: 0, to: .square) }
        XCTAssertNil(edit.draft.owner(at: 7))
        XCTAssertEqual(edit.draft[10], "B")
        XCTAssertEqual(edit.draft[8], "C")
    }

    func testOutOfBoundsAndDamagedSizesPreserveAnchors() {
        var layout = SlotLayout(["A","B",nil,"C"], sizes: [-1: .wide, 0: .square, 3: .large, 50: .square])
        XCTAssertEqual(layout.sizes, [:])
        let initial = layout
        layout.resize(at: 3, to: .wide)
        XCTAssertEqual(layout, initial)
        layout.resize(at: 1, to: .wide)
        let prior = layout
        layout.move(from: 1, to: 7)
        XCTAssertEqual(layout, prior)
        layout.move(from: 1, to: Int.max)
        XCTAssertEqual(layout, prior)
    }

    func testSizedInsertionSkipsInvalidHoles() {
        var layout = SlotLayout(["A",nil,nil,"B"])
        layout.insert(["C","D"], at: 3, size: .square)
        XCTAssertEqual(layout[1], "C")
        XCTAssertEqual(layout[8], "D")
        layout.insert(["E"], size: .large)
        XCTAssertEqual(layout[16], "E")
        XCTAssertEqual(layout.rows(editing: false), 6)
    }

    func testBoardLimitsAndReservedRows() {
        var layout = SlotLayout<String>([], columns: Int.min, minimumRows: Int.max)
        XCTAssertEqual(layout.columns, 4)
        XCTAssertEqual(layout.rows(editing: false), 6)
        XCTAssertEqual(layout.rows(editing: true), 6)
        layout.setBoard(columns: Int.max, minimumRows: 6)
        XCTAssertEqual(layout.columns, 8)
        layout.insert(["A"], at: 47, size: .tall)
        XCTAssertEqual(layout.owner(at: 55), 47)
        XCTAssertEqual(layout.rows(editing: false), 7)
        XCTAssertEqual(layout.rows(editing: true), 8)
        layout.remove(at: 55)
        XCTAssertEqual(layout.rows(editing: false), 6)
        layout.setBoard(columns: 8, minimumRows: -1)
        XCTAssertEqual(layout.rows(editing: false), 0)
        XCTAssertEqual(layout.rows(editing: true), 1)
    }

    func testWidenPreservesCoordinatesAndUndo() {
        let initial = SlotLayout(["A",nil,nil,"B",nil,nil,nil,nil,nil,"C"], sizes: [0: .long, 3: .tall])
        var edit = LayoutEdit(initial)
        edit.apply { $0.setBoard(columns: 7, minimumRows: 5) }
        let expanded = edit.draft
        XCTAssertEqual(expanded.owner(at: 2), 0)
        XCTAssertEqual(expanded.owner(at: 10), 3)
        XCTAssertEqual(expanded[15], "C")
        XCTAssertEqual(expanded.rows(editing: true), 5)
        edit.undo()
        XCTAssertEqual(edit.draft, initial)
        edit.redo()
        XCTAssertEqual(edit.draft, expanded)
        edit.apply { $0.setBoard(columns: 4, minimumRows: 0) }
        XCTAssertEqual(edit.draft, initial)
    }

    func testNarrowingReservesUnchangedTilesBeforeOverflow() {
        var layout = SlotLayout<String>([], columns: 8, minimumRows: 6)
        layout.insert(["A"], at: 0, size: .long)
        layout.insert(["B"], at: 3, size: .square)
        layout.insert(["C"], at: 10, size: .tall)
        layout.insert(["D"], at: 47)
        layout.setBoard(columns: 4, minimumRows: 0)
        XCTAssertEqual(layout[0], "A")
        XCTAssertEqual(layout[6], "C")
        XCTAssertEqual(layout.owner(at: 10), 6)
        XCTAssertEqual(layout[4], "B")
        XCTAssertEqual(layout.owner(at: 9), 4)
        XCTAssertEqual(layout[23], "D")
        XCTAssertEqual(layout.rows(editing: false), 6)
    }

    func testResizeFittingShiftsLeftAndDisplacesInOneEdit() {
        let layout = SlotLayout(["A",nil,"B",nil,"C","D"], sizes: [2: .wide, 5: .tall], columns: 6)
        var edit = LayoutEdit(layout)
        edit.apply { draft in
            XCTAssertNil(draft.resizeFitting(at: 1, to: .large))
            XCTAssertEqual(draft.resizeFitting(at: 11, to: .large), 2)
        }
        XCTAssertEqual(edit.draft[2], "D")
        XCTAssertEqual(edit.draft.size(at: 11), .large)
        XCTAssertEqual(edit.draft[0], "A")
        XCTAssertEqual(edit.draft.slots.compactMap { $0 }.sorted(), ["A","B","C","D"])
        XCTAssertEqual(edit.draft, SlotLayout(edit.draft.slots, sizes: edit.draft.sizes, columns: 6))
        edit.undo()
        XCTAssertEqual(edit.draft, layout)
    }

    func testManyMixedMovesPreserveContentsAndOccupancy() {
        var layout = SlotLayout((0..<12).map(Optional.some))
        var seed: UInt64 = 157
        func pick(_ upper: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int(seed >> 32) % upper
        }
        for _ in 0..<250 {
            let anchors = layout.slots.indices.filter { layout[$0] != nil }
            let source = anchors[pick(anchors.count)]
            if pick(4) == 0 {
                layout.setBoard(columns: 4 + pick(5), minimumRows: pick(7))
            } else if pick(2) == 0 {
                layout.resize(at: source, to: TileSize(columns: 1 + pick(8), rows: 1 + pick(5)))
            } else {
                layout.move(from: source, to: pick(layout.rows(editing: true) * layout.columns))
            }
            XCTAssertEqual(layout.slots.compactMap { $0 }.sorted(), Array(0..<12))
            XCTAssertEqual(layout, SlotLayout(layout.slots, sizes: layout.sizes, columns: layout.columns, minimumRows: layout.minimumRows))
            var cells = Set<Int>()
            for index in layout.slots.indices where layout[index] != nil {
                let size = layout.size(at: index)
                XCTAssertLessThanOrEqual(index % layout.columns + size.columns, layout.columns)
                for row in 0..<size.rows {
                    for column in 0..<size.columns {
                        let cell = index + layout.columns * row + column
                        XCTAssertTrue(cells.insert(cell).inserted)
                        XCTAssertEqual(layout.owner(at: cell), index)
                    }
                }
            }
        }
    }
}
