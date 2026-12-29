import Foundation
import XCTest
import PeggyCore

final class TodoTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func check(_ input: String, _ due: Date, remind: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let result = TodoTime.detect(input, now: date(2026, 12, 26, 14, 15), calendar: calendar)
        XCTAssertEqual(result?.date, due, input, file: file, line: line)
        XCTAssertEqual(result?.remind, remind, input, file: file, line: line)
    }

    func testItemRoundTrip() throws {
        var item = TodoItem(text: "明天下午三点开会")
        XCTAssertFalse(item.completed)
        XCTAssertNil(item.due)
        XCTAssertFalse(item.remind)
        let original = item.id
        item.text = "整理会议纪要"
        item.completed = true
        item.due = date(2026, 12, 27, 15)
        item.remind = true
        let decoded = try JSONDecoder().decode(TodoItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded, item)
        XCTAssertEqual(decoded.id, original)
    }

    func testChineseClock() {
        check("明天下午三点开会", date(2026, 12, 27, 15))
        check("⏰ 明晚八点半打电话", date(2026, 12, 27, 20, 30))
        check("后天早上九点零五分交接", date(2026, 12, 28, 9, 5))
        check("今天中午十二点", date(2026, 12, 26, 12))
        check("明天凌晨十二点一刻", date(2026, 12, 27, 0, 15))
        check("今晚六点三刻", date(2026, 12, 26, 18, 45))
        check("明天下午两点钟", date(2026, 12, 27, 14))
        check("今天 16：35 站会", date(2026, 12, 26, 16, 35))
    }

    func testDateWithoutTimeDoesNotNotify() {
        check("今天买菜", date(2026, 12, 26), remind: false)
        check("后天交付", date(2026, 12, 28), remind: false)
        check("下周开会", date(2026, 12, 28), remind: false)
        check("元旦 2027年1月1日", date(2027, 1, 1), remind: false)
        check("一月十日", date(2027, 1, 10), remind: false)
    }

    func testWeekAndYearBoundaries() {
        check("下周五 10:00", date(2027, 1, 1, 10))
        check("下星期日中午一点", date(2027, 1, 3, 13))
        check("周一三点", date(2026, 12, 28, 3))
        check("周一早上8点", date(2026, 12, 28, 8))
        check("本周一 11:25", date(2026, 12, 21, 11, 25))
        check("2027-01-10 06:05", date(2027, 1, 10, 6, 5))
        check("1/4 截止", date(2027, 1, 4), remind: false)
        check("二月二十九日", date(2028, 2, 29), remind: false)
    }

    func testClockWithoutDayUsesNextOccurrence() {
        check("17:30", date(2026, 12, 26, 17, 30))
        check("9:00 交接", date(2026, 12, 27, 9))
        check("14:15", date(2026, 12, 27, 14, 15))
    }

    func testInvalidDatesAndOrdinaryText() {
        for input in ["", "完成季度报告", "周报", "三点建议", "两小时", "工时统计", "2026年2月29日",
                      "2027-02-31 09:20", "25:59", "07:60", "下午二十三点七十五分", "一二十点", "3月32号"] {
            XCTAssertNil(TodoTime.detect(input, calendar: calendar), input)
        }
    }

    func testMissingDSTHourIsNotShiftedToNextDay() {
        var local = calendar
        local.timeZone = TimeZone(identifier: "America/New_York")!
        XCTAssertNil(TodoTime.detect("2026-03-08 02:30", calendar: local))
    }
}
