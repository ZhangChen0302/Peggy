import Foundation

/// A row represents a value at an unambiguous path. Missing differs from JSON null.
struct JSONComparison {
    private struct Located {
        let raw: Any
        let close: Int?
        let field: Int
        let value: NSRange
        func highlight(addedOrRemoved: Bool) -> NSRange {
            addedOrRemoved ? NSRange(location: field, length: NSMaxRange(value) - field) : value
        }
    }
    var containers: [(left: Int, right: Int)] = []
    var anchors: [(left: Int, right: Int)] = []
    var changes: [TextDiff.JSONChange] = []
    var left: [String] = [], right: [String] = []
    var pairs: [(left: Int?, right: Int?, changed: Bool)] = []
    private var remaining = 4_000_000
    private let ignoreCase: Bool

    init(_ lhs: String, _ rhs: String, ignoreCase: Bool) throws {
        self.ignoreCase = ignoreCase
        func parse(_ text: String, original: Bool) throws -> Located {
            let tree: JSONTree
            do { tree = try JSONTree(text) }
            catch JSONToolError.tooLarge { throw TextDiff.Failure.tooLarge }
            catch is CancellationError { throw CancellationError() }
            catch { throw TextDiff.Failure.invalidJSON(original: original) }

            let spans = try tree.sourceSpans(in: text)
            func decode(_ id: Int) throws -> Located {
                Located(raw: try rawValue(id), close: spans[id].close, field: spans[id].field, value: spans[id].value)
            }
            func rawValue(_ id: Int) throws -> Any {
                let node = tree.nodes[id]
                switch node.container {
                case "{":
                    var fields = [String: Located]()
                    for child in node.children {
                        guard let key = tree.nodes[child].key, fields[key] == nil else {
                            throw TextDiff.Failure.duplicateKey(original: original)
                        }
                        fields[key] = try decode(child)
                    }
                    return fields
                case "[": return try node.children.map(decode)
                default:
                    let token = tree.value(id)
                    switch token {
                    case "true": return true
                    case "false": return false
                    case "null": return NSNull()
                    default:
                        if token.first == "\"" { return try JSONDecoder().decode(String.self, from: Data(token.utf8)) }
                        guard let number = JSONNumber(token) else { throw TextDiff.Failure.invalidJSON(original: original) }
                        return number
                    }
                }
            }
            return try decode(0)
        }
        try visit(parse(lhs, original: true), parse(rhs, original: false), path: "$")
    }

    private func literal(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    private mutating func visit(_ lhs: Located?, _ rhs: Located?, path: String) throws {
        if let lhs, let rhs {
            anchors.append((lhs.field, rhs.field))
            if let l = lhs.close, let r = rhs.close {
                containers.append((lhs.value.location, rhs.value.location))
                anchors.append((l, r))
            }
        }
        let a = lhs?.raw, b = rhs?.raw
        try Task.checkCancellation()
        guard path.utf8.count <= 8192, pairs.count < 10000 else { throw TextDiff.Failure.tooLarge }
        let old = a as? [String: Located], new = b as? [String: Located]
        let x = a as? [Located], y = b as? [Located]
        let keys = Set((old ?? [:]).keys).union((new ?? [:]).keys)
        let count = max(x?.count ?? 0, y?.count ?? 0)
        let objects = (old != nil || a == nil) && (new != nil || b == nil)
        let arrays = (x != nil || a == nil) && (y != nil || b == nil)
        // Keep empty containers and type changes visible, including their child values.
        if !(objects && !keys.isEmpty || arrays && count > 0) {
            func display(_ value: Any) throws -> String {
                if value is [String: Located] { return "{}" }
                if value is [Located] { return "[]" }
                if let number = value as? JSONNumber { return number.literal }
                return try literal(value)
            }
            let l = try a.map(display), r = try b.map(display)
            var changed = l != r
            if let x = a as? JSONNumber, let y = b as? JSONNumber { changed = x != y }
            if ignoreCase, let s = a as? String, let t = b as? String {
                changed = s.caseInsensitiveCompare(t) != .orderedSame
            }
            remaining -= 2 * path.utf8.count + (l?.utf8.count ?? 0) + (r?.utf8.count ?? 0)
            guard remaining >= 0 else { throw TextDiff.Failure.tooLarge }
            if changed {
                changes.append(.init(path: path, left: lhs?.highlight(addedOrRemoved: rhs == nil),
                                     right: rhs?.highlight(addedOrRemoved: lhs == nil)))
            }
            pairs.append((l == nil ? nil : left.count, r == nil ? nil : right.count, changed))
            if let l { left.append(path + " = " + l) }
            if let r { right.append(path + " = " + r) }
        }
        for key in keys.sorted() {
            let simple = key.range(of: #"^[A-Za-z_][A-Za-z_0-9]*\z"#, options: .regularExpression) != nil
            let suffix = simple ? "." + key : "[" + (try literal(key)) + "]"
            try visit(old?[key], new?[key], path: path + suffix)
        }
        for i in 0..<count {
            try visit(i < (x?.count ?? 0) ? x?[i] : nil, i < (y?.count ?? 0) ? y?[i] : nil, path: path + "[\(i)]")
        }
    }
}
