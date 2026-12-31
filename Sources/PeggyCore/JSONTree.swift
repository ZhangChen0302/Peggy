import Foundation

/// Index validated tokens instead of re-encoding values through NSNumber or Dictionary.
public struct JSONTree: Sendable {
    public struct Node: Identifiable, Sendable {
        public let id: Int
        public let key: String?
        public let index: Int?
        public let path: String
        public let depth: Int
        public let container: Character?
        public fileprivate(set) var children: [Int] = []
        fileprivate var keyStart: Int?
        fileprivate var range: Range<Int>
        var end: Int
    }
    public enum QueryError: Error { case syntax, complexity }
    public private(set) var nodes: [Node] = []
    private let bytes: [UInt8]
    private var cursor = 0
    private var budget = 5_000_000

    public init(_ input: String) throws {
        bytes = Array(try JSONOperation.compact.apply(input).utf8)
        try read(key: nil, index: nil, path: "$", depth: 0)
        guard cursor == bytes.count else { throw JSONToolError.invalid(cursor) }
    }

    private mutating func stringEnd() throws {
        guard cursor < bytes.count, bytes[cursor] == 34 else { throw JSONToolError.invalid(cursor) }
        cursor += 1
        while cursor < bytes.count {
            let c = bytes[cursor]
            cursor += 1
            if c == 34 { return }
            if c == 92 { cursor += 1 }
        }
        throw JSONToolError.invalid(cursor)
    }

