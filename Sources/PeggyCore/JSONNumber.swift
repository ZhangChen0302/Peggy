import Foundation

/// Exact decimal comparison without rounding through Double or expanding exponents.
struct JSONNumber: Comparable {
    let literal: String
    private let sign: Int
    private let magnitude: Int
    private let digits: Substring

    init?(_ text: String) {
        guard text.range(of: #"^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[Ee][+-]?[0-9]+)?\z"#,
                         options: .regularExpression) != nil else { return nil }
        literal = text
        let parts = text.dropFirst(text.hasPrefix("-") ? 1 : 0).split { $0 == "e" || $0 == "E" }
        guard let power = parts.count == 2 ? Int(parts[1]) : 0 else { return nil }
        let mantissa = parts[0].split(separator: ".")
        let raw = mantissa.joined()
        var significant = raw.drop(while: { $0 == "0" })
        let offset = significant.count - (raw.count - mantissa[0].count)
        let (position, overflow) = power.addingReportingOverflow(offset)
        guard !overflow else { return nil }
        while significant.last == "0" { significant = significant.dropLast() }
        sign = significant.isEmpty ? 0 : (text.hasPrefix("-") ? -1 : 1)
        magnitude = sign == 0 ? 0 : position
        digits = significant
    }

    static func == (a: Self, b: Self) -> Bool {
        (a.sign, a.magnitude, a.digits) == (b.sign, b.magnitude, b.digits)
    }

    static func < (a: Self, b: Self) -> Bool {
        if a.sign != b.sign { return a.sign < b.sign }
        let x = (a.magnitude, a.digits), y = (b.magnitude, b.digits)
        return a.sign < 0 ? x > y : x < y
    }
}
