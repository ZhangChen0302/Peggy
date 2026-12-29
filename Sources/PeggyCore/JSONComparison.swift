import Foundation

/// A row represents a value at an unambiguous path. Missing differs from JSON null.
struct JSONComparison {
    var left: [String] = [], right: [String] = []
    var pairs: [(left: Int?, right: Int?, changed: Bool)] = []
    private var remaining = 4_000_000
    private let ignoreCase: Bool

    init(_ lhs: String, _ rhs: String, ignoreCase: Bool) throws {
        self.ignoreCase = ignoreCase
        func parse(_ text: String, original: Bool) throws -> Any {
            do { return try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed) }
            catch { throw TextDiff.Failure.invalidJSON(original: original) }
        }
        try visit(parse(lhs, original: true), parse(rhs, original: false), path: "$")
    }

    private func literal(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    private mutating func visit(_ a: Any?, _ b: Any?, path: String) throws {
        try Task.checkCancellation()
        guard path.utf8.count <= 8192, pairs.count < 10000 else { throw TextDiff.Failure.tooLarge }
        let old = a as? [String: Any], new = b as? [String: Any]
        let x = a as? [Any], y = b as? [Any]
        let keys = Set((old ?? [:]).keys).union((new ?? [:]).keys)
        let count = max(x?.count ?? 0, y?.count ?? 0)
        let objects = (old != nil || a == nil) && (new != nil || b == nil)
        let arrays = (x != nil || a == nil) && (y != nil || b == nil)
        // Keep empty containers and type changes visible, including their child values.
        if !(objects && !keys.isEmpty || arrays && count > 0) {
            func display(_ value: Any) throws -> String {
                if value is [String: Any] { return "{}" }
                if value is [Any] { return "[]" }
                return try literal(value)
            }
            let l = try a.map(display), r = try b.map(display)
            var changed = l != r
            if ignoreCase, let s = a as? String, let t = b as? String {
                changed = s.caseInsensitiveCompare(t) != .orderedSame
            }
            remaining -= 2 * path.utf8.count + (l?.utf8.count ?? 0) + (r?.utf8.count ?? 0)
            guard remaining >= 0 else { throw TextDiff.Failure.tooLarge }
            pairs.append((l == nil ? nil : left.count, r == nil ? nil : right.count, changed))
            if let l { left.append(path + " = " + l) }
            if let r { right.append(path + " = " + r) }
        }
        for key in keys.sorted() {
            let simple = key.range(of: #"^[A-Za-z_][A-Za-z_0-9]*$"#, options: .regularExpression) != nil
            let suffix = simple ? "." + key : "[" + (try literal(key)) + "]"
            try visit(old?[key], new?[key], path: path + suffix)
        }
        for i in 0..<count {
            try visit(i < (x?.count ?? 0) ? x?[i] : nil, i < (y?.count ?? 0) ? y?[i] : nil, path: path + "[\(i)]")
        }
    }
}
