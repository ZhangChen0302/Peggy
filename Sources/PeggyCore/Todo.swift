import Foundation

public struct TodoItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var text: String
    public var completed: Bool
    public var due: Date?
    public var remind: Bool

    public init(id: UUID = UUID(), text: String, completed: Bool = false, due: Date? = nil, remind: Bool = false) {
        self.id = id
        self.text = text
        self.completed = completed
        self.due = due
        self.remind = remind
    }
}

/// Local, deterministic suggestions. The caller keeps the original text and
/// decides whether to accept a suggestion or schedule a future notification.
public enum TodoTime {
    // Date captures: year, month, day, relative day, week prefix, weekday.
    private static let datePattern = try! NSRegularExpression(pattern:
        #"(?<![0-9./-])(?:([0-9]{4})[年/-])?([0-9]{1,2}|[一二三四五六七八九十]{1,2})[月/-]"# +
        #"([0-9]{1,2}|[一二三四五六七八九十]{1,3})[日号]?(?![0-9./-])"# +
        #"|(大后天|后天|明天|今天|今日|明日|今早|今晚|明早|明晚)"# +
        #"|(下下|下|本|这|(?=(?:周|星期|礼拜)[一二三四五六日天末]))(?:周|星期|礼拜)(?!期)([一二三四五六日天末])?"#)

    // Clock captures: day period, hour, digital minutes, spoken minutes.
    private static let clockPattern = try! NSRegularExpression(pattern:
        #"(?<![0-9:：一二两三四五六七八九十零])(?:([今明]早|[今明]晚|凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|夜里)\s*)?"# +
        #"([0-9]{1,2}|[一二两三四五六七八九十零]{1,3})\s*(?:[:：]([0-9]{2})|[点时](半|一刻|三刻|[0-9]{1,2}|[零一二三四五六七八九十]{1,3})?分?)"# +
        #"(?![0-9:：点]|间|候|长|小时|区|建议|意见|问题|需求|原因|想法|注意事项)"#)

    private static func groups(_ pattern: NSRegularExpression, in text: String) -> [String]? {
        guard let result = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<result.numberOfRanges).map { index in
            guard let range = Range(result.range(at: index), in: text) else { return "" }
            return String(text[range])
        }
    }

    private static func number(_ text: String) -> Int? {
        if let value = Int(text) { return value }
        let digits: [Character: Int] = ["零":0, "一":1, "二":2, "两":2, "三":3, "四":4, "五":5, "六":6, "七":7, "八":8, "九":9]
        if text.count == 1, let first = text.first, let digit = digits[first] { return digit }
        if text.count == 2 && text.first == "零", let last = text.last { return digits[last] }
        let parts = text.components(separatedBy: "十")
        guard parts.count == 2, parts.allSatisfy({ $0.count <= 1 }) else { return nil }
        let tens = parts[0].isEmpty ? 1 : digits[Character(parts[0])] ?? -1
        let ones = parts[1].isEmpty ? 0 : digits[Character(parts[1])] ?? -1
        guard tens > 0, ones >= 0 else { return nil }
        return tens * 10 + ones
    }

    private static func day(_ match: [String], today: Date, calendar: Calendar) -> Date? {
        if !match[2].isEmpty {
            guard let month = number(match[2]), let day = number(match[3]) else { return nil }
            let year = Int(match[1]) ?? calendar.component(.year, from: today)
            // An omitted year means the next occurrence, including leap days.
            for candidate in year...(year + (match[1].isEmpty ? 8 : 0)) {
                let parts = DateComponents(year: candidate, month: month, day: day)
                guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts) else { continue }
                if !match[1].isEmpty || date >= today { return date }
            }
            return nil
        }
        if !match[4].isEmpty {
            let days = match[4] == "大后天" ? 3 : match[4] == "后天" ? 2 : match[4].hasPrefix("明") ? 1 : 0
            return calendar.date(byAdding: .day, value: days, to: today)
        }
        guard !match[5].isEmpty || !match[6].isEmpty else { return nil }
        let weeks = match[5] == "下下" ? 2 : match[5] == "下" ? 1 : 0
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7 // Monday = 0
        let target = ["一":0, "二":1, "三":2, "四":3, "五":4, "六":5, "末":5, "日":6, "天":6][match[6]] ?? 0
        var delta = target - weekday + weeks * 7
        if match[5].isEmpty && delta < 0 { delta += 7 }
        return calendar.date(byAdding: .day, value: delta, to: today)
    }

    public static func detect(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> (date: Date, remind: Bool)? {
        let today = calendar.startOfDay(for: now)
        let date = groups(datePattern, in: text)
        var base = today
        if let date {
            guard let resolved = day(date, today: today, calendar: calendar) else { return nil }
            base = resolved
        }
        // In “周一三点” the weekday must not be consumed as part of the hour.
        var clockText = text
        if let date, !date[6].isEmpty, let range = text.range(of: date[0]) {
            clockText.replaceSubrange(range, with: " ")
        }
        guard let clock = groups(clockPattern, in: clockText) else {
            return date == nil ? nil : (base, false)
        }
        guard var hour = number(clock[2]), hour < 24 else { return nil }
        let minutes = clock[3].isEmpty ? clock[4] : clock[3]
        guard let minute = ["":0, "半":30, "一刻":15, "三刻":45][minutes] ?? number(minutes), minute < 60 else { return nil }
        switch clock[1] {
        case "下午", "傍晚", "晚上", "夜里", "今晚", "明晚":
            if hour < 12 { hour += 12 }
        case "中午":
            if hour < 6 { hour += 12 }
        case "凌晨", "上午", "今早", "明早", "清晨", "早上":
            if hour == 12 { hour = 0 }
        default: break
        }
        func resolve(_ day: Date) -> Date? {
            guard let value = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day,
                                            matchingPolicy: .strict),
                  calendar.isDate(value, inSameDayAs: day) else { return nil }
            return value
        }
        guard let result = resolve(base) else { return nil }
        if date == nil, result <= now {
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
                  let next = resolve(tomorrow) else { return nil }
            return (next, true)
        }
        return (result, true)
    }
}
