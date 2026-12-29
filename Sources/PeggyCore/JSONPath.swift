import Foundation

private typealias Failure = JSONTree.QueryError

private enum Access {
    case key(String), index(Int)

    func matches(_ node: JSONTree.Node, count: Int) -> Bool {
        switch self {
        case .key(let name): return node.key == name
        case .index(let n): return node.index == (n < 0 ? count+n : n)
        }
    }
}

private enum Scalar: Equatable {
    case string(String), number(Decimal), boolean(Bool), null, container, missing

    init(_ text: String) throws {
        switch text {
        case "true": self = .boolean(true)
        case "false": self = .boolean(false)
        case "null": self = .null
        default:
            if text.first == "\"" {
                guard let s = try? JSONDecoder().decode(String.self, from: Data(text.utf8)) else { throw Failure.syntax }
                self = .string(s)
            } else {
                guard let n = try? JSONDecoder().decode(Decimal.self, from: Data(text.utf8)) else { throw Failure.syntax }
                self = .number(n)
            }
        }
    }

    func compare(_ op: String, _ rhs: Scalar) -> Bool {
        guard self != .missing, rhs != .missing else { return false }
        if op == "==" { return self == rhs }
        if op == "!=" { return self != rhs }
        let less: Bool
        switch (self, rhs) {
        case let (.number(a), .number(b)): less = a < b
        case let (.string(a), .string(b)): less = a < b
        default: return false
        }
        switch op {
        case "<": return less
        case "<=": return less || self == rhs
        case ">=": return !less
        default: return !less && self != rhs
        }
    }
}

private indirect enum Predicate {
    case or(Predicate, Predicate), and(Predicate, Predicate), not(Predicate)
    case test([Access], String?, Scalar)

    func matches(_ tree: JSONTree, _ id: Int, _ budget: inout Int) throws -> Bool {
        budget -= 1
        guard budget >= 0 else { throw Failure.complexity }
        switch self {
        case let .or(a,b): return try a.matches(tree,id,&budget) || b.matches(tree,id,&budget)
        case let .and(a,b): return try a.matches(tree,id,&budget) && b.matches(tree,id,&budget)
        case .not(let child): return try !child.matches(tree,id,&budget)
        case let .test(path, op, value):
            var current = id
            for access in path {
                let children = tree.nodes[current].children
                budget -= children.count
                guard budget >= 0 else { throw Failure.complexity }
                guard let child = children.first(where: { access.matches(tree.nodes[$0], count: children.count) }) else { return false }
                current = child
            }
            guard let op else { return true } // Existence also matches false and null.
            let actual = try tree.nodes[current].container == nil ? Scalar(tree.value(current)) : .container
            return actual.compare(op, value)
        }
    }
}

private enum Selector {
    case access(Access), wildcard, filter(Predicate), slice(Int?, Int?, Int)
}

private struct Parser {
    var rest: Substring
    var terms = 0

    mutating func eat(_ token: String) -> Bool {
        guard rest.hasPrefix(token) else { return false }
        rest.removeFirst(token.count)
        return true
    }
    mutating func space() { rest = rest.drop(while: \.isWhitespace) }

    mutating func quoted() throws -> String {
        guard let q = rest.popFirst(), q == "'" || q == "\"" else { throw Failure.syntax }
        var data = "\""
        while let c = rest.popFirst() {
            if c == q {
                guard case .string(let value) = try Scalar(data + "\"") else { throw Failure.syntax }
                return value
            }
            if c == "\\" {
                guard let next = rest.popFirst() else { throw Failure.syntax }
                if q == "'" && next == "'" { data.append(next) }
                else { data.append(c); data.append(next) }
            } else {
                if c == "\"" { data.append("\\") }
                data.append(c)
            }
        }
        throw Failure.syntax
    }

    mutating func name() throws -> String {
        let token = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        guard !token.isEmpty else { throw Failure.syntax }
        rest.removeFirst(token.count)
        return String(token)
    }

    mutating func integer() throws -> Int? {
        space()
        let negative = eat("-")
        let digits = rest.prefix { $0.isNumber }
        if digits.isEmpty && !negative { return nil }
        guard let n = Int(digits), n <= 9_007_199_254_740_991 else { throw Failure.syntax }
        rest.removeFirst(digits.count)
        space()
        return negative ? -n : n
    }

