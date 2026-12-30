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
