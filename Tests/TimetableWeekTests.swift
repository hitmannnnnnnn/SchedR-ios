import XCTest
@testable import SchedR

/// 课表新表头的纯逻辑：周次→日期、周条小点、「现在」红线位置。
///
/// 这些都要能被单元测试钉住：日期一旦算错，表头的日号会整体错一周；
/// 「现在」线一旦错位，用户会照着错的位置跑去教室。
final class TimetableWeekTests: XCTestCase {

    // MARK: - 固定日历（避免测试随本机时区漂）

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func epoch(_ d: Date) -> Int64 {
        EpochDay.day(from: d, calendar: cal)
    }

    private var times: [PeriodTime] {
        [
            PeriodTime(period: 1, startHour: 8, startMinute: 20, endHour: 9, endMinute: 5),
            PeriodTime(period: 2, startHour: 9, startMinute: 15, endHour: 10, endMinute: 0)
        ]
    }

    private func course(
        _ name: String, day: Int, start: Int, end: Int
    ) -> CourseBlock {
        CourseBlock(
            name: name, place: "", teacher: "", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: Array(1...20), weeksText: "1-20周"
        )
    }

    // MARK: - 周次 → 周一

    func testFirstMondayNormalizesToMonday() {
        // 2026-12-02 是周三，那一周的周一是 2026-11-30
        let monday = WeekDates.firstMonday(termStartEpochDay: epoch(date(2026, 12, 2)), calendar: cal)
        XCTAssertEqual(monday, epoch(date(2026, 11, 30)))
    }

    func testFirstMondayOfMondayStays() {
        let monday = WeekDates.firstMonday(termStartEpochDay: epoch(date(2026, 12, 7)), calendar: cal)
        XCTAssertEqual(monday, epoch(date(2026, 12, 7)))
    }

    func testFirstMondayWithoutTermStart() {
        XCTAssertNil(WeekDates.firstMonday(termStartEpochDay: 0, calendar: cal))
    }

    // MARK: - 表头日期

