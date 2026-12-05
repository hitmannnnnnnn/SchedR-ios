import XCTest
@testable import SchedR

/// 课表表头的节假日标记。
final class HolidayMarksTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    /// 2026-08-31（周一）的 epochDay，与 Python 交叉验证过
    private let termStart: Int64 = 20696

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var components = DateComponents()
        components.year = y
        components.month = m
        components.day = d
        return calendar.date(from: components)!
    }

    private let holidays: [String: HolidayDay] = [
        "2026-10-01": HolidayDay(date: "2026-10-01", name: "国庆节", off: true),
        "2026-10-10": HolidayDay(date: "2026-10-10", name: "国庆后补班", off: false),
    ]

    // MARK: - 日期推算

    func testWeekAndDayToDate() throws {
        let first = try XCTUnwrap(
            HolidayMarks.date(week: 1, day: 1, termStartEpochDay: termStart, calendar: calendar)
        )
        XCTAssertEqual(HolidayMarks.dateKey(first, calendar: calendar), "2026-08-31")

        let secondWeekMonday = try XCTUnwrap(
            HolidayMarks.date(week: 2, day: 1, termStartEpochDay: termStart, calendar: calendar)
        )
        XCTAssertEqual(HolidayMarks.dateKey(secondWeekMonday, calendar: calendar), "2026-09-07")

        // 同一周的第 5 天
        let friday = try XCTUnwrap(
            HolidayMarks.date(week: 1, day: 5, termStartEpochDay: termStart, calendar: calendar)
        )
        XCTAssertEqual(HolidayMarks.dateKey(friday, calendar: calendar), "2026-09-04")
    }

    func testDateCrossesYearBoundary() throws {
        // 2026-12-28 是周一；第 1 周第 5 天应落到 2027-01-01
        let start = Int64(
            (calendar.dateComponents(
                [.day], from: date(1970, 1, 1), to: date(2026, 12, 28)
            ).day ?? 0)
        )
        let newYear = try XCTUnwrap(
            HolidayMarks.date(week: 1, day: 5, termStartEpochDay: start, calendar: calendar)
        )
        XCTAssertEqual(HolidayMarks.dateKey(newYear, calendar: calendar), "2027-01-01")
    }

    func testInvalidInputReturnsNil() {
        XCTAssertNil(HolidayMarks.date(week: 1, day: 1, termStartEpochDay: 0, calendar: calendar),
                     "没设学期起始日就推不出日期")
        XCTAssertNil(HolidayMarks.date(week: 0, day: 1, termStartEpochDay: termStart,
                                       calendar: calendar))
        XCTAssertNil(HolidayMarks.date(week: 1, day: 8, termStartEpochDay: termStart,
                                       calendar: calendar))
    }

    // MARK: - 标记规则

    func testHolidayShown() {
        let mark = HolidayMarks.mark(
            date: date(2026, 10, 1), holidays: holidays, hidden: [],
            showHoliday: true, showRest: true, calendar: calendar
        )
        XCTAssertEqual(mark, HolidayMarks.Mark(name: "国庆节", off: true))
    }

    func testRestDayShownOnlyWhenEnabled() {
        let shown = HolidayMarks.mark(
            date: date(2026, 10, 10), holidays: holidays, hidden: [],
            showHoliday: true, showRest: true, calendar: calendar
        )
        XCTAssertEqual(shown, HolidayMarks.Mark(name: "国庆后补班", off: false))

        let hiddenByRest = HolidayMarks.mark(
            date: date(2026, 10, 10), holidays: holidays, hidden: [],
            showHoliday: true, showRest: false, calendar: calendar
        )
        XCTAssertNil(hiddenByRest, "关掉调休开关就不该画补班")
    }

    func testHolidayRespectsItsOwnToggle() {
        let mark = HolidayMarks.mark(
            date: date(2026, 10, 1), holidays: holidays, hidden: [],
            showHoliday: false, showRest: true, calendar: calendar
        )
        XCTAssertNil(mark, "关掉节假日开关就不画法定假日；调休开关管不到它")

        // 反过来：关调休不影响法定假日
        let kept = HolidayMarks.mark(
            date: date(2026, 10, 1), holidays: holidays, hidden: [],
            showHoliday: true, showRest: false, calendar: calendar
        )
        XCTAssertNotNil(kept)
    }

    func testHiddenDateIsSuppressed() {
        let mark = HolidayMarks.mark(
            date: date(2026, 10, 1), holidays: holidays, hidden: ["2026-10-01"],
            showHoliday: true, showRest: true, calendar: calendar
        )
        XCTAssertNil(mark, "被单独取消的日期不画")
    }

    func testUnknownDateHasNoMark() {
        let mark = HolidayMarks.mark(
            date: date(2026, 9, 15), holidays: holidays, hidden: [],
            showHoliday: true, showRest: true, calendar: calendar
        )
        XCTAssertNil(mark)
        XCTAssertNil(
            HolidayMarks.mark(date: nil, holidays: holidays, hidden: [],
                              showHoliday: true, showRest: true, calendar: calendar)
        )
    }

    // MARK: - 整周

    func testMarksForWeek() {
        // 2026-10-01 是第 5 周的周四（8-31 起算）
        let week = 5
        let marks = HolidayMarks.marksForWeek(
            week: week, days: 7, termStartEpochDay: termStart, holidays: holidays,
            hidden: [], showHoliday: true, showRest: true, calendar: calendar
        )
        XCTAssertEqual(marks[4]?.name, "国庆节")
        XCTAssertNil(marks[1])

        // 2026-10-10（国庆后补班）是第 6 周的周六
        let week6WithRest = HolidayMarks.marksForWeek(
            week: 6, days: 7, termStartEpochDay: termStart, holidays: holidays,
            hidden: [], showHoliday: true, showRest: true, calendar: calendar
        )
        XCTAssertEqual(week6WithRest[6]?.name, "国庆后补班")
        XCTAssertEqual(week6WithRest[6]?.off, false)

        // 关掉调休开关后，补班那条消失
        let week6WithoutRest = HolidayMarks.marksForWeek(
            week: 6, days: 7, termStartEpochDay: termStart, holidays: holidays,
            hidden: [], showHoliday: true, showRest: false, calendar: calendar
        )
        XCTAssertNil(week6WithoutRest[6], "调休开关关掉后补班标注应消失")
        XCTAssertTrue(week6WithoutRest.values.allSatisfy { $0.off })
    }

    func testMarksForWeekWithoutTermStart() {
        let marks = HolidayMarks.marksForWeek(
            week: 1, days: 7, termStartEpochDay: 0, holidays: holidays,
            hidden: [], showHoliday: true, showRest: true, calendar: calendar
        )
        XCTAssertTrue(marks.isEmpty, "不知道学期起始日就一个都不标")
    }

    func testIndex() {
        let list = [
            HolidayDay(date: "2026-10-01", name: "国庆节", off: true),
            HolidayDay(date: "2026-10-10", name: "国庆后补班", off: false),
        ]
        let indexed = HolidayMarks.index(list)
        XCTAssertEqual(indexed.count, 2)
        XCTAssertEqual(indexed["2026-10-10"]?.name, "国庆后补班")
    }
}
