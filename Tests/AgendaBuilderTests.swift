import XCTest
@testable import SchedR

/// 日程页（今日时间轴）。默认作息：第 1 节 08:00–08:40，第 2 节 08:45–09:25，
/// 第 3 节 09:35–10:15，第 4 节 10:25–11:05，第 6 节 14:30–15:10。
final class AgendaBuilderTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    /// 固定作息（08:00 起的老默认表）。
    ///
    /// 这几个测试验的是**算法**（时长/连堂/空闲块），不该跟着学校预设漂移 ——
    /// 之前它们直接用 defaultPeriodTimes()，改成天津工业大学真实作息后
    /// 所有期望值都得跟着重算，测试就变成了「默认表的快照」而不是算法验证。
    private let periods: [PeriodTime] = [
        PeriodTime(period: 1, startHour: 8, startMinute: 0, endHour: 8, endMinute: 40),
        PeriodTime(period: 2, startHour: 8, startMinute: 45, endHour: 9, endMinute: 25),
        PeriodTime(period: 3, startHour: 9, startMinute: 35, endHour: 10, endMinute: 15),
        PeriodTime(period: 4, startHour: 10, startMinute: 25, endHour: 11, endMinute: 5),
        PeriodTime(period: 5, startHour: 11, startMinute: 10, endHour: 11, endMinute: 50),
        PeriodTime(period: 6, startHour: 14, startMinute: 30, endHour: 15, endMinute: 10),
        PeriodTime(period: 7, startHour: 15, startMinute: 15, endHour: 15, endMinute: 55),
        PeriodTime(period: 8, startHour: 16, startMinute: 5, endHour: 16, endMinute: 45),
        PeriodTime(period: 9, startHour: 16, startMinute: 50, endHour: 17, endMinute: 30),
        PeriodTime(period: 10, startHour: 19, startMinute: 30, endHour: 20, endMinute: 10),
    ]

    private func at(_ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 9
        components.day = 21  // 周一
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    private func course(
        _ name: String = "高等数学", day: Int = 1, start: Int, end: Int,
        weeks: [Int] = Array(1...16)
    ) -> CourseBlock {
        CourseBlock(
            name: name, place: "明理楼101", teacher: "李四", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: weeks, weeksText: ""
        )
    }

    // MARK: - 时间轴

    func testEmptyInputsProduceNoRows() {
        XCTAssertTrue(AgendaBuilder.buildRows(
            courses: [], periodTimes: periods, now: at(9, 0), calendar: calendar
        ).isEmpty)
        XCTAssertTrue(AgendaBuilder.buildRows(
            courses: [course(start: 1, end: 2)], periodTimes: [],
            now: at(9, 0), calendar: calendar
        ).isEmpty)
    }

    func testNowRowIsInsertedBeforeFirstUpcomingCourse() {
        // 08:30 时：第 1 节进行中（08:00–08:40），第 2 节未开始 → 「现在」线插在第 2 节前
        let rows = AgendaBuilder.buildRows(
            courses: [course(start: 1, end: 1), course("英语", start: 2, end: 2)],
            periodTimes: periods, now: at(8, 30), calendar: calendar
        )

        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].courseRow?.state, .ongoing)
        // 用 Row.now 显式限定：XCTAssertEqual 的第二参数否则推断不出枚举类型
        XCTAssertEqual(rows[1], AgendaBuilder.Row.now,
                       "「现在」线要插在还没上的第一节课之前")
        XCTAssertEqual(rows[2].courseRow?.state, .next)
    }

    func testNowRowBeforeAnyCourse() {
        let rows = AgendaBuilder.buildRows(
            courses: [course(start: 3, end: 4)],
            periodTimes: periods, now: at(7, 0), calendar: calendar
        )
        XCTAssertEqual(rows.first, .now)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1].courseRow?.state, .next)
    }

    func testAfterAllCoursesNoNowRow() {
        let rows = AgendaBuilder.buildRows(
            courses: [course(start: 1, end: 2)],
            periodTimes: periods, now: at(23, 0), calendar: calendar
        )
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].courseRow?.state, .done)
        XCTAssertFalse(rows.contains(.now), "课都上完了就不该再画「现在」线在末尾之外")
    }

    func testStatesAndProgress() {
        // 09:00 时：第 1 节已结束（08:40），第 2 节进行中（08:45–09:25）
        let rows = AgendaBuilder.buildRows(
            courses: [
                course("第一节", start: 1, end: 1),
                course("第二节", start: 2, end: 2),
                course("第三节", start: 3, end: 3),
            ],
            periodTimes: periods, now: at(9, 0), calendar: calendar
        )

        let states: [AgendaBuilder.SlotState] = rows.compactMap { $0.courseRow?.state }
        XCTAssertEqual(states, [.done, .ongoing, .next])

        // 第 2 节 08:45–09:25 共 40 分钟，09:00 时已过 15 分钟 → 0.375
        let ongoingRow = rows.compactMap { $0.courseRow }.first { $0.state == .ongoing }
        XCTAssertEqual(ongoingRow?.progress ?? -1, 0.375, accuracy: 0.001)
    }

    func testProgressIsClamped() {
        let rows = AgendaBuilder.buildRows(
            courses: [course(start: 1, end: 1)],
            periodTimes: periods, now: at(23, 0), calendar: calendar
        )
        let progress = rows[0].courseRow?.progress ?? -1
        XCTAssertEqual(progress, 1.0, accuracy: 0.0001, "早已结束的课进度封顶 1")
    }

    func testTimeTexts() {
        let rows = AgendaBuilder.buildRows(
            courses: [course(start: 3, end: 4)],
            periodTimes: periods, now: at(7, 0), calendar: calendar
        )
        let row = rows.compactMap { $0.courseRow }.first
        XCTAssertEqual(row?.startText, "09:35")
        XCTAssertEqual(row?.endText, "11:05")
    }

    func testCoursesAreSortedByStartPeriod() {
        let rows = AgendaBuilder.buildRows(
            courses: [
                course("晚的", start: 6, end: 6),
                course("早的", start: 1, end: 1),
            ],
            periodTimes: periods, now: at(7, 0), calendar: calendar
        )
        let names = rows.compactMap { $0.courseRow?.course.name }
        XCTAssertEqual(names, ["早的", "晚的"])
    }

    // MARK: - 派生

    func testActivePeriod() {
        XCTAssertEqual(AgendaBuilder.activePeriod(periodTimes: periods, now: at(8, 10),
                                                  calendar: calendar), 1)
        XCTAssertEqual(AgendaBuilder.activePeriod(periodTimes: periods, now: at(9, 0),
                                                  calendar: calendar), 2)
        // 08:41 在第 1 节之后、第 2 节之前 → 课间
        XCTAssertEqual(AgendaBuilder.activePeriod(periodTimes: periods, now: at(8, 41),
                                                  calendar: calendar), 0)
        XCTAssertEqual(AgendaBuilder.activePeriod(periodTimes: periods, now: at(3, 0),
                                                  calendar: calendar), 0)
    }

    func testTimeRangeText() {
        let courses = [course(start: 1, end: 2), course(start: 6, end: 6)]
        XCTAssertEqual(
            AgendaBuilder.timeRangeText(courses: courses, periodTimes: periods),
            "08:00 – 15:10"
        )
        XCTAssertNil(AgendaBuilder.timeRangeText(courses: [], periodTimes: periods))
    }

    func testPeriodDots() {
        let courses = [course(start: 1, end: 2), course("英语", start: 6, end: 6)]
        let dots = AgendaBuilder.periodDots(courses: courses)
        XCTAssertEqual(dots.count, 8, "至少 8 个点")
        XCTAssertEqual(dots[0], "高等数学")
        XCTAssertEqual(dots[1], "高等数学")
        XCTAssertNil(dots[2])
        XCTAssertEqual(dots[5], "英语")

        // 有课到第 10 节时点数跟着变
        let late = [course(start: 1, end: 10)]
        XCTAssertEqual(AgendaBuilder.periodDots(courses: late).count, 10)

        // 超过 12 节封顶
        let extra = [course(start: 1, end: 16)]
        XCTAssertEqual(AgendaBuilder.periodDots(courses: extra).count, 12)
    }

    // MARK: - 今日课程（含调课）

    func testTodayCoursesFiltersByDayAndWeek() {
        let courses = [course(start: 1, end: 2), course(day: 2, start: 1, end: 2)]
        let today = AgendaBuilder.todayCourses(
            courses: courses, adjustments: [], hidden: [], week: 3, dayOfWeek: 1
        )
        XCTAssertEqual(today.count, 1)
        XCTAssertEqual(today.first?.dayOfWeek, 1)
    }

    func testHiddenCourseIsExcluded() {
        let target = course(start: 1, end: 2)
        let today = AgendaBuilder.todayCourses(
            courses: [target], adjustments: [], hidden: [target.stableKey],
            week: 3, dayOfWeek: 1
        )
        XCTAssertTrue(today.isEmpty)
    }

    /// 上游注释里点名的 bug：先按「今天」过滤再套调课规则，会让
    /// 「从周三调到今天」的课凭空消失，因为源课程不在传进去的列表里。
    func testCourseMovedFromAnotherDayAppearsToday() {
        let wednesday = course("调过来的课", day: 3, start: 1, end: 2)
        let move = CourseAdjustment(
            courseKey: wednesday.stableKey, courseName: wednesday.name,
            week: 3, kind: CourseAdjustment.kindMove,
            targetDayOfWeek: 1, targetStartPeriod: 6, targetEndPeriod: 6
        )

        let today = AgendaBuilder.todayCourses(
            courses: [wednesday], adjustments: [move], hidden: [],
            week: 3, dayOfWeek: 1
        )
        XCTAssertEqual(today.count, 1, "周三的课被调到周一 6 节，应当出现在今天")
        XCTAssertEqual(today.first?.dayOfWeek, 1)
        XCTAssertEqual(today.first?.startPeriod, 6)
    }

    func testSuspendedCourseDisappears() {
        let target = course(start: 1, end: 2)
        let suspend = CourseAdjustment(
            courseKey: target.stableKey, courseName: target.name,
            week: 3, kind: CourseAdjustment.kindSuspend
        )
        let today = AgendaBuilder.todayCourses(
            courses: [target], adjustments: [suspend], hidden: [],
            week: 3, dayOfWeek: 1
        )
        XCTAssertTrue(today.isEmpty, "停课的这次不该出现在日程里")
    }

    func testAdjustmentOnlyAppliesToItsWeek() {
        let wednesday = course("调过来的课", day: 3, start: 1, end: 2)
        let move = CourseAdjustment(
            courseKey: wednesday.stableKey, courseName: wednesday.name,
            week: 4, kind: CourseAdjustment.kindMove,
            targetDayOfWeek: 1, targetStartPeriod: 6, targetEndPeriod: 6
        )
        let today = AgendaBuilder.todayCourses(
            courses: [wednesday], adjustments: [move], hidden: [],
            week: 3, dayOfWeek: 1
        )
        XCTAssertTrue(today.isEmpty, "第 4 周的调课不该影响第 3 周")
    }

    // MARK: - 学期内判定

    func testIsInTerm() throws {
        // ★ 必须用同一个 calendar 计算 epochDay 与解释它：
        //   EpochDay.day 的默认参数是 .current，而测试固定用 Asia/Shanghai。
        //   CI 上模拟器若是 UTC，2026-09-21 00:00(+08:00) 会被算成 09-20，
        //   于是「开学前一天」那条断言落到了开学当天，测试就红了。
        let termStart = EpochDay.day(from: at(0, 0), calendar: calendar)
        XCTAssertTrue(AgendaBuilder.isInTerm(
            termStartEpochDay: termStart, today: at(9, 0), termWeeks: 16, calendar: calendar
        ))

        // 没设开学日期 → 不在学期内
        XCTAssertFalse(AgendaBuilder.isInTerm(
            termStartEpochDay: 0, today: at(9, 0), termWeeks: 16, calendar: calendar
        ))

        // 开学前一天
        let yesterday = calendar.date(byAdding: .day, value: -1, to: at(9, 0))!
        XCTAssertFalse(AgendaBuilder.isInTerm(
            termStartEpochDay: termStart, today: yesterday, termWeeks: 16, calendar: calendar
        ))

        // 超出学期周数
        let farFuture = calendar.date(byAdding: .day, value: 16 * 7, to: at(9, 0))!
        XCTAssertFalse(AgendaBuilder.isInTerm(
            termStartEpochDay: termStart, today: farFuture, termWeeks: 16, calendar: calendar
        ))
    }

    func testClockFormatting() {
        XCTAssertEqual(AgendaBuilder.clock(8 * 60), "08:00")
        XCTAssertEqual(AgendaBuilder.clock(14 * 60 + 5), "14:05")
    }

    // MARK: - 学期判定（真机「今天没有课」的根因）

    /// 没手动设起始日（termStartEpochDay == 0）时，必须按推算的校历判定，
    /// 而不是当成「不在学期内」。
    func testInTermUsesDerivedStartWhenUnset() {
        var settings = AppSettings()
        settings.termStartEpochDay = 0
        settings.termWeeks = 19

        // 用推算出的起始日往后 3 周的那一天
        let start = EffectiveCourses.effectiveStart(settings)
        XCTAssertTrue(start.derived, "没设起始日时应为推算值")
        let calendar = Calendar.current
        let startDate = EpochDay.date(from: start.epochDay, calendar: calendar)
        let thirdWeek = calendar.date(byAdding: .day, value: 20, to: startDate)!

        XCTAssertTrue(
            AgendaBuilder.isInTerm(settings: settings, today: thirdWeek),
            "学期第 3 周应在学期内"
        )
    }

    /// 显式设了起始日时照旧
    func testInTermWithExplicitStart() {
        var settings = AppSettings()
        settings.termWeeks = 19
        let calendar = Calendar.current
        let start = calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!
        settings.termStartEpochDay = EpochDay.day(from: start, calendar: calendar)

        XCTAssertTrue(AgendaBuilder.isInTerm(settings: settings, today: start))
        let after = calendar.date(byAdding: .day, value: 19 * 7 + 3, to: start)!
        XCTAssertFalse(AgendaBuilder.isInTerm(settings: settings, today: after),
                       "超出总周数后不该仍判在学期内")
    }

    /// 直接用 0 作起始日时，phase 必须给出「非活跃」——
    /// 这正是旧实现把日程页判空的机制，写成测试防止回退。
    func testZeroEpochDayIsNotActive() {
        let phase = EffectiveCourses.phase(
            termStartEpochDay: 0, termWeeks: 19, now: Date()
        )
        XCTAssertFalse(phase.isActive)
    }
}