    mutating func atom(_ depth: Int) throws -> Predicate {
        terms += 1
        guard depth < 48, terms <= 128 else { throw Failure.complexity }
        space()
        if eat("!") { return .not(try atom(depth+1)) }
        if eat("(") {
            let p = try expression(depth+1)
            guard eat(")") else { throw Failure.syntax }
            return p
        }
        guard eat("@") else { throw Failure.syntax }
        var path: [Access] = []
        while true {
            if eat(".") { path.append(.key(try name())) }
            else if eat("[") {
                space()
                if let n = try integer() { path.append(.index(n)) }
                else { path.append(.key(try quoted())) }
                space()
                guard eat("]") else { throw Failure.syntax }
            } else { break }
        }
        space()
        for op in ["==","!=","<=",">=","<",">"] where eat(op) {
            space()
            let value: Scalar
            if rest.first == "'" || rest.first == "\"" { value = .string(try quoted()) }
            else {
                let token = rest.prefix { !$0.isWhitespace && !")&|]".contains($0) }
                rest.removeFirst(token.count)
                value = try Scalar(String(token))
            }
            return .test(path, op, value)
        }
        return .test(path, nil, .missing)
    }

    mutating func conjunction(_ depth: Int) throws -> Predicate {
        var p = try atom(depth)
        space()
        while eat("&&") { p = .and(p, try atom(depth)); space() }
        return p
    }

    mutating func expression(_ depth: Int) throws -> Predicate {
        var p = try conjunction(depth)
        while eat("||") { p = .or(p, try conjunction(depth)) }
        return p
    }

    mutating func selector(recursive: Bool) throws -> Selector {
        if rest.first != "[" || !recursive {
            if recursive || eat(".") {
                return try eat("*") ? .wildcard : .access(.key(name()))
            }
        }
        guard eat("[") else { throw Failure.syntax }
        space()
        let selector: Selector
        if eat("?") { selector = .filter(try expression(0)) }
        else if eat("*") { selector = .wildcard }
        else if rest.first == "'" || rest.first == "\"" { selector = .access(.key(try quoted())) }
        else {
            let start = try integer()
            if eat(":") {
                let end = try integer()
                let step = try eat(":") ? integer() ?? 1 : 1
                guard step != 0 else { throw Failure.syntax }
                selector = .slice(start, end, step)
            } else if let start { selector = .access(.index(start)) }
            else { throw Failure.syntax }
        }
        space()
        guard eat("]") else { throw Failure.syntax }
        return selector
    }
}

extension JSONTree {
    public func query(_ path: String) throws -> [Int] {
        guard path.utf8.count <= 8192, path.first == "$" else { throw Failure.syntax }
        var parser = Parser(rest: path.dropFirst()), ids = [0], budget = 2_000_000
        while !parser.rest.isEmpty {
            let recursive = parser.eat("..")
            let selector = try parser.selector(recursive: recursive)
            var next: [Int] = [], seen = Set<Int>()
            for root in ids {
                try Task.checkCancellation()
                let end = recursive ? nodes[root].end : root+1
                for parent in root..<end {
                    if recursive && !seen.insert(parent).inserted { break }
                    let children = nodes[parent].children, count = children.count
                    budget -= count+1
                    guard budget >= 0 else { throw Failure.complexity }
                    switch selector {
                    case .wildcard: next += children
                    case .access(let access):
                        for id in children where access.matches(nodes[id], count: count) { next.append(id) }
                    case .filter(let condition):
                        for id in children where try condition.matches(self, id, &budget) { next.append(id) }
                    case let .slice(start, stop, step):
                        guard nodes[parent].container == "[" else { continue }
                        let low = step > 0 ? 0 : -1, high = step > 0 ? count : count-1
                        func bound(_ value: Int?, _ fallback: Int) -> Int {
                            guard let value else { return fallback }
                            return min(high, max(low, value < 0 ? count+value : value))
                        }
                        let first = bound(start, step > 0 ? low : high)
                        let last = bound(stop, step > 0 ? high : low)
                        for i in stride(from: first, to: last, by: step) { next.append(children[i]) }
                    }
                }
            }
            if recursive, case .access = selector { next.sort() }
            if recursive, case .wildcard = selector { next.sort() }
            ids = next
        }
        return ids
    }
}
