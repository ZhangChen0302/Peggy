import Foundation

public enum JSONToolError: Error {
    case invalid(Int?), trailingComma, notEscaped, tooLarge
}

public enum JSONOperation: String, CaseIterable, Sendable {
    case format = "格式化", compact = "压缩", escape = "转义", unescape = "反转义"

    public func apply(_ input: String, indent: Int = 2, quotes: Bool = true) throws -> String {
        guard input.utf8.count <= 2_000_000 else { throw JSONToolError.tooLarge }
        switch self {
        case .format, .compact:
            let source = input.hasPrefix("\u{feff}") ? String(input.dropFirst()) : input
            return try ScratchText.format(source, pretty: self == .format, indent: indent == 4 ? 4 : 2, fragments: true)
        case .escape:
            let data = try JSONSerialization.data(withJSONObject: input, options: [.fragmentsAllowed, .withoutEscapingSlashes])
            let encoded = String(decoding: data, as: UTF8.self)
            return quotes ? encoded : String(encoded.dropFirst().dropLast())
        case .unescape:
            func decode(_ s: String) -> String? { try? JSONDecoder().decode(String.self, from: Data(s.utf8)) }
            if let text = decode(input) ?? decode("\"" + input + "\"") { return text }
            throw JSONToolError.notEscaped
        }
    }
}
