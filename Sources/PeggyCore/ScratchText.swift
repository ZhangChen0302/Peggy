import Foundation

public enum ScratchText {
    // Keep keys, escapes, duplicate fields and number literals exactly as written.
    public static func json(_ input: String, pretty: Bool) -> String? {
        guard (try? JSONSerialization.jsonObject(with: Data(input.utf8))) != nil else { return nil }
        var output = "", quoted = false, escaped = false, level = 0
        var last: Unicode.Scalar?
        func line() {
            if pretty { output += "\n" + String(repeating: "  ", count: level) }
        }
        for ch in input.unicodeScalars {
            if quoted {
                output.unicodeScalars.append(ch)
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { quoted = false }
                last = ch
                continue
            }
            if ch.properties.isWhitespace { continue }
            let closes = ch == "}" || ch == "]"
            let opens = last == "{" || last == "["
            if closes { level = max(0, level - 1) }
            if closes ? !opens : opens || last == "," { line() }
            output.unicodeScalars.append(ch)
            if ch == ":" && pretty { output += " " }
            if ch == "{" || ch == "[" { level += 1 }
            if ch == "\"" { quoted = true }
            last = ch
        }
        return output
    }

    public static func date(_ input: String, zone: TimeZone = .current) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard [10, 13].contains(text.count), text.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Double(text) else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS xxx"
        return format.string(from: Date(timeIntervalSince1970: text.count == 13 ? value / 1000 : value))
    }
}
