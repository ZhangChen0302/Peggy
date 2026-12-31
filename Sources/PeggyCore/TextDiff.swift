import Foundation

public struct TextDiff: Sendable {
    public struct JSONChange: Sendable {
        public let path: String
        public let left, right: NSRange?
    }
    public private(set) var jsonContainers: [(left: Int, right: Int)] = []
    public private(set) var jsonAnchors: [(left: Int, right: Int)] = []
    public private(set) var jsonChanges: [JSONChange] = []

    public struct Row: Identifiable, Sendable {
        public let id: Int
        public let left, right: Int?
        public let changed: Bool
        public let removed, inserted: Set<Int>
    }
    public let original, revised: [String]
    public private(set) var rows: [Row] = []
    public private(set) var groups: [Int] = []
    public private(set) var added = 0, deleted = 0, modified = 0
    public enum Failure: Error { case tooLarge, invalidJSON(original: Bool), duplicateKey(original: Bool) }

    public var differences: [Row] { rows.filter(\.changed) }

    public init(_ lhs: String, _ rhs: String, trim: Bool = false, ignoreCase: Bool = false, json: Bool = false) throws {
        guard lhs.utf8.count + rhs.utf8.count <= 2_000_000 else { throw Failure.tooLarge }
        var budget = 2_000_000
        if json {
            let comparison = try JSONComparison(lhs, rhs, ignoreCase: ignoreCase)
            jsonContainers = comparison.containers
            jsonAnchors = comparison.anchors.sorted { $0.left < $1.left }
            jsonChanges = comparison.changes
            original = comparison.left
            revised = comparison.right
            for pair in comparison.pairs {
                if pair.changed {
                    groups.append(rows.count)
                    appendChange(pair.left, pair.right, trim: false, ignoreCase: ignoreCase, budget: &budget)
                } else {
                    rows.append(Row(id: rows.count, left: pair.left, right: pair.right, changed: false, removed: [], inserted: []))
                }
            }
            return
        }
        func lines(_ text: String) -> [String] {
            text.isEmpty ? [] : text.split(maxSplits: 10000, omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        }
        original = lines(lhs)
        revised = lines(rhs)
        guard max(original.count, revised.count) <= 10000 else { throw Failure.tooLarge }
        func normalized(_ lines: [String]) -> [String] {
            lines.map {
                let value = trim ? $0.trimmingCharacters(in: .whitespaces) : $0
                return ignoreCase ? value.folding(options: .caseInsensitive, locale: nil) : value
            }
        }
        let a = normalized(original), b = normalized(revised)
        var start = 0, endA = a.count, endB = b.count
        while start < min(endA, endB), a[start] == b[start] { start += 1 }
        while start < min(endA, endB), a[endA-1] == b[endB-1] { endA -= 1; endB -= 1 }
        // Bound the alignment table, including when both documents are completely different.
        let width = endB - start + 1
        guard (endA - start) * (width - 1) <= 4_000_000 else { throw Failure.tooLarge }
        var table = [UInt16](repeating: 0, count: (endA - start + 1) * width)
        var keys: [String: Int] = [:]
        func key(_ text: String) -> Int {
            if let id = keys[text] { return id }
            let id = keys.count
            keys[text] = id
            return id
        }
        let x = a.map(key), y = b.map(key)
        for i in (start..<endA).reversed() {
            try Task.checkCancellation()
            for j in (start..<endB).reversed() {
                let k = (i-start)*width + j-start
                table[k] = x[i] == y[j] ? 1 + table[k+width+1] : max(table[k+width], table[k+1])
            }
        }
        func equal(_ i: Int, _ j: Int) -> Row {
            Row(id: rows.count, left: i, right: j, changed: false, removed: [], inserted: [])
        }
        for i in 0..<start { rows.append(equal(i,i)) }
        var i = start, j = start
        while i < endA || j < endB {
            try Task.checkCancellation()
            if i < endA, j < endB, x[i] == y[j] {
                rows.append(equal(i,j))
                i += 1; j += 1
                continue
            }
            groups.append(rows.count)
            let l = i, r = j
            while i < endA || j < endB {
                if i < endA, j < endB, x[i] == y[j] { break }
                let k = (i-start)*width + j-start
                if j == endB || (i < endA && table[k+width] >= table[k+1]) { i += 1 }
                else { j += 1 }
            }
            for n in 0..<max(i-l,j-r) {
                let left = l+n < i ? l+n : nil, right = r+n < j ? r+n : nil
                appendChange(left, right, trim: trim, ignoreCase: ignoreCase, budget: &budget)
            }
        }
        for offset in 0..<(a.count-endA) { rows.append(equal(endA+offset,endB+offset)) }
    }

    private mutating func appendChange(_ left: Int?, _ right: Int?, trim: Bool, ignoreCase: Bool, budget: inout Int) {
        var removed = Set<Int>(), inserted = Set<Int>()
        if let left, let right {
            modified += 1
            let old = original[left], new = revised[right]
            let length = old.utf8.count + new.utf8.count
            if length <= 1200 && length*length <= budget {
                budget -= length*length
                // Keep offsets into the original graphemes even when folding expands a character.
                func tokens(_ s: String) -> [(Int, Character)] {
                    var chars = Array(s.enumerated())[...]
                    if trim {
                        while chars.first?.element.isWhitespace == true { chars.removeFirst() }
                        while chars.last?.element.isWhitespace == true { chars.removeLast() }
                    }
                    return chars.flatMap { index, char in
                        let value = ignoreCase ? String(char).folding(options: .caseInsensitive, locale: nil) : String(char)
                        return value.map { (index, $0) }
                    }
                }
                let a = tokens(old), b = tokens(new)
                for change in b.difference(from: a, by: { $0.1 == $1.1 }) {
                    switch change {
                    case .remove(let i, _, _): removed.insert(a[i].0)
                    case .insert(let j, _, _): inserted.insert(b[j].0)
                    }
                }
            }
        } else if left == nil { added += 1 } else { deleted += 1 }
        rows.append(Row(id: rows.count, left: left, right: right, changed: true, removed: removed, inserted: inserted))
    }
}
