import XCTest
@testable import SchedR

/// 上课提醒排期。纯逻辑测试，不需要通知权限。
final class ReminderPlannerTests: XCTestCase {

    private let calendar = Calendar.current

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      _ hour: Int = 0, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    private func makeSettings() -> AppSettings {
        var settings = AppSettings()
        settings.termStartEpochDay = EpochDay.day(from: date(2026, 9, 7))
        settings.termStartXnm = 2026
        settings.termStartTerm = 1
        settings.termWeeks = 16
        settings.classReminderEnabled = true
        settings.classReminderBefore = true
        settings.classReminderOnStart = true
        settings.classReminderOnEnd = false
        settings.classReminderAdvanceMinutes = 10
        return settings
    }

    private func course(
        name: String = "高等数学", day: Int = 1, start: Int = 1, end: Int = 2,
        weeks: [Int] = Array(1...16)
    ) -> CourseBlock {
        CourseBlock(
            name: name, place: "明理楼101", teacher: "李四", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: weeks, weeksText: ""
        )
    }

    // MARK: - 测试

    func testPlansBeforeAndStartReminders() {
        // 2026-09-21 是第 3 周的周一
        let now = date(2026, 9, 21, 6, 0)
        let planned = ReminderPlanner.plan(
            settings: makeSettings(), courses: [course()],
            term: TermSpec(xnm: 2026, term: 1),
            horizonDays: 1, now: now, calendar: calendar
        )

        XCTAssertEqual(planned.count, 2, "课前 + 上课各一条")
        XCTAssertEqual(planned[0].kind, .before)
        XCTAssertEqual(planned[0].fireDate, date(2026, 9, 21, 8, 10), "第 1 节 08:20 提前 10 分钟")
        XCTAssertEqual(planned[1].kind, .start)
        XCTAssertEqual(planned[1].fireDate, date(2026, 9, 21, 8, 20))
    }

    func testPlansEndReminderWhenEnabled() {
        var settings = makeSettings()
        settings.classReminderOnEnd = true
        let now = date(2026, 9, 21, 6, 0)

        let planned = ReminderPlanner.plan(
            settings: settings, courses: [course()],
            term: TermSpec(xnm: 2026, term: 1),
            horizonDays: 1, now: now, calendar: calendar
        )

        XCTAssertEqual(planned.count, 3)
        XCTAssertEqual(planned.last?.kind, .end)
        // 第 2 节下课时间 10:00（本校作息 09:15–10:00）
        XCTAssertEqual(planned.last?.fireDate, date(2026, 9, 21, 10, 0))
    }

    func testSkipsCourseNotInThatWeek() {
        let now = date(2026, 9, 21, 6, 0)
        let planned = ReminderPlanner.plan(
            settings: makeSettings(), courses: [course(weeks: [5, 6, 7])],
            term: TermSpec(xnm: 2026, term: 1),
            horizonDays: 1, now: now, calendar: calendar
        )
        XCTAssertTrue(planned.isEmpty, "第 3 周不上这门课")
    }

    func testSkipsPastTimes() {
        // 已经 09:00，上午两条都过期了
        let now = date(2026, 9, 21, 9, 0)
        let planned = ReminderPlanner.plan(
            settings: makeSettings(), courses: [course()],
            term: TermSpec(xnm: 2026, term: 1),
            horizonDays: 1, now: now, calendar: calendar
        )
        XCTAssertTrue(planned.isEmpty, "过去时间不应排通知")
    }

    func testDisabledProducesNothing() {
        var settings = makeSettings()
        settings.classReminderEnabled = false
        let planned = ReminderPlanner.plan(
            settings: settings, courses: [course()],
            term: TermSpec(xnm: 2026, term: 1),
            horizonDays: 7, now: date(2026, 9, 21, 6, 0), calendar: calendar
        )
        XCTAssertTrue(planned.isEmpty)
    }

    func testIsoweekdayMapping() {
        // 2026-09-21 周一 → 1；2026-09-27 周日 → 7
        XCTAssertEqual(ReminderPlanner.isoWeekday(date(2026, 9, 21), calendar: calendar), 1)
        XCTAssertEqual(ReminderPlanner.isoWeekday(date(2026, 9, 22), calendar: calendar), 2)
        XCTAssertEqual(ReminderPlanner.isoWeekday(date(2026, 9, 26), calendar: calendar), 6)
        XCTAssertEqual(ReminderPlanner.isoWeekday(date(2026, 9, 27), calendar: calendar), 7)
    }

