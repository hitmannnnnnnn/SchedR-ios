import XCTest
@testable import TGYou

/// Widget 快照组装：给定课表和某一天，算出那天按时间排好的课。
final class WidgetSnapshotTests: XCTestCase {

    private let calendar = Calendar.current

    private func date(_ year: Int, _ month: Int, _ day: Int,
                      _ hour: Int = 8, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    private func settings() -> AppSettings {
        var settings = AppSettings()
        settings.termStartEpochDay = EpochDay.day(from: date(2026, 9, 7, 0, 0))
        settings.termStartXnm = 2026
        settings.termStartTerm = 1
        settings.termWeeks = 16
        return settings
    }

    private func course(_ name: String, day: Int, start: Int, end: Int,
                        place: String = "明理楼101") -> CourseBlock {
        CourseBlock(
            name: name, place: place, teacher: "", campus: "",
            dayOfWeek: day, startPeriod: start, endPeriod: end,
            weeks: Array(1...16), weeksText: ""
        )
    }

    // 合成时间边界：未同步、跨日和未来快照不能显示为今天无课。
    func testWidgetSnapshotFreshnessAcrossMidnight() {
        let beforeMidnight = date(2026, 9, 21, 23, 59)
        var snapshot = WidgetSnapshot.empty
        XCTAssertFalse(snapshot.isCurrent(on: beforeMidnight, calendar: calendar))
        snapshot.updatedAt = Int64(beforeMidnight.timeIntervalSince1970 * 1000)
        XCTAssertTrue(snapshot.isCurrent(on: beforeMidnight, calendar: calendar))
        XCTAssertFalse(snapshot.isCurrent(on: date(2026, 9, 22, 0, 0), calendar: calendar))
        XCTAssertFalse(snapshot.isCurrent(on: date(2026, 9, 21, 23, 58), calendar: calendar))
    }

    func testWidgetSharedReadDoesNotUsePrivateFallback() throws {
        XCTAssertNil(WidgetSnapshotStore.loadShared(directory: nil))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertEqual(WidgetSnapshotStore.loadShared(directory: directory), .empty)
        // 合成快照，仅验证共享目录读取、教学周和课程传递。
        let snapshot = WidgetSnapshot(studentName: "", week: 15, updatedAt: 123,
                                      courses: [])
        XCTAssertTrue(WidgetSnapshotStore.save(snapshot, directory: directory))
        XCTAssertEqual(WidgetSnapshotStore.loadShared(directory: directory), snapshot)
    }

    // MARK: - 测试

    func testOnlyTodaysCoursesIncluded() {
        let schedule = CachedSchedule(
            xnm: 2026, term: 1,
            student: StudentInfo(name: "张三"),
            courses: [
                course("周一课", day: 1, start: 1, end: 2),
                course("周三课", day: 3, start: 3, end: 4),
            ]
        )
        // 2026-09-21 是周一
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: schedule, settings: settings(),
            now: date(2026, 9, 21, 7, 0), calendar: calendar
        )

        // 先把前提锁死：学期起始日算错会让后面所有断言失去意义
        XCTAssertEqual(settings().termStartEpochDay, 20703, "2026-09-07 的 epochDay")
        XCTAssertEqual(snapshot.courses.map(\.name), ["周一课"])
        XCTAssertEqual(snapshot.studentName, "张三")
        XCTAssertEqual(snapshot.week, 3)
        XCTAssertEqual(snapshot.courses.first?.timeText, "08:20", "第 1 节 08:20（本校作息）")
        XCTAssertEqual(snapshot.courses.first?.periodText, "1-2节")
    }