    private mutating func read(key: String?, index: Int?, path: String, depth: Int) throws {
        try Task.checkCancellation()
        budget -= path.utf8.count
        guard nodes.count < 50000, depth <= 200, budget >= 0 else { throw JSONToolError.tooLarge }
        guard cursor < bytes.count else { throw JSONToolError.invalid(cursor) }
        let start = cursor, id = nodes.count, first = bytes[cursor]
        let container: Character? = first == 123 ? "{" : first == 91 ? "[" : nil
        nodes.append(Node(id: id, key: key, index: index, path: path, depth: depth, container: container, range: start..<start, end: id+1))
        if container != nil {
            cursor += 1
            let close: UInt8 = first == 123 ? 125 : 93
            while cursor < bytes.count && bytes[cursor] != close {
                var name: String?, offset: Int?
                let keyStart = cursor
                let suffix: String
                if first == 123 {
                    let from = cursor
                    try stringEnd()
                    let literal = Data(bytes[from..<cursor])
                    let field = try JSONDecoder().decode(String.self, from: literal)
                    name = field
                    suffix = field.range(of: #"^[a-zA-Z_][a-zA-Z_0-9]*\z"#, options: .regularExpression) == nil
                        ? "[" + String(decoding: literal, as: UTF8.self) + "]" : "." + field
                    cursor += 1
                } else {
                    let n = nodes[id].children.count
                    offset = n
                    suffix = "[\(n)]"
                }
                let child = nodes.count
                nodes[id].children.append(child)
                try read(key: name, index: offset, path: path + suffix, depth: depth+1)
                if name != nil { nodes[child].keyStart = keyStart }
                if cursor < bytes.count && bytes[cursor] == 44 { cursor += 1 }
            }
            guard cursor < bytes.count else { throw JSONToolError.invalid(cursor) }
            cursor += 1
        } else if first == 34 {
            try stringEnd()
        } else {
            while cursor < bytes.count && ![44,93,125].contains(bytes[cursor]) { cursor += 1 }
        }
        nodes[id].range = start..<cursor
        nodes[id].end = nodes.count
    }

    public func value(_ id: Int) -> String { String(decoding: bytes[nodes[id].range], as: UTF8.self) }

    /// Node starts are in compact UTF-8 order. Walk the source once to
    /// translate them to TextKit UTF-16 offsets, including original whitespace.
    func sourceSpans(in source: String) throws -> [(field: Int, value: NSRange, close: Int?)] {
        let raw = Array(source.utf8)
        var cursor = source.hasPrefix("\u{feff}") ? 3 : 0
        var offset = cursor == 0 ? 0 : 1
        var compact = 0
        func advance(to target: Int) throws -> Int {
            while cursor < raw.count {
                let byte = raw[cursor]
                if byte == bytes[compact] {
                    if compact == target { return offset }
                    compact += 1
                } else if ![9, 10, 13, 32].contains(byte) { throw EditError.stale }
                if byte < 128 || byte >= 192 { offset += byte >= 240 ? 2 : 1 }
                cursor += 1
            }
            throw EditError.stale
        }
        var spans: [(field: Int, value: NSRange, close: Int?)] = []
        func collect(_ id: Int) throws {
            try Task.checkCancellation()
            let node = nodes[id]
            let field = try advance(to: node.keyStart ?? node.range.lowerBound)
            let start = try advance(to: node.range.lowerBound)
            let length = node.container == nil ? value(id).utf16.count : 1
            spans.append((field, NSRange(location: start, length: length), nil))
            for child in node.children { try collect(child) }
            if node.container != nil { spans[id].close = try advance(to: node.range.upperBound - 1) }
        }
        try collect(0)
        return spans
    }

    /// Use the original object's key order at every matching path. Preserve
    /// each side's literal spelling, array order and unmatched fields.
    public static func formatPair(_ left: String, _ right: String) throws -> (String, String) {
        func parse(_ text: String, original: Bool) throws -> JSONTree? {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            do {
                let tree = try JSONTree(text)
                for node in tree.nodes where node.container == "{" {
                    var keys = Set<String>()
                    for child in node.children {
                        if let key = tree.nodes[child].key, !keys.insert(key).inserted {
                            throw TextDiff.Failure.duplicateKey(original: original)
                        }
                    }
                }
                return tree
            } catch let error as TextDiff.Failure { throw error }
            catch JSONToolError.tooLarge { throw TextDiff.Failure.tooLarge }
            catch is CancellationError { throw CancellationError() }
            catch { throw TextDiff.Failure.invalidJSON(original: original) }
        }
        let a = try parse(left, original: true)
        let b = try parse(right, original: false)
        var reordered = ""
        func write(_ tree: JSONTree, _ id: Int, matching ref: Int?) throws {
            try Task.checkCancellation()
            let node = tree.nodes[id]
            guard let a, let ref, let kind = node.container, kind == a.nodes[ref].container else {
                reordered += tree.value(id)
                return
            }
            reordered.append(kind)
            var first = true
            func append(_ child: Int, _ match: Int?) throws {
                if !first { reordered.append(",") }
                first = false
                let item = tree.nodes[child]
                if let key = item.keyStart {
                    reordered += String(decoding: tree.bytes[key..<item.range.lowerBound], as: UTF8.self)
                }
                try write(tree, child, matching: match)
            }
            let baseline = a.nodes[ref].children
            if kind == "{" {
                var byKey = [String: Int]()
                for child in node.children {
                    if let key = tree.nodes[child].key { byKey[key] = child }
                }
                for original in baseline {
                    if let key = a.nodes[original].key, let child = byKey.removeValue(forKey: key) {
                        try append(child, original)
                    }
                }
                for child in node.children {
                    if let key = tree.nodes[child].key, byKey[key] != nil { try append(child, nil) }
                }
            } else {
                for (index, child) in node.children.enumerated() {
                    try append(child, baseline.indices.contains(index) ? baseline[index] : nil)
                }
            }
            reordered.append(kind == "{" ? "}" : "]")
        }
        if let b { try write(b, 0, matching: 0) }
        let lhs = a == nil ? left : try JSONOperation.format.apply(left)
        let rhs = b == nil ? right : try JSONOperation.format.apply(reordered)
        guard lhs.utf8.count + rhs.utf8.count <= 2_000_000 else { throw TextDiff.Failure.tooLarge }
        return (lhs, rhs)
    }

    public func visible(collapsed: Set<Int>) -> [Int] {
        var result: [Int] = [], i = 0
        while i < nodes.count {
            result.append(i)
            i = collapsed.contains(i) ? nodes[i].end : i+1
        }
        return result
    }

    public func fields(_ text: String) -> [Int] {
        nodes.compactMap { $0.key?.localizedCaseInsensitiveContains(text) == true ? $0.id : nil }
    }

    /// Each ancestor and the slot on the path to the target, nearest first.
    public func ancestors(of id: Int) -> [(parent: Int, slot: Int)] {
        var child = id
        var result: [(Int, Int)] = []
        for node in nodes[..<id].reversed() where node.end > id {
            if let slot = node.children.firstIndex(of: child) { result.append((node.id, slot)) }
            child = node.id
        }
        return result
    }

    public func reveals(_ id: Int, through folded: Set<Int>) -> Set<Int> {
        folded.filter { $0 >= id || nodes[$0].end <= id }
    }

    public func mapMatches(_ text: String) throws -> [Int] {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        if q.first == "$" { return try query(q) }
        let decoder = JSONDecoder()
        return try nodes.compactMap { node in
            try Task.checkCancellation()
            if node.key?.localizedCaseInsensitiveContains(q) == true { return node.id }
            guard node.container == nil else { return nil }
            let raw = value(node.id)
            let display = raw.first == "\"" ? (try? decoder.decode(String.self, from: Data(raw.utf8))) ?? raw : raw
            return display.localizedCaseInsensitiveContains(q) ? node.id : nil
        }
    }
}

extension JSONTree {
    public enum EditError: Error { case duplicateKey, invalidScalar, stale }
    public struct Edit: Identifiable {
        public enum Kind: String, CaseIterable { case string = "字符串", number = "数字", bool = "布尔", null = "空值" }
        public let id: Int
        public var key: String?
        public var kind: Kind?
        public var text: String
    }

