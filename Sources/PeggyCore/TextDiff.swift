import Foundation

public struct TextDiff: Sendable {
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
    public enum Failure: Error { case tooLarge }

    public init(_ lhs: String, _ rhs: String, trim: Bool = false) throws {
        guard lhs.utf8.count + rhs.utf8.count <= 2_000_000 else { throw Failure.tooLarge }
        func lines(_ text: String) -> [String] {
            text.isEmpty ? [] : text.split(maxSplits: 10000, omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        }
        original = lines(lhs)
        revised = lines(rhs)
        guard max(original.count, revised.count) <= 10000 else { throw Failure.tooLarge }
        func normalized(_ lines: [String]) -> [String] {
            trim ? lines.map { $0.trimmingCharacters(in: .whitespaces) } : lines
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
        var budget = 2_000_000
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
                var removed = Set<Int>(), inserted = Set<Int>()
                if let left, let right {
                    modified += 1
                    let old = original[left], new = revised[right]
                    let length = old.utf8.count + new.utf8.count
                    if length <= 1200 && length*length <= budget {
                        budget -= length*length
                        for change in Array(new).difference(from: Array(old)) {
                            switch change {
                            case .remove(let offset, _, _): removed.insert(offset)
                            case .insert(let offset, _, _): inserted.insert(offset)
                            }
                        }
                    }
                } else if left == nil { added += 1 } else { deleted += 1 }
                rows.append(Row(id: rows.count, left: left, right: right, changed: true, removed: removed, inserted: inserted))
            }
        }
        for offset in 0..<(a.count-endA) { rows.append(equal(endA+offset,endB+offset)) }
    }
}
