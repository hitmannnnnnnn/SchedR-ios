import XCTest
@testable import SchedR

/// 星期换算：Calendar 的 1=周日 与课表的 1=周一 差一位，最容易写错。
final class WeekdayIndexTests: XCTestCase {

    func testCalendarWeekdayToMondayBased() {
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 1), 7, "周日 → 7")
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 2), 1, "周一 → 1")
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 3), 2)
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 4), 3)
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 5), 4)
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 6), 5)
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 7), 6, "周六 → 6")
    }

    func testOutOfRangeInputIsNormalized() {
        // 按模 7 归一：8 与 1 同一天（周日），15 也是
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 8), 7)
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 15), 7)
        // 0 是「周日的前一天」，即周六 —— 数学上 -1 mod 7 = 6，
        // 归一成 6 而不是崩掉或返回 7
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: 0), 6)
        XCTAssertEqual(WeekdayIndex.mondayBased(calendarWeekday: -6), 7, "-6 ≡ 1 (mod 7)")
    }

    func testDateToMondayBased() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!

        // 2026-12-05 是周六
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 5
        let saturday = calendar.date(from: components)!
        XCTAssertEqual(WeekdayIndex.mondayBased(from: saturday, calendar: calendar), 6)

        components.day = 6  // 周日
        let sunday = calendar.date(from: components)!
        XCTAssertEqual(WeekdayIndex.mondayBased(from: sunday, calendar: calendar), 7)

        components.day = 7  // 周一
        let monday = calendar.date(from: components)!
        XCTAssertEqual(WeekdayIndex.mondayBased(from: monday, calendar: calendar), 1)
    }

    func testShortName() {
        XCTAssertEqual(WeekdayIndex.shortName(1), "周一")
        XCTAssertEqual(WeekdayIndex.shortName(7), "周日")
        XCTAssertEqual(WeekdayIndex.shortName(0), "—")
        XCTAssertEqual(WeekdayIndex.shortName(8), "—")
    }
}
