import XCTest
@testable import SchedR

/// 停课 / 调课 / 隐藏 三层叠加后的可见课程。
///
/// 这是「课表显示什么」和「上课提醒提不提醒」的共同依据，
/// 也是上游注释与实现不一致（`applyAdjustments` 不按周过滤）最容易踩坑的地方。
final class EffectiveCoursesTests: XCTestCase {

    private var directory: URL!
    private var cache: ScheduleCache!
    private var store: CourseAdjustmentStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-effective-\(UUID().uuidString)")
        cache = ScheduleCache(directory: directory)
        store = CourseAdjustmentStore(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - 工具

    private func course(
        name: String = "高等数学",
        day: Int = 1,
        start: Int = 1,
        end: Int = 2,
        weeks: [Int] = Array(1...8)
    ) -> CourseBlock {
        CourseBlock(
            name: name, place: "明理楼101", teacher: "李四", campus: "主校区",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: weeks, weeksText: "1-8周"
        )
    }

    private func save(_ courses: [CourseBlock]) throws {
        try cache.save(CachedSchedule(xnm: 2026, term: 1, courses: courses))
    }

    // MARK: - 测试

    func testWeekFilteringDropsCoursesOfOtherWeeks() throws {
        try save([course(weeks: [1, 2]), course(name: "大学英语", day: 2, weeks: [5, 6])])
        let settings = AppSettings()

        let week3 = EffectiveCourses.visibleCourses(
            settings, week: 3, cache: cache, adjustments: store
        )
        XCTAssertTrue(week3.isEmpty, "第 3 周两门课都不上")

        let week5 = EffectiveCourses.visibleCourses(
            settings, week: 5, cache: cache, adjustments: store
        )
        XCTAssertEqual(week5.map(\.name), ["大学英语"])
    }

    func testSuspendedCourseIsExcluded() throws {
        let target = course()
        try save([target])

        store.upsert(
            CourseAdjustment(
                courseKey: target.stableKey, courseName: target.name,
                week: 3, kind: CourseAdjustment.kindSuspend
            )
        )
        let settings = AppSettings()

        // 第 3 周被停课 → 不可见
        XCTAssertTrue(
            EffectiveCourses.visibleCourses(
                settings, week: 3, cache: cache, adjustments: store
            ).isEmpty
        )
        // 第 4 周照常
        XCTAssertEqual(
            EffectiveCourses.visibleCourses(
                settings, week: 4, cache: cache, adjustments: store
            ).count,
            1
        )
    }

    func testMovedCourseRelocates() throws {
        let target = course()
        try save([target])

        store.upsert(
            CourseAdjustment(
                courseKey: target.stableKey, courseName: target.name,
                week: 3, kind: CourseAdjustment.kindMove,
                targetDayOfWeek: 4, targetStartPeriod: 5, targetEndPeriod: 6,
                targetPlace: "实验楼202"
            )
        )
        let settings = AppSettings()

        let visible = EffectiveCourses.visibleCourses(
            settings, week: 3, cache: cache, adjustments: store
        )
        XCTAssertEqual(visible.count, 1, "调课后仍应只有一条（原位是占位，已被滤掉）")
        let moved = visible[0]
        XCTAssertEqual(moved.dayOfWeek, 4)
        XCTAssertEqual(moved.startPeriod, 5)
        XCTAssertEqual(moved.endPeriod, 6)
        XCTAssertEqual(moved.place, "实验楼202")
        XCTAssertEqual(moved.weeks, [3], "目标位置应收窄到只有这一周")

        // 第 4 周不应出现调课后的位置
        let week4 = EffectiveCourses.visibleCourses(
            settings, week: 4, cache: cache, adjustments: store
        )
        XCTAssertEqual(week4.count, 1)
        XCTAssertEqual(week4[0].dayOfWeek, 1, "第 4 周应回到原时间")
    }

    func testHiddenCourseIsFiltered() throws {
        let target = course()
        let other = course(name: "大学英语", day: 2)
        try save([target, other])

        var settings = AppSettings()
        settings.hiddenCourses = [target.stableKey]

        let visible = EffectiveCourses.visibleCourses(
            settings, week: 3, cache: cache, adjustments: store
        )
        XCTAssertEqual(visible.map(\.name), ["大学英语"])
    }

    func testUnknownWeekReturnsEverything() throws {
        try save([course(weeks: [1]), course(name: "大学英语", day: 2, weeks: [9])])
        let settings = AppSettings()

        let visible = EffectiveCourses.visibleCourses(
            settings, week: 0, cache: cache, adjustments: store
        )
        XCTAssertEqual(visible.count, 2, "周次未知时应全部显示，而不是全空")
    }


    // MARK: - 学期阶段（唯一判定处）

    private func settings(
        termStart: Date, termWeeks: Int = 16
    ) -> AppSettings {
        var s = AppSettings()
        s.termStartEpochDay = EpochDay.day(from: termStart)
        s.termStartXnm = 2026
        s.termStartTerm = 1
        s.termWeeks = termWeeks
        return s
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day; c.hour = 12
        return Calendar.current.date(from: c)!
    }

    /// 没设学期起始日时**按校历推算**，不再是 unknown。
    ///
    /// 旧行为是返回 unknown → currentWeek 给 0 → 课表页显示「第 0 周」，
    /// 而且 visibleCourses 在 week<=0 时不按周过滤，把整学期所有课都画出来。
    /// 真机上就是这个现象，所以改成推算。
    func testPhaseDerivesFromCalendarWithoutTermStart() {
        var s = AppSettings()
        s.termStartEpochDay = 0
        let term = TermSpec(xnm: 2026, term: 1)
        let start = TermCalculator.defaultTermStart(xnm: term.xnm, term: term.term)
        let thirdWeek = Calendar.current.date(byAdding: .day, value: 16, to: start)!

        XCTAssertEqual(
            EffectiveCourses.phase(s, term: term, now: thirdWeek),
            .active(week: 3),
            "没有起始日时应按校历推算到第 3 周，而不是 unknown"
        )
        // unknown 的提示文案仍然保留（用于极端情况下推算也拿不到日期）
        XCTAssertNotNil(TermPhase.unknown.bannerText)
    }
    func testPhaseBeforeStart() {
        let s = settings(termStart: date(2026, 9, 7))
        let phase = EffectiveCourses.phase(s, now: date(2026, 9, 1))
        XCTAssertEqual(phase, .beforeStart)
        XCTAssertFalse(phase.isActive)
        // 还没开学时按第 1 周显示，而不是 0
        XCTAssertEqual(EffectiveCourses.currentWeek(s, now: date(2026, 9, 1)), 1)
        XCTAssertTrue(TermPhase.beforeStart.bannerText?.contains("还没开学") ?? false)
    }

    func testPhaseActiveWeeks() {
        let s = settings(termStart: date(2026, 9, 7))
        XCTAssertEqual(EffectiveCourses.phase(s, now: date(2026, 9, 7)), .active(week: 1))
        XCTAssertEqual(EffectiveCourses.phase(s, now: date(2026, 9, 14)), .active(week: 2))
        XCTAssertEqual(EffectiveCourses.phase(s, now: date(2026, 9, 21)), .active(week: 3))
        XCTAssertEqual(EffectiveCourses.currentWeek(s, now: date(2026, 9, 21)), 3)
        XCTAssertTrue(EffectiveCourses.phase(s, now: date(2026, 9, 21)).isActive)
        XCTAssertNil(TermPhase.active(week: 3).bannerText, "学期进行中不需要提示")
    }

    func testPhaseAfterEndKeepsRealWeek() {
        // 第 1 周 9/7 起，16 周结束于 12/21 之后；2027-01-04 是第 18 周
        let s = settings(termStart: date(2026, 9, 7))
        let phase = EffectiveCourses.phase(s, now: date(2027, 1, 4))
        XCTAssertEqual(phase, .afterEnd(week: 18), "阶段要保留真实周次，便于提示")
        XCTAssertFalse(phase.isActive)

        // 但 currentWeek 仍夹到最后一击，课表页可以继续浏览
        XCTAssertEqual(EffectiveCourses.currentWeek(s, now: date(2027, 1, 4)), 16)

        // 提示里要带上真实周次
        let banner = TermPhase.afterEnd(week: 18).bannerText ?? ""
        XCTAssertTrue(banner.contains("18"), "实际：\(banner)")
        XCTAssertTrue(banner.contains("已结束"), "实际：\(banner)")
    }

    /// 两个页面必须对「今天是否在学期内」给出同一答案。
    func testPhaseAndIsInTermAgree() {
        let start = date(2026, 9, 7)
        let s = settings(termStart: start)
        let samples = [
            date(2026, 8, 1), date(2026, 9, 7), date(2026, 10, 1),
            date(2026, 12, 21), date(2027, 1, 4), date(2027, 3, 1),
        ]
        for day in samples {
            let phase = EffectiveCourses.phase(s, now: day)
            let agenda = AgendaBuilder.isInTerm(
                termStartEpochDay: s.termStartEpochDay,
                today: day,
                termWeeks: s.termWeeks
            )
            XCTAssertEqual(phase.isActive, agenda, "\(day) 两处判定不一致")
        }
    }

    /// 学期结束后 currentWeek 与 phase 的分工：一个给「看第几周」，一个给「是否还在学期内」
    func testCurrentWeekIsClampedButPhaseIsNot() {
        let s = settings(termStart: date(2026, 9, 7), termWeeks: 16)
        let farFuture = date(2027, 6, 1)
        XCTAssertEqual(EffectiveCourses.currentWeek(s, now: farFuture), 16)
        if case .afterEnd(let week) = EffectiveCourses.phase(s, now: farFuture) {
            XCTAssertGreaterThan(week, 16)
        } else {
            XCTFail("应判定为学期已结束")
        }
    }

    // MARK: - 没设学期起始日时按校历推算

    /// 旧实现：没设起始日 → currentWeek 返回 0 → 课表页显示「第 0 周」，
    /// 而且不按周过滤，把整学期所有课都堆出来（真机上就是这个现象）。
    func testCurrentWeekFallsBackToCalendarWhenUnset() {
        var settings = AppSettings()
        settings.termStartEpochDay = 0
        settings.termWeeks = 16

        let term = TermSpec(xnm: 2026, term: 1)
        let start = TermCalculator.defaultTermStart(xnm: term.xnm, term: term.term)
        // 开学后第 3 周的周三
        let day3 = Calendar.current.date(byAdding: .day, value: 16, to: start)!

        let week = EffectiveCourses.currentWeek(settings, term: term, now: day3)
        XCTAssertEqual(week, 3, "没设起始日也应按校历推算，而不是 0")
        XCTAssertGreaterThan(week, 0)
    }

    func testEffectiveStartReportsDerived() {
        var settings = AppSettings()
        settings.termStartEpochDay = 0
        let (epochDay, derived) = EffectiveCourses.effectiveStart(
            settings, term: TermSpec(xnm: 2026, term: 1)
        )
        XCTAssertTrue(derived, "推算出来的起始日必须标记为 derived，界面要说明来源")
        XCTAssertGreaterThan(epochDay, 0)
    }

    func testExplicitStartIsNotDerived() {
        var settings = AppSettings()
        settings.termStartEpochDay = 20_000
        let (epochDay, derived) = EffectiveCourses.effectiveStart(
            settings, term: TermSpec(xnm: 2026, term: 1)
        )
        XCTAssertEqual(epochDay, 20_000)
        XCTAssertFalse(derived)
    }

    /// 推算出来的起始日应与 TermCalculator 的规则完全一致
    func testDerivedStartMatchesCalculator() {
        var settings = AppSettings()
        settings.termStartEpochDay = 0
        let term = TermSpec(xnm: 2025, term: 2)
        let (epochDay, _) = EffectiveCourses.effectiveStart(settings, term: term)
        let expected = TermCalculator.defaultTermStart(xnm: term.xnm, term: term.term)
        XCTAssertEqual(epochDay, EpochDay.day(from: expected))
    }

    /// 学期还没开始时仍显示第 1 周（不出现 0）
    func testBeforeStartShowsWeekOne() {
        var settings = AppSettings()
        settings.termStartEpochDay = 0
        let term = TermSpec(xnm: 2026, term: 1)
        let start = TermCalculator.defaultTermStart(xnm: term.xnm, term: term.term)
        let before = Calendar.current.date(byAdding: .day, value: -10, to: start)!
        XCTAssertEqual(EffectiveCourses.currentWeek(settings, term: term, now: before), 1)
    }
}
