import Foundation

/// Physical macOS key positions, with Carbon modifier bits.
public struct Shortcut: Codable, Hashable {
    public let code: UInt32
    public let modifiers: UInt32
    public static let command: UInt32 = 1 << 8
    public static let shift: UInt32 = 1 << 9
    public static let option: UInt32 = 1 << 11
    public static let control: UInt32 = 1 << 12
    public static let mask = command | shift | option | control
    private static let keys = Array("ASDFHGZXCV BQWERYT123465=97-80]OU[IP LJ'K;\\,/NM. \u{60}")

    public init(_ code: UInt32, _ modifiers: UInt32 = control | option) {
        self.code = code
        self.modifiers = modifiers
    }

    private var key: String? {
        if code == 49 { return "空格" }
        guard code < Self.keys.count, Self.keys[Int(code)] != " " else { return nil }
        return String(Self.keys[Int(code)])
    }

    public var valid: Bool {
        key != nil && modifiers & Self.mask == modifiers && modifiers.nonzeroBitCount >= 2
    }

    public var title: String {
        (modifiers & Self.control != 0 ? "⌃" : "") +
        (modifiers & Self.option != 0 ? "⌥" : "") +
        (modifiers & Self.shift != 0 ? "⇧" : "") +
        (modifiers & Self.command != 0 ? "⌘" : "") + (key ?? "?")
    }
}

public struct ShortcutBindings {
    public static let presets = ["board": Shortcut(35), "screenshot": Shortcut(1),
                                 "clipboard": Shortcut(9), "translation": Shortcut(17), "ocr": Shortcut(31), "pickColor": Shortcut(34), "shelf": Shortcut(3), "awake": Shortcut(40), "scratch": Shortcut(45), "qr": Shortcut(12), "liveInk": Shortcut(2)]
    public private(set) var values: [String: Shortcut]
    public init(saved: [String: Shortcut]? = nil) {
        values = saved ?? Self.presets
        values.removeValue(forKey: "longShot")
    }

    public enum Conflict: Equatable {
        case invalid, duplicate(String), system, unavailable
    }

    /// The caller reserves the new key before releasing its previous registration.
    public mutating func assign(_ key: Shortcut?, to action: String, system: Set<Shortcut>,
                                reserve: (Shortcut) -> Bool) -> Conflict? {
        if let key {
            guard key.valid else { return .invalid }
            if let other = values.first(where: { $0.key != action && $0.value == key }) {
                return .duplicate(other.key)
            }
            guard !system.contains(key) else { return .system }
            guard reserve(key) else { return .unavailable }
        }
        values[action] = key
        return nil
    }
}