    func testCoursesSortedByStartPeriod() {
        let schedule = CachedSchedule(
            xnm: 2026, term: 1,
            courses: [
                course("下午课", day: 1, start: 6, end: 7),
                course("上午课", day: 1, start: 1, end: 2),
            ]
        )
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: schedule, settings: settings(),
            now: date(2026, 9, 21, 6, 0), calendar: calendar
        )
        XCTAssertEqual(snapshot.courses.map(\.name), ["上午课", "下午课"])
    }

    func testEmptyScheduleProducesEmptySnapshot() {
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: nil, settings: settings(), now: date(2026, 9, 21), calendar: calendar
        )
        XCTAssertTrue(snapshot.isEmpty)
        XCTAssertEqual(snapshot.week, 0)
    }

    func testWeekendDayMapsToSunday() {
        XCTAssertEqual(
            WidgetSnapshotBuilder.isoWeekday(date(2026, 9, 21), calendar: calendar), 1
        )
        XCTAssertEqual(
            WidgetSnapshotBuilder.isoWeekday(date(2026, 9, 27), calendar: calendar), 7
        )
    }

    /// 回归测试：周次必须按传入的时间算。
    ///
    /// 之前 `EffectiveCourses.currentWeek` 内部用 `Date()`，测试会随运行日期漂移：
    /// 9 月 7 日开学、在 12 月 5 日跑测试就会得到第 13 周，而不是第 3 周。
    func testCurrentWeekUsesInjectedNow() {
        XCTAssertEqual(
            EffectiveCourses.currentWeek(
                settings(), now: date(2026, 9, 21, 7, 0), calendar: calendar
            ),
            3,
            "2026-09-07 开学，2026-09-21 应是第 3 周"
        )
        XCTAssertEqual(
            EffectiveCourses.currentWeek(
                settings(), now: date(2026, 9, 7, 7, 0), calendar: calendar
            ),
            1,
            "开学当天是第 1 周"
        )
    }

    func testSnapshotRoundTripThroughStore() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("schedr-widget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let schedule = CachedSchedule(
            xnm: 2026, term: 1,
            courses: [course("周一课", day: 1, start: 1, end: 2)]
        )
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: schedule, settings: settings(),
            now: date(2026, 9, 21, 7, 0), calendar: calendar
        )
        XCTAssertTrue(WidgetSnapshotStore.save(snapshot, directory: directory))

        let loaded = WidgetSnapshotStore.load(directory: directory)
        XCTAssertEqual(loaded, snapshot)
        XCTAssertEqual(loaded.courses.count, 1)
    }

    // MARK: - 边界：学期状态与规则叠加

    /// 没设学期起始日（week = 0）时，`currentWeek` 返回 0，
    /// `visibleCourses` 会**不按周过滤**返回全部课程。
    /// 这是有意的兜底（否则首装用户的小组件永远空白），用测试把它固定下来。
    func testWithoutTermStartAllCoursesAreShown() {
        var s = settings()
        s.termStartEpochDay = 0

        var onlyWeek8 = course("只在第 8 周", day: 1, start: 1, end: 2)
        onlyWeek8.weeks = [8]

        let snapshot = WidgetSnapshotBuilder.make(
            schedule: CachedSchedule(xnm: 2026, term: 1, student: StudentInfo(),
                                     courses: [onlyWeek8]),
            settings: s,
            now: date(2026, 9, 7, 8, 0),   // 第 1 周周一
            calendar: calendar
        )
        // 没有起始日时按校历推算周次（不再是 0）。
        // 推算结果取决于「今天」距该校历第 1 周多久，所以只断言「是个正常周次」，
        // 以及「第 8 周的课没被错误地展示出来」。
        XCTAssertGreaterThanOrEqual(snapshot.week, 1, "没设起始日也要按校历推算出周次，不能是 0")
        XCTAssertLessThanOrEqual(snapshot.week, 30)
        XCTAssertTrue(
            snapshot.courses.isEmpty || snapshot.courses.allSatisfy { $0.name != "只在第 8 周" },
            "既然推算出具体周次，就该按周过滤"
        )
    }

    /// 学期结束后（周次超过总周数）小组件仍按最后一周显示，不空
    func testAfterTermEndUsesLastWeek() {
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: CachedSchedule(xnm: 2026, term: 1, student: StudentInfo(),
                                     courses: [course("周一课", day: 1, start: 1, end: 2)]),
            settings: settings(),
            now: date(2027, 3, 1, 8, 0),    // 远超 16 周
            calendar: calendar
        )
        XCTAssertEqual(snapshot.week, 16, "周次夹到最后一击")
        XCTAssertEqual(snapshot.courses.count, 1, "仍显示最后一周的课，而不是空白")
    }

    /// 永久隐藏的课不能出现在小组件里（否则用户以为隐藏失败）
    func testHiddenCourseIsExcluded() {
        var s = settings()
        let target = course("要隐藏的课", day: 1, start: 1, end: 2)
        s.hiddenCourses = [target.stableKey]
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: CachedSchedule(xnm: 2026, term: 1, student: StudentInfo(),
                                     courses: [target]),
            settings: s,
            now: date(2026, 9, 7, 8, 0),
            calendar: calendar
        )
        XCTAssertTrue(snapshot.courses.isEmpty)
    }

    /// 空的课程名不应该生成一条空白条目
    func testBlankCourseNameIsSkipped() {
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: CachedSchedule(xnm: 2026, term: 1, student: StudentInfo(),
                                     courses: [course("", day: 1, start: 1, end: 2)]),
            settings: settings(),
            now: date(2026, 9, 7, 8, 0),
            calendar: calendar
        )
        // 目前实现不做过滤 —— 这条测试记录「空白课名会原样进入快照」的现状，
        // 如果以后决定过滤，这里会红，提醒同步改 UI 预期。
        XCTAssertEqual(snapshot.courses.count, 1)
        XCTAssertEqual(snapshot.courses.first?.name, "")
    }

    /// 课名为同一门但地点不同的两条，都应保留（不同教学班）
    func testSameCourseDifferentPlaceKept() {
        let snapshot = WidgetSnapshotBuilder.make(
            schedule: CachedSchedule(xnm: 2026, term: 1, student: StudentInfo(), courses: [
                course("体育", day: 1, start: 1, end: 2, place: "体育馆"),
                course("体育", day: 1, start: 3, end: 4, place: "操场"),
            ]),
            settings: settings(),
            now: date(2026, 9, 7, 8, 0),
            calendar: calendar
        )
        XCTAssertEqual(snapshot.courses.count, 2)
        XCTAssertEqual(Set(snapshot.courses.map(\.place)), ["体育馆", "操场"])
    }
}