    public func edit(_ id: Int) -> Edit {
        let node = nodes[id]
        var draft = Edit(id: id, key: node.key, text: "")
        guard node.container == nil else { return draft }
        draft.text = value(id)
        switch draft.text {
        case "true", "false": draft.kind = .bool
        case "null": draft.kind = .null
        default:
            if draft.text.first == "\"" {
                draft.kind = .string
                draft.text = (try? JSONDecoder().decode(String.self, from: Data(draft.text.utf8))) ?? draft.text
            } else { draft.kind = .number }
        }
        return draft
    }

    public func applying(_ draft: Edit, to source: String) throws -> String {
        guard nodes.indices.contains(draft.id) else { throw EditError.stale }
        let node = nodes[draft.id]
        let original = edit(draft.id)
        func quote(_ string: String) throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .withoutEscapingSlashes
            return String(decoding: try encoder.encode(string), as: UTF8.self)
        }
        var patches: [(Range<Int>, String)] = []
        if let key = draft.key, key != node.key, let start = node.keyStart {
            guard let parent = nodes[..<node.id].last(where: { $0.end > node.id }) else { throw EditError.stale }
            if parent.children.contains(where: { nodes[$0].key == key }) { throw EditError.duplicateKey }
            patches.append((start..<(node.range.lowerBound-1), try quote(key)))
        }
        if node.container == nil, draft.kind != original.kind || draft.text != original.text {
            let literal: String
            switch draft.kind {
            case .string: literal = try quote(draft.text)
            case .number:
                literal = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard literal.range(of: #"\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\z"#, options: .regularExpression) != nil else { throw EditError.invalidScalar }
            case .bool where draft.text == "true" || draft.text == "false": literal = draft.text
            case .null: literal = "null"
            default: throw EditError.invalidScalar
            }
            patches.append((node.range, literal))
        }
        guard !patches.isEmpty else { return source }
        // Map compact token offsets to the original UTF-8, preserving all untouched formatting.
        var raw = Array(source.utf8)
        var cursor = 0, start = 0, index = 0
        var edits: [(Range<Int>, String)] = []
        for i in bytes.indices {
            while cursor < raw.count && raw[cursor] != bytes[i] && [9,10,13,32].contains(raw[cursor]) { cursor += 1 }
            guard cursor < raw.count, raw[cursor] == bytes[i] else { throw EditError.stale }
            let patch = patches[index]
            if patch.0.lowerBound == i { start = cursor }
            cursor += 1
            if i+1 == patch.0.upperBound {
                edits.append((start..<cursor, patch.1))
                index += 1
                if index == patches.count { break }
            }
        }
        for (range, replacement) in edits.reversed() { raw.replaceSubrange(range, with: replacement.utf8) }
        return String(decoding: raw, as: UTF8.self)
    }
}