    func testSevenDayHorizonCoversWholeWeek() {
        let now = date(2026, 9, 21, 6, 0)  // 周一
        let courses = [
            course(name: "周一课", day: 1),
            course(name: "周日课", day: 7),
        ]
        let planned = ReminderPlanner.plan(
            settings: makeSettings(), courses: courses,
            term: TermSpec(xnm: 2026, term: 1),
            horizonDays: 7, now: now, calendar: calendar
        )
        let names = Set(planned.map(\.courseName))
        XCTAssertEqual(names, ["周一课", "周日课"], "7 天窗口应覆盖到周日")
    }

    /// 排期窗口从 7 天放宽到 21 天（预算仍按 60 条截断）后的关键性质：
    /// 课少的人能覆盖更久，课多的人也只会被截到最近的那些。
    func testWideHorizonCoversMoreWeeksWhenFewClasses() {
        // 只有周一、周二各一节课 → 每周 2 门 × 2 条提醒 = 4 条，
        // 60 条预算远没用完，21 天窗口应当真的排到第三周
        let now = date(2026, 9, 21, 6, 0)
        let courses = [
            course(name: "周一课", day: 1),
            course(name: "周二课", day: 2),
        ]
        let planned = ReminderPlanner.plan(
            settings: makeSettings(), courses: courses,
            term: TermSpec(xnm: 2026, term: 1),
            horizonDays: 21, now: now, calendar: calendar
        )

        XCTAssertEqual(planned.count, 12, "3 周 × 2 门 × 2 条")
        let last = planned.last
        let days = calendar.dateComponents([.day], from: now, to: last?.fireDate ?? now).day ?? 0
        XCTAssertGreaterThanOrEqual(days, 14, "最后一条应当落在两周之后")
    }

    func testPlanIsSortedByFireDate() {
        // 截断是按「最近 60 条」来的，前提是计划本身有序 —— 这条性质不能被改坏
        let now = date(2026, 9, 21, 6, 0)
        let courses = (1...5).map { course(name: "课\($0)", day: $0) }
        let planned = ReminderPlanner.plan(
            settings: makeSettings(), courses: courses,
            term: TermSpec(xnm: 2026, term: 1),
            horizonDays: 14, now: now, calendar: calendar
        )
        let dates = planned.map(\.fireDate)
        XCTAssertEqual(dates, dates.sorted(), "必须按触发时间升序")
    }

    // MARK: - 按天分组（「即将提醒」列表用）

    private func planned(_ name: String, _ day: Int, _ hour: Int, _ minute: Int,
                         kind: ReminderPlanner.Kind = .start) -> ReminderPlanner.Planned {
        ReminderPlanner.Planned(
            courseName: name, place: "",
            fireDate: date(2026, 9, day, hour, minute), kind: kind
        )
    }

    func testGroupByDay() {
        let plan = [
            planned("周一课", 21, 8, 0),
            planned("周一课", 21, 7, 50, kind: .before),
            planned("周二课", 22, 9, 35),
            planned("周三课", 23, 14, 30),
        ]
        let groups = ReminderPlanner.groupByDay(plan, now: date(2026, 9, 21, 6, 0), calendar: calendar)

        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups[0].title, "今天")
        XCTAssertEqual(groups[0].items.count, 2)
        XCTAssertEqual(groups[0].items.map(\.courseName), ["周一课", "周一课"])
        // 组内必须按时间升序：08:10 的课前提醒排在 08:20 的上课提醒前面
        XCTAssertLessThan(groups[0].items[0].fireDate, groups[0].items[1].fireDate)
        XCTAssertEqual(groups[1].title, "明天")
        XCTAssertEqual(groups[2].title, "周三 9 月 23 日", "不是今天明天时显示 周X + 日期")
    }

    func testGroupByDayEmpty() {
        XCTAssertTrue(ReminderPlanner.groupByDay([], now: date(2026, 9, 21, 6, 0),
                                                 calendar: calendar).isEmpty)
    }

    func testGroupByDaySortsEvenIfInputIsUnordered() {
        let plan = [
            planned("晚", 23, 16, 0),
            planned("早", 21, 8, 0),
        ]
        let groups = ReminderPlanner.groupByDay(plan, now: date(2026, 9, 21, 6, 0), calendar: calendar)
        XCTAssertEqual(groups.map(\.title).first, "今天")
        XCTAssertEqual(groups.first?.items.first?.courseName, "早")
    }
}
