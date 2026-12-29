import XCTest
import PeggyCore

final class ShortcutTests: XCTestCase {
    func testRetiredScrollShortcut() {
        let bindings = ShortcutBindings(saved: ["longShot": Shortcut(37), "screenshot": Shortcut(9)])
        XCTAssertEqual(bindings.values, ["screenshot": Shortcut(9)])
    }

    func testPresets() {
        XCTAssertEqual(ShortcutBindings.presets.mapValues(\.title),
                       ["board":"⌃⌥P", "screenshot":"⌃⌥S", "clipboard":"⌃⌥V", "translation":"⌃⌥T", "ocr":"⌃⌥O", "pickColor":"⌃⌥I", "shelf":"⌃⌥F", "awake":"⌃⌥K", "scratch":"⌃⌥N", "qr":"⌃⌥Q", "liveInk":"⌃⌥D"])
        XCTAssertEqual(Shortcut(38).title, "⌃⌥J")
        XCTAssertEqual(Shortcut(40).title, "⌃⌥K")
        XCTAssertFalse(Shortcut(53).valid)
        XCTAssertFalse(Shortcut(0, Shortcut.command).valid)
        XCTAssertFalse(Shortcut(0, 0).valid)
    }

    func testRejectedRebindKeepsOldKey() {
        var bindings = ShortcutBindings()
        XCTAssertEqual(bindings.assign(Shortcut(9), to: "board", system: []) { _ in XCTFail(); return true }, .duplicate("clipboard"))
        XCTAssertEqual(bindings.assign(Shortcut(8), to: "board", system: [Shortcut(8)]) { _ in XCTFail(); return true }, .system)
        XCTAssertEqual(bindings.assign(Shortcut(0), to: "board", system: []) { _ in false }, .unavailable)
        XCTAssertEqual(bindings.values, ShortcutBindings.presets)
    }

    func testClearAndRestore() throws {
        var bindings = ShortcutBindings()
        XCTAssertNil(bindings.assign(nil, to: "board", system: []) { _ in XCTFail(); return false })
        XCTAssertNil(bindings.assign(Shortcut(35), to: "/app", system: []) { _ in true })
        let saved = try JSONEncoder().encode(bindings.values)
        let restored = ShortcutBindings(saved: try JSONDecoder().decode([String: Shortcut].self, from: saved))
        XCTAssertNil(restored.values["board"])
        XCTAssertEqual(restored.values["/app"], Shortcut(35))
        XCTAssertTrue(ShortcutBindings(saved: [:]).values.isEmpty)
    }
}
