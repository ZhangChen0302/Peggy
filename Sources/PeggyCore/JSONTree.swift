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
        fileprivate var end: Int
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

    public func query(_ path: String) throws -> [Int] {
        guard path.utf8.count <= 8192, path.first == "$" else { throw QueryError.syntax }
        var input = path.dropFirst(), ids = [0], work = 0
        while !input.isEmpty {
            try Task.checkCancellation()
            var dotted = false, recursive = false, key: String?, index: Int?
            if input.first == "." {
                input.removeFirst()
                if input.first == "." { input.removeFirst(); recursive = true }
                if input.first != "[" {
                    dotted = true
                    let token = input.prefix { $0 != "." && $0 != "[" && $0 != "]" && !$0.isWhitespace }
                    guard !token.isEmpty else { throw QueryError.syntax }
                    input.removeFirst(token.count)
                    if token != "*" { key = String(token) }
                } else if !recursive { throw QueryError.syntax }
            } else if input.first != "[" { throw QueryError.syntax }
            if !dotted, input.first == "[" {
                input.removeFirst()
                if let quote = input.first, quote == "\"" || quote == "'" {
                    input.removeFirst()
                    var encoded = "\""
                    while let c = input.first, c != quote {
                        input.removeFirst()
                        if c == "\\" {
                            guard let next = input.popFirst() else { throw QueryError.syntax }
                            if quote == "'" && next == "'" { encoded.append(next) }
                            else { encoded.append(c); encoded.append(next) }
                        } else {
                            if c == "\"" { encoded.append("\\") }
                            encoded.append(c)
                        }
                    }
                    guard input.popFirst() == quote,
                          let field = try? JSONDecoder().decode(String.self, from: Data((encoded + "\"").utf8)) else { throw QueryError.syntax }
                    key = field
                } else if input.first == "*" { input.removeFirst() }
                else {
                    let digits = input.prefix { $0.isNumber }
                    guard let n = Int(digits) else { throw QueryError.syntax }
                    index = n
                    input.removeFirst(digits.count)
                }
                guard input.popFirst() == "]" else { throw QueryError.syntax }
            }
            var next: [Int] = []
            func accept(_ id: Int) {
                if let key, nodes[id].key != key { return }
                if let index, nodes[id].index != index { return }
                next.append(id)
            }
            var scanned = 0
            for id in ids {
                let node = nodes[id]
                if recursive {
                    let start = max(id+1, scanned)
                    if start < node.end {
                        for child in start..<node.end { accept(child) }
                        scanned = node.end
                    }
                } else {
                    for child in node.children { accept(child) }
                }
                work += recursive ? node.end-id : node.children.count+1
                if work > 2_000_000 { throw QueryError.complexity }
            }
            ids = next.sorted()
        }
        return ids
    }
}