    func testDaysOfFirstWeek() {
        // 学期从周三 2026-12-02 开始 → 第 1 周从周一 11-30 起算
        let days = WeekDates.days(
            week: 1, termStartEpochDay: epoch(date(2026, 12, 2)), count: 7,
            now: date(2026, 11, 15), calendar: cal
        )
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.first?.dateText, "30")
        XCTAssertEqual(days.map(\.weekdayText), ["一", "二", "三", "四", "五", "六", "日"])
        XCTAssertTrue(days.allSatisfy { !$0.isToday })
        XCTAssertEqual(days.map(\.day), Array(1...7))
    }

    func testTodayIsMarkedOnMatchingDay() {
        let days = WeekDates.days(
            week: 1, termStartEpochDay: epoch(date(2026, 12, 2)), count: 7,
            now: date(2026, 12, 2, 9, 0), calendar: cal
        )
        let third = days.first { $0.day == 3 }
        XCTAssertEqual(third?.dateText, "2")
        XCTAssertEqual(third?.weekdayText, "今天")
        XCTAssertEqual(third?.isToday, true)
        XCTAssertEqual(days.filter(\.isToday).count, 1)
    }

    func testSecondWeekStartsSevenDaysLater() {
        let days = WeekDates.days(
            week: 2, termStartEpochDay: epoch(date(2026, 12, 2)), count: 7,
            now: date(2026, 11, 15), calendar: cal
        )
        XCTAssertEqual(days.first?.dateText, "7")
        XCTAssertEqual(days.last?.dateText, "13")
    }

    func testWeekFifteenLandsOnDecemberSeventh() {
        // 学期 2026-08-31（周一）起算，第 15 周的周一是 2026-12-07 ——
        // 与教务系统给的周次、真机截图一致
        let start = epoch(date(2026, 8, 31))
        let days = WeekDates.days(
            week: 15, termStartEpochDay: start, count: 7,
            now: date(2026, 12, 7, 12, 44), calendar: cal
        )
        XCTAssertEqual(days.first?.dateText, "7")
        XCTAssertEqual(days.last?.dateText, "13")
        XCTAssertEqual(days.first?.weekdayText, "今天")
        XCTAssertEqual(WeekDates.monthText(week: 15, termStartEpochDay: start, calendar: cal), "12月")
    }

    func testHiddenWeekendShowsFiveDays() {
        let days = WeekDates.days(
            week: 1, termStartEpochDay: epoch(date(2026, 12, 2)), count: 5,
            now: date(2026, 11, 15), calendar: cal
        )
        XCTAssertEqual(days.count, 5)
        XCTAssertEqual(days.last?.weekdayText, "五")
    }

    func testNoTermStartYieldsNoDates() {
        XCTAssertTrue(
            WeekDates.days(week: 3, termStartEpochDay: 0, count: 7, calendar: cal).isEmpty
        )
        XCTAssertNil(WeekDates.monthText(week: 3, termStartEpochDay: 0, calendar: cal))
    }

    func testMonthTextCrossesMonthBoundary() {
        let start = epoch(date(2026, 8, 31))
        XCTAssertEqual(WeekDates.monthText(week: 1, termStartEpochDay: start, calendar: cal), "8月")
        XCTAssertEqual(WeekDates.monthText(week: 14, termStartEpochDay: start, calendar: cal), "11月")
        XCTAssertEqual(WeekDates.monthText(week: 15, termStartEpochDay: start, calendar: cal), "12月")
    }

    // MARK: - 周条点阵

    func testSlotsSpreadCoursesAndIgnoreBadRows() {
        let slots = WeekStrip.slots([
            course("高数", day: 1, start: 1, end: 2),
            course("高数", day: 1, start: 3, end: 4),
            course("英语", day: 5, start: 1, end: 1),
            course("脏数据", day: 0, start: 1, end: 1),
            course("脏数据", day: 9, start: 1, end: 1)
        ])
        XCTAssertEqual(slots.count, 5)
        XCTAssertEqual(slots[0], [1, 5])   // 1-2 节：周一 + 周五
        XCTAssertEqual(slots[1], [1])      // 3-4 节：只有周一
        XCTAssertEqual(slots[2], [])
        XCTAssertEqual(slots[3], [])
        XCTAssertEqual(slots[4], [])
    }

    func testSlotMappingCoversTenPeriods() {
        XCTAssertEqual((1...10).map { TimetableSlot.slot(ofPeriod: $0) }, [0, 0, 1, 1, 2, 2, 3, 3, 4, 4])
        XCTAssertEqual((0...4).map { TimetableSlot.lastPeriod(ofSlot: $0) }, [2, 4, 6, 8, 10])
        // 越界输入不崩
        XCTAssertEqual(TimetableSlot.slot(ofPeriod: 0), 0)
        XCTAssertEqual(TimetableSlot.slot(ofPeriod: 30), 4)
    }

    func testWeekStripBuildsEveryWeek() {
        let chips = WeekStrip.build(
            coursesByWeek: [1: [course("A", day: 2, start: 1, end: 2)], 3: [course("B", day: 6, start: 1, end: 2)]],
            weekCount: 3,
            currentWeek: 3
        )
        XCTAssertEqual(chips.map(\.week), [1, 2, 3])
        XCTAssertEqual(chips[0].slots.first, [2])
        XCTAssertTrue(chips[1].slots.allSatisfy(\.isEmpty))
        XCTAssertEqual(chips[2].slots.first, [6])
        XCTAssertEqual(chips.map(\.isCurrent), [false, false, true])
    }

    func testWeekStripEmptyWhenNoWeeks() {
        XCTAssertTrue(WeekStrip.build(coursesByWeek: [:], weekCount: 0, currentWeek: 0).isEmpty)
    }

    // MARK: - 「现在」红线

    func testMinutesParsing() {
        XCTAssertEqual(TimetableNow.minutes(of: "08:20"), 500)
        XCTAssertEqual(TimetableNow.minutes(of: "00:00"), 0)
        XCTAssertEqual(TimetableNow.minutes(of: "23:59"), 1439)
        XCTAssertNil(TimetableNow.minutes(of: "8点20"))
        XCTAssertNil(TimetableNow.minutes(of: "24:00"))
        XCTAssertNil(TimetableNow.minutes(of: "08:60"))
    }

    func testNowLineAtPeriodStartIsZero() {
        let y = TimetableNow.y(
            now: date(2026, 12, 7, 8, 20), periodTimes: times, rows: 2,
            cellHeight: 68, calendar: cal
        )
        XCTAssertEqual(y ?? -1, 0, accuracy: 0.001)
    }

    func testNowLineInterpolatesInsidePeriod() {
        // 08:20–09:05 是 45 分钟，09:00 是第 40 分钟 → 68 * 40/45
        let y = TimetableNow.y(
            now: date(2026, 12, 7, 9, 0), periodTimes: times, rows: 2,
            cellHeight: 68, calendar: cal
        )
        XCTAssertEqual(y ?? -1, 68 * 40.0 / 45.0, accuracy: 0.01)
    }

    func testNowLineInBreakSitsOnBoundary() {
        // 09:05–09:15 是课间，线停在第 1 节下边缘
        let y = TimetableNow.y(
            now: date(2026, 12, 7, 9, 10), periodTimes: times, rows: 2,
            cellHeight: 68, calendar: cal
        )
        XCTAssertEqual(y ?? -1, 68, accuracy: 0.001)
    }

    func testNowLineSecondPeriodTop() {
        let y = TimetableNow.y(
            now: date(2026, 12, 7, 9, 15), periodTimes: times, rows: 2,
            cellHeight: 68, calendar: cal
        )
        XCTAssertEqual(y ?? -1, 68, accuracy: 0.001)
    }

    func testNowLineOutsideSchoolHours() {
        XCTAssertNil(
            TimetableNow.y(
                now: date(2026, 12, 7, 7, 0), periodTimes: times, rows: 2,
                cellHeight: 68, calendar: cal
            )
        )
        XCTAssertNil(
            TimetableNow.y(
                now: date(2026, 12, 7, 22, 0), periodTimes: times, rows: 2,
                cellHeight: 68, calendar: cal
            )
        )
    }

    // MARK: - 教室拆分

    func testPlaceSplitsBuildingAndRoom() {
        // 楼名同时换成学生自己叫的简称（第二公共教学楼 → 二公教）
        XCTAssertEqual(
            PlaceText.parse("第二公共教学楼A-506"),
            PlaceText.Parts(building: "二公教", room: "A-506")
        )
        XCTAssertEqual(
            PlaceText.parse("明理楼101"),
            PlaceText.Parts(building: "明理楼", room: "101")
        )
        XCTAssertEqual(
            PlaceText.parse("教1-101"),
            PlaceText.Parts(building: "教", room: "1-101")
        )
        XCTAssertEqual(
            PlaceText.parse("  第二公共教学楼 A-506 "),
            PlaceText.Parts(building: "二公教", room: "A-506")
        )
    }

    func testBuildingAbbreviation() {
        XCTAssertEqual(PlaceText.abbreviate("第一公共教学楼"), "一公教")
        XCTAssertEqual(PlaceText.abbreviate("第二公共教学楼"), "二公教")
        XCTAssertEqual(PlaceText.abbreviate("第三公共教学楼"), "三公教")
        XCTAssertEqual(PlaceText.abbreviate("第五公共教学楼"), "五公教")
        XCTAssertEqual(PlaceText.abbreviate("第2公共教学楼"), "二公教")
        XCTAssertEqual(PlaceText.abbreviate("第一教学楼"), "一教")
        XCTAssertEqual(PlaceText.abbreviate("第三教学楼"), "三教")
        // 带楼栋后缀时保留后缀
        XCTAssertEqual(PlaceText.abbreviate("第二公共教学楼A座"), "二公教A座")
        // 认不出来的原样返回
        XCTAssertEqual(PlaceText.abbreviate("明理楼"), "明理楼")
        XCTAssertEqual(PlaceText.abbreviate(""), "")
        XCTAssertEqual(PlaceText.parse("第一公共教学楼A-506").summary, "一公教 A-506")
        XCTAssertEqual(PlaceText.parse("体育馆").summary, "体育馆")
    }

    func testPlaceWithoutDigitsStaysWhole() {
        XCTAssertEqual(
            PlaceText.parse("体育馆"),
            PlaceText.Parts(building: "", room: "体育馆")
        )
        XCTAssertEqual(
            PlaceText.parse("祥云运动场"),
            PlaceText.Parts(building: "", room: "祥云运动场")
        )
    }

    func testPlaceOnlyRoom() {
        XCTAssertEqual(PlaceText.parse("A-221"), PlaceText.Parts(building: "", room: "A-221"))
        XCTAssertEqual(PlaceText.parse("101"), PlaceText.Parts(building: "", room: "101"))
    }

    func testPlaceEmptyAndFallback() {
        XCTAssertEqual(PlaceText.parse(""), PlaceText.Parts(building: "", room: ""))
        XCTAssertEqual(PlaceText.parse("   "), PlaceText.Parts(building: "", room: ""))
        // 末尾不是数字（括号注释）时不拆，原样显示，避免把正常地点切断
        XCTAssertEqual(
            PlaceText.parse("B-506（东）"),
            PlaceText.Parts(building: "", room: "B-506（东）")
        )
    }

    // MARK: - 已上完的课

    func testHasEndedOnlyForToday() {
        // 2026-12-07 是周一
        let first = course("高数", day: 1, start: 1, end: 1)
        XCTAssertTrue(
            TimetableNow.hasEnded(
                first, now: date(2026, 12, 7, 10, 0), periodTimes: times, calendar: cal
            )
        )
        XCTAssertFalse(
            TimetableNow.hasEnded(
                first, now: date(2026, 12, 7, 8, 30), periodTimes: times, calendar: cal
            )
        )
        // 不是今天 → 永远不压暗
        XCTAssertFalse(
            TimetableNow.hasEnded(
                first, now: date(2026, 12, 8, 10, 0), periodTimes: times, calendar: cal
            )
        )
    }

    func testHasEndedWithoutMatchingPeriodTime() {
        let odd = course("神秘课", day: 1, start: 9, end: 9)
        XCTAssertFalse(
            TimetableNow.hasEnded(
                odd, now: date(2026, 12, 7, 23, 0), periodTimes: times, calendar: cal
            )
        )
    }
}
